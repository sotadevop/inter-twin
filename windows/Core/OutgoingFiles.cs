using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Runtime.InteropServices;
using System.Text;
using System.Threading.Tasks;

namespace InterTwin.Core;

/// <summary>
/// Offers dragged files to the Mac and, after the button was let go, sends the contents it asks for.
/// Everything slow happens in one background queue, so the pointer keeps moving.
/// </summary>
internal sealed class OutgoingFiles(Func<Frame, Task> send)
{
    private readonly object gate = new();
    private readonly Dictionary<uint, Offer> offers = new();
    private Task work = Task.CompletedTask;
    private uint lastOffer;
    /// <summary>Kept open, because the Mac asks for the pieces of a file one after the other. Only used in the queue.</summary>
    private (uint Offer, int Item, FileStream Stream)? open;

    public void Add(IReadOnlyList<string> paths, Action<string> report)
    {
        Offer offer = new();
        uint id;
        lock (gate)
        {
            id = ++lastOffer;
            offers[id] = offer;
        }
        Enqueue(() => ListAsync(id, offer, paths, report));
    }

    /// <summary>The person let go. Just dragging something across doesn't share its contents.</summary>
    public void Drop()
    {
        lock (gate)
        {
            if (offers.TryGetValue(lastOffer, out Offer? offer)) { offer.IsDropped = true; }
        }
    }

    /// <summary>Request: number (4), offer (4), item (4), offset (8), length (4).</summary>
    public void Read(Frame frame)
    {
        frame.Expect(24);
        uint request = frame.UInt32At(0), id = frame.UInt32At(4), item = frame.UInt32At(8), length = frame.UInt32At(20);
        long offset = ((long)frame.UInt32At(12) << 32) | frame.UInt32At(16);
        if (length > RemoteFileReader.PieceSize || offset < 0) { throw new InvalidDataException("The Mac asked for an impossible piece."); }
        Enqueue(() => send(Piece(id, item, offset, (int)length) is { } piece
            ? new Frame(FrameType.Data, Frame.Bytes(request).Concat(piece).ToArray())
            : new Frame(FrameType.ReadFailed, Frame.Bytes(request))));
    }

    /// <summary>The Mac has everything it needs. From now on it can't read these files any more.</summary>
    public void Finish(uint id)
    {
        lock (gate) { offers.Remove(id); }
        Enqueue(() =>
        {
            if (open?.Offer == id) { CloseFile(); }
            return Task.CompletedTask;
        });
    }

    public void Close()
    {
        lock (gate) { offers.Clear(); }
        Enqueue(() =>
        {
            CloseFile();
            return Task.CompletedTask;
        });
    }

    private async Task ListAsync(uint id, Offer offer, IReadOnlyList<string> paths, Action<string> report)
    {
        List<LocalItem> items = new();
        try
        {
            foreach (string path in paths) { LocalItem.Add(path, "", items); }
        }
        catch (LocalItem.TooManyException)
        {
            report($"That's more than {LocalItem.Most} files at once. Drag fewer, or put them in a ZIP first.");
            items.Clear();
        }
        if (items.Count == 0)
        {
            lock (gate) { offers.Remove(id); }
            await send(new Frame(FrameType.OfferCancel, Frame.Bytes(id))).ConfigureAwait(false);
            return;
        }
        lock (gate) { offer.Items = items; }
        foreach (LocalItem item in items) { await send(item.Encode(id)).ConfigureAwait(false); }
        await send(new Frame(FrameType.OfferEnd, Frame.Bytes(id).Concat(Frame.Bytes((uint)items.Count)).ToArray())).ConfigureAwait(false);
    }

    private byte[]? Piece(uint id, uint number, long offset, int length)
    {
        LocalItem item;
        lock (gate)
        {
            if (!offers.TryGetValue(id, out Offer? offer) || !offer.IsDropped || number >= offer.Items.Count) { return null; }
            item = offer.Items[(int)number];
        }
        if (item.IsFolder) { return null; }
        try
        {
            if (open is not { } file || file.Offer != id || file.Item != number)
            {
                CloseFile();
                file = (id, (int)number, new FileStream(item.FullPath, FileMode.Open, FileAccess.Read, FileShare.ReadWrite | FileShare.Delete));
                open = file;
            }
            file.Stream.Position = offset;
            byte[] piece = new byte[length];
            int read = 0;
            while (read < length && file.Stream.Read(piece, read, length - read) is > 0 and int count) { read += count; }
            if (read < length) { Array.Resize(ref piece, read); }
            return piece;
        }
        catch (Exception problem) when (problem is IOException or UnauthorizedAccessException or NotSupportedException)
        {
            return null;
        }
    }

    private void CloseFile()
    {
        open?.Stream.Dispose();
        open = null;
    }

    private void Enqueue(Func<Task> action)
    {
        lock (gate) { work = RunAfterAsync(work, action); }
    }

    private static async Task RunAfterAsync(Task before, Func<Task> action)
    {
        await before.ConfigureAwait(false);
        await Task.Yield(); // never on the caller's thread, which may be a Windows hook
        try
        {
            await action().ConfigureAwait(false);
        }
        catch (Exception problem) when (problem is IOException or ObjectDisposedException or InvalidOperationException)
        {
            // The connection ended, and the read loop deals with that.
        }
    }

    private sealed class Offer
    {
        public IReadOnlyList<LocalItem> Items { get; set; } = Array.Empty<LocalItem>();
        public bool IsDropped { get; set; }
    }
}

/// <summary>A file or folder on this PC that is being dragged to the Mac.</summary>
internal sealed class LocalItem(string fullPath, string path, bool isFolder, long size)
{
    /// <summary>The same limit as on the Mac. Listing more would also take too long while you hold the files.</summary>
    public const int Most = 10_000;
    /// <summary>Files that Windows makes for itself.</summary>
    private static readonly HashSet<string> LeftOut = new(new[] { "desktop.ini", "Thumbs.db" }, StringComparer.OrdinalIgnoreCase);

    public string FullPath { get; } = fullPath;
    /// <summary>How the item is called on the Mac, for example "Holiday/beach.jpg".</summary>
    public string Path { get; } = path;
    public bool IsFolder { get; } = isFolder;

    /// <summary>Adds the item and everything inside it.</summary>
    public static void Add(string fullPath, string folder, List<LocalItem> items)
    {
        string name = System.IO.Path.GetFileName(fullPath);
        if (name.Length == 0 || LeftOut.Contains(name)) { return; } // a whole drive has no name
        try
        {
            FileAttributes attributes = File.GetAttributes(fullPath);
            // Links are left out: they could point to anything, also outside the dragged folder.
            if ((attributes & FileAttributes.ReparsePoint) != 0 && IsLink(fullPath)) { return; }
            bool isFolder = (attributes & FileAttributes.Directory) != 0;
            if (items.Count >= Most) { throw new TooManyException(); }
            items.Add(new LocalItem(fullPath, folder + name, isFolder, isFolder ? 0 : new FileInfo(fullPath).Length));
            if (!isFolder) { return; }
            foreach (string child in Directory.EnumerateFileSystemEntries(fullPath)) { Add(child, folder + name + "/", items); }
        }
        catch (Exception problem) when (problem is IOException or UnauthorizedAccessException or NotSupportedException)
        {
            // Windows doesn't let this person read it, so it's left out.
        }
    }

    public Frame Encode(uint offer) => new(FrameType.OfferItem, Frame.Bytes(offer)
        .Concat(new[] { (byte)(IsFolder ? 1 : 0) })
        .Concat(Frame.Bytes((uint)(size >> 32))).Concat(Frame.Bytes((uint)size))
        .Concat(Encoding.UTF8.GetBytes(Path)).ToArray());

    /// <summary>OneDrive marks its files in a similar way, but those aren't links.</summary>
    private static bool IsLink(string path)
    {
        const uint standsForAnother = 0x20000000; // the "name surrogate" bit of the reparse tag
        if (!RuntimeInformation.IsOSPlatform(OSPlatform.Windows)) { return true; }
        IntPtr search = FindFirstFile(path, out FoundFile found);
        if (search == (IntPtr)(-1)) { return true; }
        FindClose(search);
        return (found.ReparseTag & standsForAnother) != 0;
    }

    internal sealed class TooManyException : Exception { }

    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
    private struct FoundFile
    {
        public uint Attributes;
        public System.Runtime.InteropServices.ComTypes.FILETIME Created, Accessed, Written; // a "long" would be aligned differently
        public uint SizeHigh, SizeLow, ReparseTag, Reserved;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 260)] public string Name;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 14)] public string ShortName;
    }

    [DllImport("kernel32.dll", CharSet = CharSet.Unicode, EntryPoint = "FindFirstFileW")]
    private static extern IntPtr FindFirstFile(string path, out FoundFile found);

    [DllImport("kernel32.dll")]
    private static extern bool FindClose(IntPtr search);
}
