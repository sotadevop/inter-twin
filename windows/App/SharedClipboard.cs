using System;
using System.Drawing;
using System.Drawing.Imaging;
using System.IO;
using System.Linq;
using System.Runtime.InteropServices;
using System.Text;
using System.Threading;
using System.Windows.Forms;
using InterTwin.Core;

namespace InterTwin.App;

/// <summary>
/// Gives the Mac what was copied here, and the other way round. Nothing is read until the pointer
/// goes to the Mac, and what a password manager marks as private is never read at all.
/// </summary>
internal sealed class SharedClipboard : IDisposable
{
    private static readonly TimeSpan ExitLimit = TimeSpan.FromSeconds(3);
    /// <summary>A small file can unpack to a huge picture. This is more than any screen or camera needs.</summary>
    private const long MostPixels = 100_000_000;

    private readonly Action<Clip> offer;
    private readonly Thread thread;
    private readonly ManualResetEventSlim isReady = new();
    private Control? home;
    private bool isOn;
    /// <summary>Windows counts every change of the clipboard. Older things aren't sent.</summary>
    private uint seen = GetClipboardSequenceNumber();

    public SharedClipboard(Action<Clip> offer)
    {
        this.offer = offer;
        // The program that copied something may answer slowly, and only its own thread may wait for that.
        thread = new Thread(Run) { IsBackground = true, Name = "Clipboard" };
        thread.SetApartmentState(ApartmentState.STA);
        thread.Start();
        isReady.Wait();
    }

    public void Turn(bool on) => OnThread(() =>
    {
        if (on && !isOn) { seen = GetClipboardSequenceNumber(); } // only what is copied from now on
        isOn = on;
    });

    /// <summary>The pointer goes to the Mac.</summary>
    public void Share() => OnThread(() =>
    {
        uint now = GetClipboardSequenceNumber();
        if (!isOn || now == seen) { return; }
        seen = now;
        try
        {
            if (Read() is { } clip) { offer(clip); }
        }
        catch (ExternalException) { seen = now - 1; } // another program is using it, so try again next time
    });

    public void Put(Clip clip) => OnThread(() =>
    {
        if (!isOn) { return; }
        try
        {
            if (Unpack(clip) is not { } data) { return; }
            Clipboard.SetDataObject(data, copy: true, retryTimes: 5, retryDelay: 50);
            seen = GetClipboardSequenceNumber(); // don't send it back
        }
        catch (ExternalException) { } // another program keeps the clipboard, so this copy is lost
    });

    public void Dispose()
    {
        OnThread(Application.ExitThread);
        thread.Join(ExitLimit);
    }

    internal static Clip? Read()
    {
        IDataObject? data = Clipboard.GetDataObject();
        if (data == null || IsPrivate(data) || data.GetDataPresent(DataFormats.FileDrop)) { return null; }
        if (data.GetData(DataFormats.UnicodeText) is string { Length: > 0 } text)
        {
            return new Clip(ClipKind.Text, Encoding.UTF8.GetBytes(text.Replace("\r\n", "\n")));
        }
        if (data.GetData("PNG", autoConvert: false) is MemoryStream png) { return new Clip(ClipKind.Png, png.ToArray()); }
        if (data.GetData(DataFormats.Bitmap) is not Bitmap picture) { return null; }
        using (picture)
        {
            using MemoryStream packed = new();
            picture.Save(packed, ImageFormat.Png);
            return new Clip(ClipKind.Png, packed.ToArray());
        }
    }

    /// <summary>Password managers use these names, which Windows defines for its own clipboard history.</summary>
    private static bool IsPrivate(IDataObject data)
    {
        if (data.GetDataPresent("ExcludeClipboardContentFromMonitorProcessing") || data.GetDataPresent("Clipboard Viewer Ignore")) { return true; }
        return new[] { "CanIncludeInClipboardHistory", "CanUploadToCloudClipboard" }.Any(name =>
            data.GetData(name) is MemoryStream { Length: >= 4 } value && value.ToArray().Take(4).All(part => part == 0));
    }

    internal static DataObject? Unpack(Clip clip)
    {
        DataObject data = new();
        // It's meant for the next paste, not for the clipboard history or Microsoft's cloud.
        data.SetData("CanIncludeInClipboardHistory", new MemoryStream(new byte[4]));
        data.SetData("CanUploadToCloudClipboard", new MemoryStream(new byte[4]));
        if (clip.Kind == ClipKind.Text)
        {
            data.SetText(Encoding.UTF8.GetString(clip.Contents).Replace("\r\n", "\n").Replace("\n", "\r\n"));
            return data;
        }
        if (!IsReasonablePicture(clip.Contents)) { return null; }
        try
        {
            data.SetData(DataFormats.Bitmap, new Bitmap(new MemoryStream(clip.Contents)));
        }
        catch (ArgumentException) { return null; } // not a picture after all
        data.SetData("PNG", autoConvert: false, new MemoryStream(clip.Contents)); // keeps transparent parts
        return data;
    }

    /// <summary>Every PNG file starts with the same 16 bytes, and then its width and height.</summary>
    internal static bool IsReasonablePicture(byte[] png)
    {
        byte[] start = { 0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0, 0, 0, 0x0D, 0x49, 0x48, 0x44, 0x52 };
        if (png.Length < 24 || !png.Take(16).SequenceEqual(start)) { return false; }
        long Number(int at) => ((long)png[at] << 24) | ((long)png[at + 1] << 16) | ((long)png[at + 2] << 8) | png[at + 3];
        long width = Number(16), height = Number(20);
        return width > 0 && height > 0 && width <= MostPixels / height;
    }

    private void Run()
    {
        using (home = new Control())
        {
            home.CreateControl();
            _ = home.Handle; // so that BeginInvoke works
            isReady.Set();
            Application.Run();
        }
    }

    private void OnThread(Action action) => home!.BeginInvoke(action);

    [DllImport("user32.dll")]
    private static extern uint GetClipboardSequenceNumber();
}
