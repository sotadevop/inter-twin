using System;
using System.Collections.Concurrent;
using System.Globalization;
using System.Net;
using System.Threading;
using System.Threading.Tasks;
using InterTwin.Core;

// Test helper. It confirms every pairing by itself, so it only accepts connections from this
// same computer, and must never be part of the app.
int port = int.Parse(args[0], CultureInfo.InvariantCulture);
Handler handler = new();
using LinkServer server = new(Certificates.Load(Certificates.CreatePfx()), new Macs(), handler, port, IPAddress.Loopback);
server.Start();
Console.WriteLine($"Listening on {server.Port}");
while (true)
{
    server.OpenPairing(TimeSpan.FromSeconds(5));
    await Task.Delay(500);
}

internal sealed class Macs : IPairedMacs
{
    private readonly ConcurrentDictionary<Guid, byte[]> saved = new();
    public byte[]? TokenHash(Guid mac) => saved.TryGetValue(mac, out byte[]? hash) ? hash : null;
    public void Save(Guid mac, byte[] tokenHash) => saved[mac] = tokenHash;
}

internal sealed class Handler : ILinkHandler
{
    private readonly ScreenArea screen = new(0, 0, 65536, 1080, 1);
    private PointerMap? map;

    public Task<bool> ConfirmCodeAsync(string code, CancellationToken cancelled) => Task.FromResult(true);
    public void Connected() => Console.WriteLine("connected");
    public void Disconnected() => Console.WriteLine("disconnected");
    public void Enter(ushort position)
    {
        map = new PointerMap([screen], screen);
        map.Enter(position);
    }
    public ushort? Move(double dx, double dy) => map?.Move(dx, dy);
    public void Button(int button, bool down) { }
    public void Scroll(int dx, int dy) { }
    public void Leave() { }
}
