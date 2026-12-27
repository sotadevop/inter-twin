using System;
using System.Collections.Concurrent;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Runtime.InteropServices;
using System.Text;
using System.Threading.Tasks;
using InterTwin.Core;
using Microsoft.Win32.SafeHandles;

namespace InterTwin.App;

/// <summary>
/// Marks dropped files that the Mac downloaded from the internet, so that Windows warns before it opens
/// them, as if this PC had downloaded them ("Mark of the Web").
///
/// Explorer does this by itself only for the first file of a drop (see <see cref="VirtualFiles"/>), and
/// doesn't tell where the files went. So this watches which of them appear on the drives during the drop.
/// </summary>
internal sealed class DownloadMarks
{
    /// <summary>Windows reports new files with a small delay.</summary>
    private static readonly TimeSpan ReportDelay = TimeSpan.FromMilliseconds(500);
    private const int LargestBuffer = 64 * 1024;

    private readonly ILookup<string, string> expected;
    private readonly ConcurrentDictionary<string, bool> found = new(StringComparer.OrdinalIgnoreCase);
    private readonly List<FileSystemWatcher> watchers = new();
    private readonly object gate = new();
    private Task? finishing;

    public DownloadMarks(IEnumerable<OfferedItem> items)
    {
        expected = items.Where(item => item.IsFromInternet && !item.IsFolder)
            .ToLookup(item => Path.GetFileName(item.Path), item => "\\" + item.Path, StringComparer.OrdinalIgnoreCase);
        // In the background, because a sleeping drive may answer slowly.
        Started = expected.Count == 0 ? Task.CompletedTask : Task.Run(() =>
        {
            foreach (DriveInfo drive in DriveInfo.GetDrives()) { Watch(drive); }
        });
    }

    internal Task Started { get; }

    /// <summary>Call it when the drop is over. More calls do nothing.</summary>
    public Task FinishAsync()
    {
        lock (gate) { return finishing ??= MarkAsync(); }
    }

    private void Watch(DriveInfo drive)
    {
        if (drive.DriveType is not (DriveType.Fixed or DriveType.Removable)) { return; }
        FileSystemWatcher? watcher = null;
        try
        {
            if (!drive.IsReady) { return; }
            watcher = new FileSystemWatcher(drive.RootDirectory.FullName)
            {
                IncludeSubdirectories = true,
                NotifyFilter = NotifyFilters.FileName,
                InternalBufferSize = LargestBuffer,
            };
            watcher.Created += (_, e) => Appeared(e.FullPath);
            watcher.Renamed += (_, e) => Appeared(e.FullPath);
            watcher.EnableRaisingEvents = true;
            watchers.Add(watcher);
        }
        catch (Exception problem) when (problem is IOException or ArgumentException or UnauthorizedAccessException)
        {
            watcher?.Dispose(); // the drive was just removed, or can't be watched
        }
    }

    private void Appeared(string path)
    {
        string name = path.Substring(path.LastIndexOf('\\') + 1);
        if (expected[name].Any(end => path.EndsWith(end, StringComparison.OrdinalIgnoreCase))) { found[path] = true; }
    }

    private async Task MarkAsync()
    {
        await Started.ConfigureAwait(false);
        if (watchers.Count == 0) { return; }
        await Task.Delay(ReportDelay).ConfigureAwait(false);
        watchers.ForEach(watcher => watcher.Dispose());
        foreach (string path in found.Keys) { Mark(path); }
    }

    /// <summary>Windows keeps the mark in a hidden stream next to the contents. An existing mark stays.</summary>
    private static void Mark(string path)
    {
        const uint write = 0x40000000, shareRead = 1, onlyIfNew = 1;
        if (!File.Exists(path)) { return; }
        // .NET Framework can't open such streams by name. The prefix allows long paths.
        using SafeFileHandle stream = CreateFile(@"\\?\" + path + ":Zone.Identifier", write, shareRead, IntPtr.Zero, onlyIfNew, 0, IntPtr.Zero);
        if (stream.IsInvalid) { return; } // already marked, or a drive that can't store marks
        byte[] mark = Encoding.ASCII.GetBytes("[ZoneTransfer]\r\nZoneId=3\r\n"); // 3 = internet
        try
        {
            using FileStream file = new(stream, FileAccess.Write);
            file.Write(mark, 0, mark.Length);
        }
        catch (IOException) { } // the drive is full or was removed
    }

    [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
    private static extern SafeFileHandle CreateFile(string name, uint access, uint share, IntPtr security, uint mode, uint flags, IntPtr template);
}
