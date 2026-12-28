using System;
using System.Collections.Concurrent;
using System.Drawing;
using System.Linq;
using System.Runtime.InteropServices;
using System.Threading;
using System.Windows.Forms;
using InterTwin.App;
using InterTwin.Core;
using Xunit;

namespace InterTwin.AppTests;

/// <summary>Moves the real pointer and presses real keys, and checks what Windows still sees of them.</summary>
public sealed class LocalInputTests : IDisposable
{
    private const uint Move = 1, LeftDown = 2, LeftUp = 4, KeyUp = 2;
    private const byte F13 = 0x7C, F13Code = 0x64; // a key that nothing on the test machine reacts to

    private readonly ConcurrentQueue<Frame> sent = new();
    private readonly LocalInput local;

    public LocalInputTests()
    {
        local = new LocalInput(sent.Enqueue, _ => { }, () => { });
        local.Watch(Displays.List());
        Thread.Sleep(200);
    }

    public void Dispose() => local.Dispose();

    [Fact]
    public void PushingAgainstTheEdgeAsksTheMac()
    {
        Cursor.Position = new Point(0, 100);
        mouse_event(Move, -20, 0, 0, IntPtr.Zero);
        Assert.True(Arrives(frame => frame.Type == FrameType.Edge && frame.Int16At(5) < 0));
    }

    [Fact]
    public void CapturedInputNeverReachesWindows()
    {
        Cursor.Position = new Point(200, 200);
        local.Capture();
        Thread.Sleep(300);
        Point rest = Cursor.Position;

        mouse_event(Move, 40, 0, 0, IntPtr.Zero);
        Assert.True(Arrives(frame => frame.Type == FrameType.Move && frame.Int16At(0) > 0));
        Assert.Equal(rest, Cursor.Position);

        mouse_event(LeftDown, 0, 0, 0, IntPtr.Zero);
        Assert.True(Arrives(frame => frame.Type == FrameType.Button && frame.Payload[1] == 1));
        Assert.Equal(MouseButtons.None, Control.MouseButtons);
        mouse_event(LeftUp, 0, 0, 0, IntPtr.Zero);

        keybd_event(F13, F13Code, 0, IntPtr.Zero);
        Assert.True(Arrives(frame => frame.Type == FrameType.Key && frame.UInt16At(1) == F13Code));
        Assert.True(GetAsyncKeyState(F13) >= 0);
        keybd_event(F13, F13Code, KeyUp, IntPtr.Zero);

        local.EndCapture(() => Cursor.Position = new Point(300, 300));
        Assert.True(MovesPast(300), "The mouse didn't come back to Windows.");
    }

    [Fact]
    public void StoppingFreesTheMouse()
    {
        Cursor.Position = new Point(200, 200);
        local.Capture();
        local.Stop();
        Assert.True(MovesPast(200), "The mouse stayed captured.");
    }

    private bool Arrives(Func<Frame, bool> expected) => SpinWait.SpinUntil(() => sent.Any(expected), TimeSpan.FromSeconds(5));

    /// <summary>Keeps moving the mouse to the right, because a computer that just started can take a moment to let go of it.</summary>
    private static bool MovesPast(int x) => SpinWait.SpinUntil(() =>
    {
        mouse_event(Move, 40, 0, 0, IntPtr.Zero);
        Thread.Sleep(100);
        return Cursor.Position.X > x;
    }, TimeSpan.FromSeconds(5));

    // Unlike the app's own events, these don't carry its signature, so they count as the person's.
    [DllImport("user32.dll")]
    private static extern void mouse_event(uint flags, int x, int y, uint data, IntPtr extra);

    [DllImport("user32.dll")]
    private static extern void keybd_event(byte key, byte code, uint flags, IntPtr extra);

    [DllImport("user32.dll")]
    private static extern short GetAsyncKeyState(int key);
}
