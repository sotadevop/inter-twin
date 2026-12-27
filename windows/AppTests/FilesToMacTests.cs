using System;
using System.Collections.Concurrent;
using System.Drawing;
using System.IO;
using System.Linq;
using System.Runtime.InteropServices;
using System.Threading;
using System.Windows.Forms;
using InterTwin.App;
using InterTwin.Core;
using Xunit;

namespace InterTwin.AppTests;

/// <summary>Drags a real file to the edge of the screen with the real pointer.</summary>
public sealed class FilesToMacTests : IDisposable
{
    private const uint Move = 1, LeftDown = 2, LeftUp = 4;
    private static readonly TimeSpan Limit = TimeSpan.FromSeconds(8);

    private readonly ConcurrentQueue<Frame> sent = new();
    private readonly BlockingCollection<string[]> offered = new();
    private readonly BlockingCollection<DragDropEffects> ended = new();
    private readonly LocalInput local;
    private readonly string file = Path.GetTempFileName();
    private readonly Thread sourceThread;
    private Source? source;
    private int drops;

    public FilesToMacTests()
    {
        local = new LocalInput(sent.Enqueue, offered.Add, () => Interlocked.Increment(ref drops));
        local.Watch(Displays.List());
        using ManualResetEventSlim shown = new();
        sourceThread = new Thread(() =>
        {
            source = new Source { Bounds = new Rectangle(0, 300, 200, 200) };
            source.MouseDown += (_, _) => ended.Add(source.DoDragDrop(new DataObject(DataFormats.FileDrop, new[] { file }), DragDropEffects.Copy));
            source.Shown += (_, _) =>
            {
                OverlayWindow.PutOnTop(source);
                shown.Set();
            };
            Application.Run(source);
        }) { IsBackground = true };
        sourceThread.SetApartmentState(ApartmentState.STA);
        sourceThread.Start();
        Assert.True(shown.Wait(Limit), "The test window didn't open.");
        Thread.Sleep(200);
    }

    public void Dispose()
    {
        mouse_event(LeftUp, 0, 0, 0, IntPtr.Zero);
        local.Dispose();
        source!.BeginInvoke(new Action(source.Close));
        sourceThread.Join(Limit);
        File.Delete(file);
    }

    [Fact]
    public void FilesGoOnToTheMacAndNothingIsDroppedHere()
    {
        PressAndPushTheEdge();
        local.Capture();
        Assert.True(offered.TryTake(out string[]? files, Limit), "The files weren't offered.");
        Assert.Equal(file, Assert.Single(files!));
        Assert.True(ended.TryTake(out DragDropEffects effect, Limit), "Windows still drags the file.");
        Assert.Equal(DragDropEffects.None, effect);
        Assert.Equal(0, drops);

        mouse_event(LeftUp, 0, 0, 0, IntPtr.Zero);
        Assert.True(Arrives(frame => frame.Type == FrameType.Button && frame.Payload[1] == 0), "The Mac didn't hear that the file was let go.");
        Assert.Equal(1, drops);
        Assert.Equal(MouseButtons.None, Control.MouseButtons);
    }

    [Fact]
    public void LettingGoBeforeTheMacAnswersOffersNothing()
    {
        PressAndPushTheEdge();
        mouse_event(LeftUp, 0, 0, 0, IntPtr.Zero);
        Assert.True(ended.TryTake(out _, Limit));
        local.Capture();
        Assert.True(Arrives(frame => frame.Type == FrameType.Button && frame.Payload[1] == 0));
        Assert.Empty(offered);
    }

    private void PressAndPushTheEdge()
    {
        Cursor.Position = new Point(100, 400);
        mouse_event(LeftDown, 0, 0, 0, IntPtr.Zero);
        for (int step = 0; step < 150 && sent.All(frame => frame.Type != FrameType.DragEdge); step++)
        {
            mouse_event(Move, -15, step % 2 == 0 ? 1 : -1, 0, IntPtr.Zero); // keeps pushing, like a real hand
            Thread.Sleep(20);
        }
        Assert.True(sent.Any(frame => frame.Type == FrameType.DragEdge), $"No files were found. The pointer is at {Cursor.Position}.");
    }

    private bool Arrives(Func<Frame, bool> expected) => SpinWait.SpinUntil(() => sent.Any(expected), Limit);

    private sealed class Source : OverlayWindow { }

    // Unlike the app's own events, these don't carry its signature, so they count as the person's.
    [DllImport("user32.dll")]
    private static extern void mouse_event(uint flags, int x, int y, uint data, IntPtr extra);
}
