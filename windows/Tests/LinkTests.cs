using System;
using System.Collections.Concurrent;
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
    public async Task PairsThenReconnectsWithTheTokenAndMoves()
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
        }

        using FakeMac again = await FakeMac.ConnectAsync(server.Port);
        await again.SendAsync(Hello(1, token));
        await again.ReadAsync(FrameType.Welcome);
        await again.SendAsync(new Frame(FrameType.Enter, 0x80, 0));
        await again.SendAsync(new Frame(FrameType.Move, 0, 16, 0xff, 0xe8));
        Assert.Equal(0x1234, (await again.ReadAsync(FrameType.Leave)).UInt16At(0));
        Assert.Contains("enter 32768", handler.Log);
        Assert.Contains("move 1 -1.5", handler.Log);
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
        await mac.SendAsync(new Frame(FrameType.Move, 0, 16, 0, 16));
        await Assert.ThrowsAnyAsync<IOException>(() => mac.ReadAsync(FrameType.Welcome));
        Assert.Empty(handler.Log);
    }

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
        public void Enter(ushort position) => Log.Enqueue($"enter {position}");
        public ushort? Move(double dx, double dy)
        {
            Log.Enqueue(FormattableString.Invariant($"move {dx} {dy}"));
            return 0x1234;
        }
        public void Button(int button, bool down) { }
        public void Scroll(int dx, int dy) { }
        public void Leave() { }
    }
}
