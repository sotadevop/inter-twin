using System;
using System.Collections.Concurrent;
using System.Drawing;
using System.Drawing.Imaging;
using System.IO;
using System.Text;
using System.Threading;
using System.Windows.Forms;
using InterTwin.App;
using InterTwin.Core;
using Xunit;

namespace InterTwin.AppTests;

/// <summary>Uses the real Windows clipboard.</summary>
public sealed class SharedClipboardTests : IDisposable
{
    private readonly BlockingCollection<Clip> offered = new();
    private readonly SharedClipboard shared;

    public SharedClipboardTests()
    {
        shared = new SharedClipboard(offered.Add);
        shared.Turn(true);
        Thread.Sleep(100);
    }

    public void Dispose() => shared.Dispose();

    [Fact]
    public void SendsNewTextOnce()
    {
        OnClipboardThread(() => Clipboard.SetText("two\r\nlines"));
        shared.Share();
        shared.Share();
        Assert.True(offered.TryTake(out Clip? clip, 5000));
        Assert.Equal("two\nlines", Encoding.UTF8.GetString(clip!.Contents));
        Assert.False(offered.TryTake(out _, 500));
    }

    [Fact]
    public void LeavesPasswordsAndOldThingsAlone()
    {
        OnClipboardThread(() =>
        {
            DataObject secret = new();
            secret.SetText("secret");
            secret.SetData("ExcludeClipboardContentFromMonitorProcessing", new MemoryStream(new byte[4]));
            Clipboard.SetDataObject(secret, copy: true);
        });
        shared.Share();
        Assert.False(offered.TryTake(out _, 700));

        shared.Turn(false);
        OnClipboardThread(() => Clipboard.SetText("while it was off"));
        shared.Share();
        shared.Turn(true);
        shared.Share();
        Assert.False(offered.TryTake(out _, 700));
    }

    [Fact]
    public void WhatTheMacSendsCanBePastedAndDoesntGoBack()
    {
        shared.Put(new Clip(ClipKind.Text, Encoding.UTF8.GetBytes("a\nb")));
        shared.Share();
        Assert.False(offered.TryTake(out _, 700));
        string text = "";
        OnClipboardThread(() => text = Clipboard.GetText());
        Assert.Equal("a\r\nb", text);
    }

    [Fact]
    public void PicturesWorkBothWays()
    {
        using MemoryStream png = new();
        using (Bitmap picture = new(3, 2)) { picture.Save(png, ImageFormat.Png); }
        shared.Put(new Clip(ClipKind.Png, png.ToArray()));
        Size size = default;
        Thread.Sleep(300);
        OnClipboardThread(() =>
        {
            using Image pasted = Clipboard.GetImage()!;
            size = pasted.Size;
            Clipboard.SetImage(new Bitmap(4, 5));
        });
        Assert.Equal(new Size(3, 2), size);
        shared.Share();
        Assert.True(offered.TryTake(out Clip? clip, 5000));
        Assert.Equal(ClipKind.Png, clip!.Kind);
        Assert.True(SharedClipboard.IsReasonablePicture(clip.Contents));
    }

    [Fact]
    public void RefusesHugePictures()
    {
        byte[] png = { 0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0, 0, 0, 0x0D, 0x49, 0x48, 0x44, 0x52, 0x7F, 0xFF, 0xFF, 0xFF, 0x7F, 0xFF, 0xFF, 0xFF };
        Assert.False(SharedClipboard.IsReasonablePicture(png));
        Assert.Null(SharedClipboard.Unpack(new Clip(ClipKind.Png, png)));
    }

    private static void OnClipboardThread(Action action)
    {
        Exception? problem = null;
        Thread thread = new(() =>
        {
            try { action(); }
            catch (Exception found) { problem = found; }
        });
        thread.SetApartmentState(ApartmentState.STA);
        thread.Start();
        thread.Join();
        Assert.Null(problem);
    }
}
