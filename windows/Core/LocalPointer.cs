using System;
using System.Collections.Generic;
using System.Linq;

namespace InterTwin.Core;

/// <summary>
/// Decides what the mouse of this PC does: move the Windows pointer as usual, ask the Mac to take
/// over at an edge, or steer the Mac. The Mac knows how the screens stand, so it has the last word.
/// </summary>
public sealed class LocalPointer(Action<Frame> send)
{
    /// <summary>Movements travel in sixteenths, so slow ones don't get lost at 150% display scaling.</summary>
    private const double Steps = 16;

    private readonly HashSet<int> held = new();
    private double restX, restY;

    /// <summary>In the same order as in the list that the Mac has.</summary>
    public IReadOnlyList<ScreenInfo> Screens { get; set; } = Array.Empty<ScreenInfo>();
    /// <summary>True while the Mac steers the Windows pointer.</summary>
    public bool IsMacHere { get; set; }
    public bool IsCaptured { get; private set; }
    /// <summary>Called when something is dragged against the edge, with the place and the push as in "edge".</summary>
    public Action<byte[]>? DraggedToEdge { get; set; }
    /// <summary>Called before the Mac hears of it.</summary>
    public Action? LeftReleased { get; set; }

    /// <param name="withFiles">The person is dragging files, as far as we know.</param>
    /// <returns>True if the button is still held, so the files come along.</returns>
    public bool Capture(bool withFiles = false)
    {
        bool carries = withFiles && IsDragging;
        IsCaptured = true;
        restX = restY = 0;
        held.Clear();
        if (carries) { held.Add(0); } // so the Mac hears when it's let go
        return carries;
    }

    private bool IsDragging => held.Count == 1 && held.Contains(0);

    public void EndCapture() => IsCaptured = false;

    /// <param name="x">Where Windows is about to put the pointer. At an edge, that's outside of all screens.</param>
    /// <param name="y">See x.</param>
    /// <param name="fromX">Where the pointer is now.</param>
    /// <param name="fromY">See fromX.</param>
    /// <returns>True if Windows must ignore the movement.</returns>
    public bool Moved(int x, int y, int fromX, int fromY)
    {
        int index = Screens.ToList().FindIndex(screen => screen.Contains(fromX, fromY));
        double scale = index < 0 ? 1 : Screens[index].Scale;
        if (IsCaptured)
        {
            restX += (x - fromX) / scale * Steps;
            restY += (y - fromY) / scale * Steps;
            int wholeX = Whole(restX), wholeY = Whole(restY);
            restX -= wholeX;
            restY -= wholeY;
            if (wholeX != 0 || wholeY != 0) { send(MoveFrame(wholeX, wholeY)); }
            return true;
        }
        if (index < 0) { return false; }
        if (Screens.Any(screen => screen.Contains(x, y)))
        {
            if (IsMacHere) { send(PositionFrame(FrameType.Moved, x, y)); }
        }
        else if (held.Count == 0 || IsDragging)
        {
            byte[] payload = PositionFrame(FrameType.Edge, fromX, fromY).Payload
                .Concat(MoveFrame(Whole((x - fromX) / scale * Steps), Whole((y - fromY) / scale * Steps)).Payload).ToArray();
            // Dragging a window or a selection against the edge stays on Windows. Files can go on.
            if (IsDragging) { DraggedToEdge?.Invoke(payload); } else { send(new Frame(FrameType.Edge, payload)); }
        }
        return false;
    }

    /// <returns>True if Windows must ignore the button.</returns>
    public bool Button(int button, bool down)
    {
        if (button == 0 && !down) { LeftReleased?.Invoke(); }
        if (!IsCaptured)
        {
            if (down) { held.Add(button); } else { held.Remove(button); }
            return false;
        }
        // A button that went down before the Mac took over still belongs to Windows.
        if (down ? !held.Add(button) : !held.Remove(button)) { return false; }
        send(new Frame(FrameType.Button, (byte)button, (byte)(down ? 1 : 0)));
        return true;
    }

    /// <returns>True if Windows must ignore the wheel.</returns>
    public bool Wheel(short dx, short dy)
    {
        if (!IsCaptured) { return false; }
        send(new Frame(FrameType.Scroll, Frame.Bytes((ushort)dx).Concat(Frame.Bytes((ushort)dy)).ToArray()));
        return true;
    }

    internal static Frame MoveFrame(int x, int y) =>
        new(FrameType.Move, Frame.Bytes((ushort)(short)x).Concat(Frame.Bytes((ushort)(short)y)).ToArray());

    private Frame PositionFrame(FrameType type, int x, int y)
    {
        int index = Screens.ToList().FindIndex(screen => screen.Contains(x, y));
        (ushort shareX, ushort shareY) = Screens[index].PositionOf(x, y);
        return new Frame(type, new[] { (byte)index }.Concat(Frame.Bytes(shareX)).Concat(Frame.Bytes(shareY)).ToArray());
    }

    private static int Whole(double value) => (int)Math.Truncate(Math.Min(Math.Max(value, -short.MaxValue), short.MaxValue));
}
