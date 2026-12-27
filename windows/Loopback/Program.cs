using System;
using System.Collections.Concurrent;
using System.Collections.Generic;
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
handler.Server = server;
server.Start();
Console.WriteLine($"Listening on {server.Port}");
while (true)
{
    server.OpenPairing(TimeSpan.FromSeconds(5));
    await Task.Delay(500);
}

/// <summary>A key at the position of A that types Q, as on a French keyboard.</summary>
internal sealed class French : IKeyboardLayout
{
    public ushort PositionOf(char symbol) => 0;
    public string Typed(ushort code, bool shift, bool altGr = false) => "q";
}

internal sealed class Macs : IPairedMacs
{
    private readonly ConcurrentDictionary<Guid, byte[]> saved = new();
    public byte[]? TokenHash(Guid mac) => saved.TryGetValue(mac, out byte[]? hash) ? hash : null;
    public void Save(Guid mac, byte[] tokenHash) => saved[mac] = tokenHash;
    public void Clear() => saved.Clear();
}

internal sealed class Handler : ILinkHandler
{
    private string label = "Test";

    public LinkServer? Server { get; set; }

    public Task<bool> ConfirmCodeAsync(string code, CancellationToken cancelled) => Task.FromResult(true);
    public void Connected()
    {
        Console.WriteLine("connected");
        Server?.OpenPairing(TimeSpan.FromSeconds(5)); // each pairing uses the slot up, and the next test needs one
    }
    public void Disconnected() => Console.WriteLine("disconnected");
    public IReadOnlyList<ScreenInfo> Screens() => [new ScreenInfo("test", label, 0, 0, 1920, 1080, 1.5)];
    public void Enter() { }
    public void Key(ushort code, bool isExtended, bool down, char plain, char typed) => Report($"key {code} {plain} {typed}");

    // Reports back what arrived, so the Mac test can check it.
    public void Point(int screen, ushort x, ushort y) => Report($"point {screen} {x} {y}");
    public void Text(string text)
    {
        // Plays a person who drags this file or folder to the Mac and lets go.
        if (text.StartsWith("drag ", StringComparison.Ordinal))
        {
            Server?.OfferFiles([text[5..]], _ => { });
            Server?.DropFiles();
        }
        else { Report("text " + text); }
    }

    private void Report(string text)
    {
        label = text;
        Server?.ScreensChanged();
    }

    public void Button(int button, bool down) { }
    public void Scroll(int dx, int dy) { }
    public void Leave() { }
    public void ShareClipboard(bool isOn) { }
    // Sends the same thing back, so the Mac test can compare it.
    public void ClipReceived(Clip clip) => Server?.OfferClip(clip);
    // Plays the mouse and keyboard of the PC, so the Mac test sees real messages.
    public void Capture()
    {
        LocalPointer pointer = new(frame => Server?.SendInput(frame));
        pointer.Capture();
        pointer.Moved(10, -2, 0, 0);
        pointer.Button(0, down: true);
        new LocalKeys(frame => Server?.SendInput(frame)).Key(0x1E, false, down: true, isCaptured: true, new French());
    }
    public void EndCapture(int screen, ushort x, ushort y) => Report($"released {screen} {x} {y}");

    // Plays Explorer: reads everything after the drop, and reports a checksum.
    private FileOffer? held;
    public void BeginFileDrag(FileOffer offer) => held = offer;
    public void CancelFileDrag(uint offer) => Report("cancelled");
    public void DropFiles(uint id) => Task.Run(() =>
    {
        FileOffer offer = held!;
        List<string> results = [];
        foreach (OfferedItem item in offer.Items)
        {
            if (item.IsFolder) { results.Add(item.Path); continue; }
            byte[] contents = new byte[item.Size];
            int read = offer.Open(item).Read(contents, contents.Length);
            results.Add($"{item.Path} {read} {Convert.ToHexString(Pairing.Hash(contents))[..8]}");
        }
        offer.Finish();
        // Screen names are cut off after 60 characters, so only a checksum of the whole list goes back.
        byte[] all = System.Text.Encoding.UTF8.GetBytes(string.Join(";", results));
        Report("files " + Convert.ToHexString(Pairing.Hash(all))[..8]);
    });
}
