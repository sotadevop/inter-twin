using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.IO;
using System.Linq;
using System.Runtime.InteropServices;
using System.Threading;
using System.Threading.Tasks;
using System.Windows.Forms;
using InterTwin.App;
using InterTwin.Core;
using Microsoft.Win32.SafeHandles;
using Xunit;
using ComDataObject = System.Runtime.InteropServices.ComTypes.IDataObject;

namespace InterTwin.AppTests;

/// <summary>Drops our virtual files onto a real folder, using the same Windows code that Explorer uses.</summary>
public class ExplorerDropTests
{
    [Fact]
    public async Task ExplorerCopiesFilesAndFoldersCompletely()
    {
        byte[] large = new byte[3_000_001];
        new Random(1).NextBytes(large);
        FakeMac mac = new(new Dictionary<int, byte[]> { [1] = large, [2] = new byte[] { 104, 105 }, [3] = Array.Empty<byte>() });
        FileOffer offer = new(1, new[]
        {
            new OfferedItem(0, "Trip", true, 0),
            new OfferedItem(1, "Trip\\large.bin", false, large.Length, isFromInternet: true),
            new OfferedItem(2, "h\u00e4llo.txt", false, 2, isFromInternet: true),
            new OfferedItem(3, "empty.txt", false, 0),
        }, 0, mac);

        string folder = Path.Combine(Path.GetTempPath(), "InterTwinTest-" + Guid.NewGuid().ToString("N"));
        Directory.CreateDirectory(folder);
        try
        {
            DownloadMarks marks = new(offer.Items);
            await marks.Started;
            DropAndWait(offer, folder, mac);
            await marks.FinishAsync();

            Assert.True(mac.IsFinished);
            Assert.Equal(large, File.ReadAllBytes(Path.Combine(folder, "Trip", "large.bin")));
            Assert.Equal("hi", File.ReadAllText(Path.Combine(folder, "h\u00e4llo.txt")));
            Assert.Equal(0, new FileInfo(Path.Combine(folder, "empty.txt")).Length);
            Assert.True(IsMarkedAsDownload(Path.Combine(folder, "h\u00e4llo.txt")));
            Assert.True(IsMarkedAsDownload(Path.Combine(folder, "Trip", "large.bin")));
            Assert.False(IsMarkedAsDownload(Path.Combine(folder, "empty.txt")));
        }
        finally
        {
            Directory.Delete(folder, recursive: true);
        }
    }

    [Fact]
    public void ExplorerMarksTheFirstDownloadByItself()
    {
        FakeMac mac = new(new Dictionary<int, byte[]> { [0] = new byte[] { 104, 105 } });
        FileOffer offer = new(1, new[] { new OfferedItem(0, "setup.exe", false, 2, isFromInternet: true) }, 0, mac);
        string folder = Path.Combine(Path.GetTempPath(), "InterTwinTest-" + Guid.NewGuid().ToString("N"));
        Directory.CreateDirectory(folder);
        try
        {
            DropAndWait(offer, folder, mac);
            Assert.True(IsMarkedAsDownload(Path.Combine(folder, "setup.exe")));
        }
        finally
        {
            Directory.Delete(folder, recursive: true);
        }
    }

    private static void DropAndWait(FileOffer offer, string folder, FakeMac mac)
    {
        Exception? problem = null;
        Thread thread = new(() =>
        {
            try { Drop(offer, folder, mac); } catch (Exception caught) { problem = caught; }
        });
        thread.SetApartmentState(ApartmentState.STA);
        thread.Start();
        Assert.True(thread.Join(TimeSpan.FromSeconds(60)), "The drop didn't end.");
        Assert.Null(problem);
    }

    /// <summary>Windows keeps the mark next to the contents, in a hidden stream that .NET Framework can't open.</summary>
    private static bool IsMarkedAsDownload(string file)
    {
        using SafeFileHandle stream = CreateFile(file + ":Zone.Identifier", 0x80000000, 1, IntPtr.Zero, 3, 0, IntPtr.Zero);
        if (stream.IsInvalid) { return false; }
        using StreamReader reader = new(new FileStream(stream, FileAccess.Read));
        return reader.ReadToEnd().Contains("ZoneId=3");
    }

    private static void Drop(FileOffer offer, string folder, FakeMac mac)
    {
        OleInitialize(IntPtr.Zero);
        VirtualFiles files = new(offer, offer.Finish);
        Guid itemId = typeof(IShellItem).GUID;
        Marshal.ThrowExceptionForHR(SHCreateItemFromParsingName(folder, IntPtr.Zero, ref itemId, out IShellItem item));
        Guid handler = new("3981e225-f559-11d3-8e3a-00c04f6837d5"); // BHID_SFUIObject
        Guid targetId = typeof(IDropTarget).GUID;
        IDropTarget target = (IDropTarget)item.BindToHandler(IntPtr.Zero, ref handler, ref targetId);

        const int leftButton = 1, copy = 1;
        int effect = copy;
        target.DragEnter(files, leftButton, 0, ref effect);
        Assert.Equal(copy, effect);
        target.Drop(files, 0, 0, ref effect);

        Stopwatch waited = Stopwatch.StartNew();
        while (files.IsCopying && waited.Elapsed < TimeSpan.FromSeconds(45))
        {
            Application.DoEvents(); // Explorer's background copy talks to this thread
            Thread.Sleep(5);
        }
        if (!mac.IsFinished) { offer.Finish(); }
    }

    private sealed class FakeMac(Dictionary<int, byte[]> contents) : IRemoteFiles
    {
        public bool IsFinished { get; private set; }
        public Task<byte[]> ReadAsync(uint offer, int item, long offset, int length) =>
            Task.Run(() => contents[item].Skip((int)offset).Take(length).ToArray());
        public void Finish(uint offer) => IsFinished = true;
    }

    [ComImport, Guid("43826d1e-e718-42ee-bc55-a1e261c37bfe"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    private interface IShellItem
    {
        [return: MarshalAs(UnmanagedType.IUnknown)]
        object BindToHandler(IntPtr context, ref Guid handler, ref Guid type);
    }

    [ComImport, Guid("00000122-0000-0000-C000-000000000046"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    private interface IDropTarget
    {
        void DragEnter(ComDataObject data, int keys, long point, ref int effect);
        void DragOver(int keys, long point, ref int effect);
        void DragLeave();
        void Drop(ComDataObject data, int keys, long point, ref int effect);
    }

    [DllImport("shell32.dll", CharSet = CharSet.Unicode)]
    private static extern int SHCreateItemFromParsingName(string path, IntPtr context, ref Guid type, out IShellItem item);

    [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
    private static extern SafeFileHandle CreateFile(string name, uint access, uint share, IntPtr security, uint mode, uint flags, IntPtr template);

    [DllImport("ole32.dll")]
    private static extern int OleInitialize(IntPtr reserved);
}
