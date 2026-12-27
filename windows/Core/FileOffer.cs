using System;
using System.Collections.Generic;
using System.Linq;
using System.Threading.Tasks;

namespace InterTwin.Core;

/// <summary>One file or folder that is being dragged over from the Mac.</summary>
public sealed class OfferedItem(int number, string path, bool isFolder, long size, bool isFromInternet = false)
{
    /// <summary>The item's place in the Mac's list. The Mac is only ever asked by number, never by path.</summary>
    public int Number { get; } = number;
    /// <summary>Relative and safe for Windows, for example "Holiday\beach.jpg".</summary>
    public string Path { get; } = path;
    public bool IsFolder { get; } = isFolder;
    public long Size { get; } = size;
    /// <summary>The Mac has marked it as a download.</summary>
    public bool IsFromInternet { get; } = isFromInternet;
}

/// <summary>Everything that is dragged over in one go, and a way to read the contents.</summary>
public sealed class FileOffer(uint id, IReadOnlyList<OfferedItem> items, int skipped, IRemoteFiles files)
{
    public uint Id { get; } = id;
    public IReadOnlyList<OfferedItem> Items { get; } = items;
    /// <summary>Items whose names Windows can't store.</summary>
    public int Skipped { get; } = skipped;

    public RemoteFileReader Open(OfferedItem item) => new(files, Id, item);
    /// <summary>Tells the Mac that nobody will read these files any more.</summary>
    public void Finish() => files.Finish(Id);
}

/// <summary>Reads pieces of files from the Mac.</summary>
public interface IRemoteFiles
{
    Task<byte[]> ReadAsync(uint offer, int item, long offset, int length);
    void Finish(uint offer);
}

/// <summary>Turns names from the Mac into names that are allowed and harmless on Windows.</summary>
public static class SafePath
{
    /// <summary>The limit of the structure that hands names to Explorer, minus its closing zero.</summary>
    private const int MaxLength = 259;
    private const string Forbidden = "<>:\"|?*\\";

    private static readonly HashSet<string> Devices = new(
        new[] { "CON", "PRN", "AUX", "NUL", "CONIN$", "CONOUT$" }
            // Windows also takes the small raised digits for 1, 2 and 3.
            .Concat("123456789\u00b9\u00b2\u00b3".SelectMany(digit => new[] { "COM" + digit, "LPT" + digit })),
        StringComparer.OrdinalIgnoreCase);

    /// <summary>Returns null if there is no safe form. "..", for example, could lead out of the chosen folder.</summary>
    public static string? FromMac(string path)
    {
        List<string> parts = new();
        foreach (string part in path.Split('/'))
        {
            if (part is "" or "." or "..") { return null; }
            string clean = new string(part.Select(c => c < ' ' || Forbidden.IndexOf(c) >= 0 || IsDirectionMark(c) ? '_' : c).ToArray()).TrimEnd(' ', '.');
            if (clean.Length == 0) { clean = "_"; }
            // Windows treats names like "con.txt" as devices, not files.
            if (Devices.Contains(clean.Split('.')[0].TrimEnd())) { clean = "_" + clean; }
            parts.Add(clean);
        }
        string joined = string.Join("\\", parts);
        return joined.Length <= MaxLength ? joined : null;
    }

    /// <summary>These invisible marks reverse the text after them, so "gpj.exe" could look like "exe.jpg".</summary>
    private static bool IsDirectionMark(char c) => c is (>= '\u202A' and <= '\u202E') or (>= '\u2066' and <= '\u2069');
}
