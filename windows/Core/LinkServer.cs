using System;
using System.Collections.Generic;
using System.Net;
using System.Net.Security;
using System.Net.Sockets;
using System.Security.Authentication;
using System.Security.Cryptography.X509Certificates;
using System.Threading;
using System.Threading.Tasks;

namespace InterTwin.Core;

/// <summary>Remembers which Macs are paired. Only a hash of each token is kept.</summary>
public interface IPairedMacs
{
    byte[]? TokenHash(Guid mac);
    void Save(Guid mac, byte[] tokenHash);
}

/// <summary>What the app does with things that arrive. Calls come from background threads.</summary>
public interface ILinkHandler
{
    /// <summary>Shows the code and waits until the person says whether both codes match.</summary>
    Task<bool> ConfirmCodeAsync(string code, CancellationToken cancelled);
    void Connected();
    void Disconnected();
    IReadOnlyList<ScreenInfo> Screens();
    /// <summary>The pointer comes over from the Mac.</summary>
    void Enter();
    /// <summary>The pointer is at this position (0 to 65535 along each side) of a screen from the list.</summary>
    void Point(int screen, ushort x, ushort y);
    void Button(int button, bool down);
    void Scroll(int dx, int dy);
    /// <summary>A key by its position on the keyboard (scan code), and what it types on the Mac. See <see cref="RemoteKeys"/>.</summary>
    void Key(ushort code, bool isExtended, bool down, char plain, char typed);
    /// <summary>A finished symbol, whatever key would type it here.</summary>
    void Text(string text);
    /// <summary>The person drags these files over from the Mac and still holds them.</summary>
    void BeginFileDrag(FileOffer offer);
    void DropFiles(uint offer);
    void CancelFileDrag(uint offer);
    /// <summary>The mouse and keyboard of this PC steer the Mac now, so Windows itself must ignore them.</summary>
    void Capture();
    /// <summary>They belong to Windows again, and the pointer continues at this position.</summary>
    void EndCapture(int screen, ushort x, ushort y);
    /// <summary>The pointer is back on the Mac, so every key and button must be let go.</summary>
    void Leave();
    /// <summary>The switch for the shared clipboard is on the Mac. It's off until the Mac says otherwise.</summary>
    void ShareClipboard(bool isOn);
    void ClipReceived(Clip clip);
}

/// <summary>Accepts connections from the Mac. At most one paired Mac is in control at a time.</summary>
public sealed class LinkServer : IDisposable
{
    public const int DefaultPort = 47800;
    private const int MaxConnections = 8;

    private readonly X509Certificate2 certificate;
    private readonly IPairedMacs macs;
    private readonly ILinkHandler handler;
    private readonly TcpListener listener;
    private readonly object gate = new();
    private int connections;
    private DateTime pairingOpenUntil = DateTime.MinValue;
    private LinkSession? active;
    private bool stopped;

    public LinkServer(X509Certificate2 certificate, IPairedMacs macs, ILinkHandler handler,
        int port = DefaultPort, IPAddress? address = null)
    {
        this.certificate = certificate;
        this.macs = macs;
        this.handler = handler;
        listener = new TcpListener(address ?? IPAddress.Any, port);
    }

    public int Port => ((IPEndPoint)listener.LocalEndpoint).Port;

    public void Start()
    {
        listener.Start();
        _ = AcceptAsync();
    }

    /// <summary>Strangers can't trigger a pairing request: it only works for a short time after a click.</summary>
    public void OpenPairing(TimeSpan duration)
    {
        lock (gate) { pairingOpenUntil = DateTime.UtcNow + duration; }
    }

    /// <summary>Tells the Mac that a monitor was plugged in, removed or changed.</summary>
    public void ScreensChanged()
    {
        LinkSession? session;
        lock (gate) { session = active; }
        if (session != null) { _ = session.TrySendScreensAsync(); }
    }

    /// <summary>Sends input of this PC to the Mac. Returns at once, and keeps the order.</summary>
    public void SendInput(Frame frame) => Active()?.QueueInput(frame);

    /// <summary>Tells the Mac that something was copied here.</summary>
    public void OfferClip(Clip clip) => Active()?.OfferClip(clip);

    /// <summary>Tells the Mac which files are being dragged over. Returns at once.</summary>
    /// <param name="paths">The files and folders. What's inside the folders comes along.</param>
    /// <param name="report">Called with a text for the person if something goes wrong.</param>
    public void OfferFiles(IReadOnlyList<string> paths, Action<string> report) => Active()?.OfferFiles(paths, report);

    /// <summary>The person let go of the files, so the Mac may read them now.</summary>
    public void DropFiles() => Active()?.DropFiles();

    /// <summary>Each click allows one pairing attempt.</summary>
    internal bool TakePairingSlot()
    {
        lock (gate)
        {
            bool open = DateTime.UtcNow < pairingOpenUntil;
            pairingOpenUntil = DateTime.MinValue;
            return open;
        }
    }

    internal void Activate(LinkSession session)
    {
        LinkSession? previous;
        lock (gate)
        {
            previous = active;
            active = session;
        }
        previous?.Close();
        handler.Connected();
    }

    internal bool IsActive(LinkSession session)
    {
        lock (gate) { return ReferenceEquals(active, session); }
    }

    public void Dispose()
    {
        LinkSession? session;
        lock (gate)
        {
            stopped = true;
            session = active;
        }
        listener.Stop();
        session?.Close();
    }

    private async Task AcceptAsync()
    {
        while (true)
        {
            TcpClient client;
            try
            {
                client = await listener.AcceptTcpClientAsync().ConfigureAwait(false);
            }
            catch (Exception) when (IsStopped()) { return; }
            catch (SocketException) { continue; } // one failed connection must not stop the others

            if (Interlocked.Increment(ref connections) > MaxConnections)
            {
                Interlocked.Decrement(ref connections);
                client.Close();
                continue;
            }
            _ = ServeAsync(client);
        }
    }

    private bool IsStopped()
    {
        lock (gate) { return stopped; }
    }

    private async Task ServeAsync(TcpClient client)
    {
        client.NoDelay = true; // small, frequent messages: send each one at once
        using LinkSession session = new(this, client, certificate, macs, handler);
        try
        {
            await session.RunAsync().ConfigureAwait(false);
        }
        catch (Exception problem) when (problem is System.IO.IOException or ObjectDisposedException or AuthenticationException
            or InvalidOperationException or System.IO.InvalidDataException or SocketException)
        {
            // The other side went away, or sent something that isn't our protocol.
        }
        finally
        {
            Interlocked.Decrement(ref connections);
            bool wasActive;
            lock (gate)
            {
                wasActive = ReferenceEquals(active, session);
                if (wasActive) { active = null; }
            }
            if (wasActive) { handler.Disconnected(); }
        }
    }

    private LinkSession? Active()
    {
        lock (gate) { return active; }
    }
}
