using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.IO;
using System.Linq;
using System.Net.Security;
using System.Net.Sockets;
using System.Security.Authentication;
using System.Security.Cryptography.X509Certificates;
using System.Text;
using System.Threading;
using System.Threading.Tasks;

namespace InterTwin.Core;

/// <summary>One connection, from the TLS handshake to the end.</summary>
internal sealed class LinkSession : IDisposable
{
    private static readonly TimeSpan SilenceLimit = TimeSpan.FromSeconds(6);
    /// <summary>How long a stranger may stay without proving who they are.</summary>
    private static readonly TimeSpan GreetingLimit = TimeSpan.FromSeconds(10);
    /// <summary>Comparing the codes takes a person a moment.</summary>
    private static readonly TimeSpan PairingLimit = TimeSpan.FromMinutes(3);

    private readonly LinkServer server;
    private readonly TcpClient client;
    private readonly SslStream stream;
    private readonly X509Certificate2 certificate;
    private readonly IPairedMacs macs;
    private readonly ILinkHandler handler;
    private readonly SemaphoreSlim writing = new(1, 1);
    private readonly CancellationTokenSource closed = new();
    private readonly Timer watchdog;
    private readonly object pairingGate = new();

    private readonly IncomingFiles files;
    private readonly OutgoingFiles outgoing;
    private readonly InputQueue input;
    private readonly ClipExchange clips;
    private volatile bool isSharingClips;

    private readonly Stopwatch age = Stopwatch.StartNew();
    private long lastHeard = DateTime.UtcNow.Ticks;
    private Guid mac;
    private byte[]? pcNonce;
    private volatile bool isPairing;
    private bool codeShown;
    private bool confirmedHere;
    private bool confirmedOnMac;
    private bool ready;

    public LinkSession(LinkServer server, TcpClient client, X509Certificate2 certificate, IPairedMacs macs, ILinkHandler handler)
    {
        this.server = server;
        this.client = client;
        this.certificate = certificate;
        this.macs = macs;
        this.handler = handler;
        stream = new SslStream(client.GetStream(), leaveInnerStreamOpen: false);
        files = new IncomingFiles(SendAsync);
        outgoing = new OutgoingFiles(SendAsync);
        input = new InputQueue(SendAsync);
        clips = new ClipExchange(QueueInput, handler.ClipReceived);
        watchdog = new Timer(_ => CloseIfOverdue(), null, TimeSpan.FromSeconds(1), TimeSpan.FromSeconds(1));
    }

    public async Task RunAsync()
    {
        await stream.AuthenticateAsServerAsync(certificate, false, SslProtocols.Tls12, false).ConfigureAwait(false);
        while (true)
        {
            Frame frame = await Frame.ReadAsync(stream).ConfigureAwait(false);
            Interlocked.Exchange(ref lastHeard, DateTime.UtcNow.Ticks);
            if (!await HandleAsync(frame).ConfigureAwait(false)) { return; }
        }
    }

    public void Close()
    {
        files.Close();
        outgoing.Close();
        try { closed.Cancel(); } catch (ObjectDisposedException) { }
        client.Close();
    }

    public void Dispose()
    {
        watchdog.Dispose();
        Close();
        stream.Dispose();
    }

    public void OfferFiles(IReadOnlyList<string> paths, Action<string> report)
    {
        if (IsReady()) { outgoing.Add(paths, report); }
    }

    public void DropFiles() => outgoing.Drop();

    public void OfferClip(Clip clip)
    {
        if (isSharingClips) { clips.Offer(clip); }
    }

    /// <summary>Nothing is sent before the Mac is trusted and connected.</summary>
    public void QueueInput(Frame frame)
    {
        if (IsReady()) { input.Add(frame); }
    }

    private void CloseIfOverdue()
    {
        long silence = DateTime.UtcNow.Ticks - Interlocked.Read(ref lastHeard);
        bool isTooSlow = !IsReady() && age.Elapsed > (isPairing ? PairingLimit : GreetingLimit);
        if (silence > SilenceLimit.Ticks || isTooSlow) { Close(); }
    }

    /// <summary>Returns false when the connection should end.</summary>
    private async Task<bool> HandleAsync(Frame frame)
    {
        if (frame.Type == FrameType.Ping)
        {
            await SendAsync(frame.Expect(0)).ConfigureAwait(false);
            return true;
        }
        if (IsReady()) { return HandleControl(frame); }

        switch (frame.Type)
        {
            case FrameType.Hello when mac == Guid.Empty:
                return await GreetAsync(frame).ConfigureAwait(false);
            case FrameType.Nonce when pcNonce != null && !codeShown:
                await ShowCodeAsync(frame.Expect(Pairing.SecretSize).Payload).ConfigureAwait(false);
                return true;
            case FrameType.Confirm when codeShown:
                await FinishPairingAsync(onMac: true).ConfigureAwait(false);
                return true;
            default:
                throw new InvalidDataException($"{frame.Type} is not allowed at this point.");
        }
    }

    private bool IsReady()
    {
        lock (pairingGate) { return ready; }
    }

    private async Task<bool> GreetAsync(Frame hello)
    {
        if (hello.Payload.Length < 2 || hello.Payload[0] != Frame.ProtocolVersion)
        {
            return await RejectAsync(RejectReason.Version).ConfigureAwait(false);
        }

        bool isKnown = hello.Payload[1] == 1;
        hello.Expect(2 + Pairing.MacIdSize + (isKnown ? Pairing.SecretSize : 0));
        mac = new Guid(hello.Payload.Skip(2).Take(Pairing.MacIdSize).ToArray());
        if (mac == Guid.Empty) { throw new InvalidDataException("The Mac id is empty."); }

        if (isKnown)
        {
            byte[] tokenHash = Pairing.Hash(hello.Payload.Skip(2 + Pairing.MacIdSize).ToArray());
            byte[]? expected = macs.TokenHash(mac);
            if (expected == null || !Pairing.SameSecret(expected, tokenHash))
            {
                return await RejectAsync(RejectReason.UnknownMac).ConfigureAwait(false);
            }
            await WelcomeAsync().ConfigureAwait(false);
            return true;
        }

        if (!server.TakePairingSlot()) { return await RejectAsync(RejectReason.PairingClosed).ConfigureAwait(false); }
        isPairing = true;
        pcNonce = Pairing.RandomSecret();
        await SendAsync(new Frame(FrameType.Commit, Pairing.Commitment(pcNonce))).ConfigureAwait(false);
        return true;
    }

    private async Task ShowCodeAsync(byte[] macNonce)
    {
        codeShown = true;
        await SendAsync(new Frame(FrameType.Reveal, pcNonce!)).ConfigureAwait(false);
        string code = Pairing.Code(Pairing.Hash(certificate.RawData), macNonce, pcNonce!);
        _ = AskPersonAsync(code); // the read loop keeps running while the person looks at the code
    }

    private async Task AskPersonAsync(string code)
    {
        try
        {
            if (await handler.ConfirmCodeAsync(code, closed.Token).ConfigureAwait(false))
            {
                await FinishPairingAsync(onMac: false).ConfigureAwait(false);
            }
            else
            {
                await RejectAsync(RejectReason.Declined).ConfigureAwait(false);
                Close();
            }
        }
        catch (Exception problem) when (problem is IOException or ObjectDisposedException or OperationCanceledException
            or InvalidOperationException)
        {
            Close();
        }
    }

    /// <summary>Pairing is done only after the code was confirmed on both computers.</summary>
    private async Task FinishPairingAsync(bool onMac)
    {
        lock (pairingGate)
        {
            if (onMac) { confirmedOnMac = true; } else { confirmedHere = true; }
            if (!confirmedHere || !confirmedOnMac || pcNonce == null) { return; }
            pcNonce = null; // makes sure this happens only once
        }

        byte[] token = Pairing.RandomSecret();
        macs.Save(mac, Pairing.Hash(token));
        await SendAsync(new Frame(FrameType.Token, token)).ConfigureAwait(false);
        await WelcomeAsync().ConfigureAwait(false);
    }

    private async Task WelcomeAsync()
    {
        server.Activate(this);
        lock (pairingGate) { ready = true; }
        await SendAsync(new Frame(FrameType.Welcome)).ConfigureAwait(false);
        await SendAsync(ScreenInfo.Encode(handler.Screens())).ConfigureAwait(false);
    }

    public async Task TrySendScreensAsync()
    {
        try
        {
            await SendAsync(ScreenInfo.Encode(handler.Screens())).ConfigureAwait(false);
        }
        catch (Exception problem) when (problem is IOException or ObjectDisposedException or InvalidOperationException)
        {
            // The connection just ended, and the read loop deals with that.
        }
    }

    private async Task<bool> RejectAsync(RejectReason reason)
    {
        await SendAsync(new Frame(FrameType.Reject, (byte)reason)).ConfigureAwait(false);
        return false;
    }

    private bool HandleControl(Frame frame)
    {
        if (!server.IsActive(this)) { return false; }
        switch (frame.Type)
        {
            case FrameType.Enter:
                frame.Expect(0);
                handler.Enter();
                break;
            case FrameType.Point:
                frame.Expect(5);
                handler.Point(frame.Payload[0], frame.UInt16At(1), frame.UInt16At(3));
                break;
            case FrameType.Button:
                frame.Expect(2);
                if (frame.Payload[0] > 2) { throw new InvalidDataException("Unknown mouse button."); }
                handler.Button(frame.Payload[0], frame.Payload[1] != 0);
                break;
            case FrameType.Scroll:
                frame.Expect(4);
                handler.Scroll(frame.Int16At(0), frame.Int16At(2));
                break;
            case FrameType.Key:
                frame.Expect(7);
                if (frame.UInt16At(1) is 0 or > 0x7F) { throw new InvalidDataException("Unknown key."); }
                handler.Key(frame.UInt16At(1), (frame.Payload[0] & 2) != 0, (frame.Payload[0] & 1) != 0,
                    (char)frame.UInt16At(3), (char)frame.UInt16At(5));
                break;
            case FrameType.Text:
                if (frame.Payload.Length % 2 != 0) { throw new InvalidDataException("Broken text."); }
                handler.Text(Encoding.BigEndianUnicode.GetString(frame.Payload));
                break;
            case FrameType.OfferItem:
                files.AddItem(frame);
                break;
            case FrameType.OfferEnd:
                handler.BeginFileDrag(files.Complete(frame));
                break;
            case FrameType.Drop:
                handler.DropFiles(frame.Expect(4).UInt32At(0));
                break;
            case FrameType.OfferCancel:
                handler.CancelFileDrag(frame.Expect(4).UInt32At(0));
                break;
            case FrameType.Data:
                files.Receive(frame);
                break;
            case FrameType.ReadFailed:
                files.ReceiveFailure(frame);
                break;
            case FrameType.Read:
                outgoing.Read(frame);
                break;
            case FrameType.OfferDone:
                outgoing.Finish(frame.Expect(4).UInt32At(0));
                break;
            case FrameType.Capture:
                frame.Expect(0);
                handler.Capture();
                break;
            case FrameType.Release:
                frame.Expect(5);
                handler.EndCapture(frame.Payload[0], frame.UInt16At(1), frame.UInt16At(3));
                break;
            case FrameType.ClipSharing:
                isSharingClips = frame.Expect(1).Payload[0] != 0;
                if (!isSharingClips) { clips.Stop(); }
                handler.ShareClipboard(isSharingClips);
                break;
            case FrameType.ClipOffer:
            case FrameType.ClipRead:
            case FrameType.ClipData:
                clips.Handle(frame, isSharingClips);
                break;
            case FrameType.Leave:
                frame.Expect(0);
                handler.Leave();
                break;
            default:
                throw new InvalidDataException($"{frame.Type} is not allowed at this point.");
        }
        return true;
    }

    private async Task SendAsync(Frame frame)
    {
        byte[] bytes = frame.Encode();
        await writing.WaitAsync().ConfigureAwait(false);
        try
        {
            await stream.WriteAsync(bytes, 0, bytes.Length).ConfigureAwait(false);
            await stream.FlushAsync().ConfigureAwait(false);
        }
        finally { writing.Release(); }
    }
}
