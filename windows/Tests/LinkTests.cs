using System;
using System.Collections.Concurrent;
using System.Collections.Generic;
using System.Diagnostics;
using System.IO;
using System.Linq;
using System.Net;
using System.Net.Security;
using System.Net.Sockets;
using System.Security.Authentication;
using System.Threading;
using System.Threading.Tasks;
using InterTwin.Core;
using Xunit;

namespace InterTwin.Tests;

/// <summary>Plays the Mac over a real TLS connection.</summary>
public sealed class LinkTests : IDisposable
{
    private static readonly byte[] MacId = Enumerable.Range(1, 16).Select(i => (byte)i).ToArray();

    private readonly FakeMacs macs = new();
    private readonly FakeHandler handler = new();
    private readonly LinkServer server;

    public LinkTests()
    {
        server = new LinkServer(Certificates.Load(Certificates.CreatePfx()), macs, handler, port: 0, IPAddress.Loopback);
        server.Start();
    }

    public void Dispose() => server.Dispose();

    [Fact]
    public async Task PairsThenReconnectsWithTheTokenAndControls()
    {
        byte[] token;
        using (FakeMac mac = await FakeMac.ConnectAsync(server.Port))
        {
            server.OpenPairing(TimeSpan.FromMinutes(1));
            string code = await mac.StartPairingAsync();
            Assert.Equal(code, await handler.ShownCode.Task);
            await mac.SendAsync(new Frame(FrameType.Confirm));
            token = (await mac.ReadAsync(FrameType.Token)).Expect(32).Payload;
            await mac.ReadAsync(FrameType.Welcome);
            await mac.ReadAsync(FrameType.Screens);
        }

        using FakeMac again = await FakeMac.ConnectAsync(server.Port);
        await again.SendAsync(Hello(1, token));
        await again.ReadAsync(FrameType.Welcome);
        await again.ReadAsync(FrameType.Screens);
        await again.SendAsync(new Frame(FrameType.Enter));
        await again.SendAsync(new Frame(FrameType.Point, 0, 0x80, 0, 0xff, 0xff));
        await again.SendAsync(new Frame(FrameType.Key, 3, 0, 0x4B, 0, 0, 0, 0));
        await again.SendAsync(new Frame(FrameType.Text, 0, 0x40, 0x20, 0xAC));
        await again.SendAsync(new Frame(FrameType.Ping));
        await again.ReadAsync(FrameType.Ping); // everything before it has been handled now
        Assert.Equal(new[] { "enter", "point 0 32768 65535", "key 75 True True", "text @\u20ac" }, handler.Log);

        server.ScreensChanged();
        await again.ReadAsync(FrameType.Screens);
    }

    [Fact]
    public async Task NoTokenIsSentUntilThePersonConfirmsOnWindows()
    {
        handler.Answer = new TaskCompletionSource<bool>();
        server.OpenPairing(TimeSpan.FromMinutes(1));
        using FakeMac mac = await FakeMac.ConnectAsync(server.Port);
        await mac.StartPairingAsync();
        await mac.SendAsync(new Frame(FrameType.Confirm));
        await mac.SendAsync(new Frame(FrameType.Ping));
        await mac.ReadAsync(FrameType.Ping); // the answer to the ping comes, but no token before it
        handler.Answer.SetResult(false);
        Assert.Equal((byte)RejectReason.Declined, (await mac.ReadAsync(FrameType.Reject)).Payload[0]);
        Assert.Null(macs.TokenHash(new Guid(MacId)));
    }

    [Fact]
    public async Task PairingIsRefusedWithoutAClickOnWindows()
    {
        using FakeMac mac = await FakeMac.ConnectAsync(server.Port);
        await mac.SendAsync(Hello(0));
        Assert.Equal((byte)RejectReason.PairingClosed, (await mac.ReadAsync(FrameType.Reject)).Payload[0]);
    }

    [Fact]
    public async Task AWrongTokenIsRefused()
    {
        macs.Save(new Guid(MacId), Pairing.Hash(Pairing.RandomSecret()));
        using FakeMac mac = await FakeMac.ConnectAsync(server.Port);
        await mac.SendAsync(Hello(1, Pairing.RandomSecret()));
        Assert.Equal((byte)RejectReason.UnknownMac, (await mac.ReadAsync(FrameType.Reject)).Payload[0]);
        Assert.Empty(handler.Log);
    }

    [Fact]
    public async Task AStrangerCannotMoveThePointer()
    {
        using FakeMac mac = await FakeMac.ConnectAsync(server.Port);
        await mac.SendAsync(new Frame(FrameType.Point, 0, 0, 16, 0, 16));
        await Assert.ThrowsAnyAsync<IOException>(() => mac.ReadAsync(FrameType.Welcome));
        Assert.Empty(handler.Log);
    }

    [Fact]
    public async Task AStrangerIsDisconnectedEvenIfTheyKeepSendingPings()
    {
        using FakeMac mac = await FakeMac.ConnectAsync(server.Port);
        Stopwatch waited = Stopwatch.StartNew();
        await Assert.ThrowsAnyAsync<IOException>(async () =>
        {
            while (waited.Elapsed < TimeSpan.FromSeconds(20))
            {
                await mac.SendAsync(new Frame(FrameType.Ping));
                await mac.ReadAsync(FrameType.Ping);
                await Task.Delay(500);
            }
        });
        Assert.InRange(waited.Elapsed.TotalSeconds, 8, 15);
    }

    [Fact]
    public async Task OneAddressCannotUseUpAllConnections()
    {
        using FakeMac trusted = await ConnectKnownAsync(); // doesn't count, because it has proven who it is
        List<FakeMac> strangers = new();
        try
        {
            for (int i = 0; i < 4; i++) { strangers.Add(await FakeMac.ConnectAsync(server.Port)); }
            await Assert.ThrowsAnyAsync<Exception>(() => FakeMac.ConnectAsync(server.Port));
        }
        finally { strangers.ForEach(stranger => stranger.Dispose()); }
        await trusted.SendAsync(new Frame(FrameType.Ping));
        await trusted.ReadAsync(FrameType.Ping);
    }

    [Fact]
    public async Task AForgottenMacIsDisconnectedAndCannotComeBack()
    {
        byte[] token = Pairing.RandomSecret();
        using FakeMac mac = await ConnectKnownAsync(token);
        server.ForgetMacs();
        await Assert.ThrowsAnyAsync<IOException>(() => mac.ReadAsync(FrameType.Ping));

        using FakeMac again = await FakeMac.ConnectAsync(server.Port);
        await again.SendAsync(Hello(1, token));
        Assert.Equal((byte)RejectReason.UnknownMac, (await again.ReadAsync(FrameType.Reject)).Payload[0]);
    }

    [Fact]
    public async Task FilesAreOfferedAndReadByNumber()
    {
        using FakeMac mac = await ConnectKnownAsync();
        await mac.SendAsync(Item(7, "Trip/a.txt", 5, flags: 2));
        await mac.SendAsync(Item(7, "../evil.txt", 5));
        await mac.SendAsync(new Frame(FrameType.OfferEnd, 0, 0, 0, 7, 0, 0, 0, 2));
        FileOffer offer = await handler.Offer.Task;
        Assert.Equal("Trip\\a.txt", Assert.Single(offer.Items).Path);
        Assert.True(offer.Items[0].IsFromInternet);
        Assert.Equal(1, offer.Skipped);

        Task<string> reading = Task.Run(() =>
        {
            byte[] buffer = new byte[10];
            return System.Text.Encoding.ASCII.GetString(buffer, 0, offer.Open(offer.Items[0]).Read(buffer, 10));
        });
        Frame request = await mac.ReadAsync(FrameType.Read);
        Assert.Equal(new uint[] { 7, 0, 0, 0, 5 }, new[] { 4, 8, 12, 16, 20 }.Select(request.UInt32At));
        await mac.SendAsync(new Frame(FrameType.Data, request.Payload.Take(4).Concat(new byte[] { 104, 101, 108, 108, 111 }).ToArray()));
        Assert.Equal("hello", await reading);

        offer.Finish();
        Assert.Equal(7u, (await mac.ReadAsync(FrameType.OfferDone)).UInt32At(0));
    }

    [Fact]
    public async Task ReadingFailsInsteadOfHangingWhenTheMacDisappears()
    {
        FileOffer offer;
        Task<int> reading;
        using (FakeMac mac = await ConnectKnownAsync())
        {
            await mac.SendAsync(Item(1, "a.txt", 5));
            await mac.SendAsync(new Frame(FrameType.OfferEnd, 0, 0, 0, 1, 0, 0, 0, 1));
            offer = await handler.Offer.Task;
            reading = Task.Run(() => offer.Open(offer.Items[0]).Read(new byte[5], 5));
            await mac.ReadAsync(FrameType.Read);
        }
        await Assert.ThrowsAsync<IOException>(() => reading);
    }

    private async Task<FakeMac> ConnectKnownAsync(byte[]? knownToken = null)
    {
        byte[] token = knownToken ?? Pairing.RandomSecret();
        macs.Save(new Guid(MacId), Pairing.Hash(token));
        FakeMac mac = await FakeMac.ConnectAsync(server.Port);
        await mac.SendAsync(Hello(1, token));
        await mac.ReadAsync(FrameType.Welcome);
        await mac.ReadAsync(FrameType.Screens);
        return mac;
    }

    private static Frame Item(byte offer, string path, byte size, byte flags = 0) => new(FrameType.OfferItem,
        new byte[] { 0, 0, 0, offer, flags, 0, 0, 0, 0, 0, 0, 0, size }.Concat(System.Text.Encoding.UTF8.GetBytes(path)).ToArray());

    private static Frame Hello(byte kind, byte[]? token = null) =>
        new(FrameType.Hello, new[] { Frame.ProtocolVersion, kind }.Concat(MacId).Concat(token ?? Array.Empty<byte>()).ToArray());

    private sealed class FakeMac(TcpClient client, SslStream stream, byte[] certificateHash) : IDisposable
    {
        public static async Task<FakeMac> ConnectAsync(int port)
        {
            TcpClient client = new();
            await client.ConnectAsync("127.0.0.1", port);
            byte[] hash = Array.Empty<byte>();
            SslStream stream = new(client.GetStream(), false, (_, certificate, _, _) =>
            {
                hash = Pairing.Hash(certificate!.GetRawCertData());
                return true;
            });
            await stream.AuthenticateAsClientAsync("InterTwin", null, SslProtocols.Tls12, false);
            return new FakeMac(client, stream, hash);
        }

        public async Task<string> StartPairingAsync()
        {
            await SendAsync(Hello(0));
            byte[] commitment = (await ReadAsync(FrameType.Commit)).Payload;
            byte[] nonce = Pairing.RandomSecret();
            await SendAsync(new Frame(FrameType.Nonce, nonce));
            byte[] pcNonce = (await ReadAsync(FrameType.Reveal)).Payload;
            Assert.Equal(commitment, Pairing.Commitment(pcNonce));
            return Pairing.Code(certificateHash, nonce, pcNonce);
        }

        public async Task SendAsync(Frame frame)
        {
            byte[] bytes = frame.Encode();
            await stream.WriteAsync(bytes, 0, bytes.Length);
        }

        public async Task<Frame> ReadAsync(FrameType expected)
        {
            Task<Frame> reading = Frame.ReadAsync(stream);
            Assert.Same(reading, await Task.WhenAny(reading, Task.Delay(TimeSpan.FromSeconds(10))));
            Frame frame = await reading;
            Assert.Equal(expected, frame.Type);
            return frame;
        }

        public void Dispose()
        {
            stream.Dispose();
            client.Dispose();
        }
    }

    private sealed class FakeMacs : IPairedMacs
    {
        private readonly ConcurrentDictionary<Guid, byte[]> saved = new();
        public byte[]? TokenHash(Guid mac) => saved.TryGetValue(mac, out byte[]? hash) ? hash : null;
        public void Save(Guid mac, byte[] tokenHash) => saved[mac] = tokenHash;
        public void Clear() => saved.Clear();
    }

    private sealed class FakeHandler : ILinkHandler
    {
        public ConcurrentQueue<string> Log { get; } = new();
        public TaskCompletionSource<string> ShownCode { get; } = new();
        public TaskCompletionSource<bool>? Answer { get; set; }

        public Task<bool> ConfirmCodeAsync(string code, CancellationToken cancelled)
        {
            ShownCode.TrySetResult(code);
            return Answer?.Task ?? Task.FromResult(true);
        }

        public void Connected() { }
        public void Disconnected() { }
        public IReadOnlyList<ScreenInfo> Screens() => new[] { new ScreenInfo("a", "A", 0, 0, 1920, 1080, 1) };
        public void Enter() => Log.Enqueue("enter");
        public void Point(int screen, ushort x, ushort y) => Log.Enqueue($"point {screen} {x} {y}");
        public void Key(ushort code, bool isExtended, bool down, char plain, char typed) => Log.Enqueue($"key {code} {isExtended} {down}");
        public void Text(string text) => Log.Enqueue("text " + text);
        public void Button(int button, bool down) { }
        public void Scroll(int dx, int dy) { }
        public void Leave() { }
        public void ShareClipboard(bool isOn) { }
        public void ClipReceived(Clip clip) { }
        public void Capture() { }
        public void EndCapture(int screen, ushort x, ushort y) { }
        public TaskCompletionSource<FileOffer> Offer { get; } = new();
        public void BeginFileDrag(FileOffer offer) => Offer.TrySetResult(offer);
        public void DropFiles(uint offer) { }
        public void CancelFileDrag(uint offer) { }
    }
}
