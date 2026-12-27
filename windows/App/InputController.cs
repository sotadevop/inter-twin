using System;
using System.Collections.Generic;
using System.Drawing;
using System.Linq;
using System.Windows.Forms;
using InterTwin.Core;

namespace InterTwin.App;

/// <summary>Moves the real Windows pointer, and presses buttons and keys.</summary>
internal sealed class InputController
{
    private readonly object gate = new();
    private readonly HashSet<int> buttons = new();
    private readonly RemoteKeys keys = new(NativeInput.Key, NativeInput.Text);
    private IReadOnlyList<ScreenInfo> screens = Displays.List();
    private bool isHere;
    private bool isDragPressed;

    /// <summary>Must be the same list, in the same order, that the Mac received last.</summary>
    public IReadOnlyList<ScreenInfo> RefreshScreens()
    {
        lock (gate) { return screens = Displays.List(); }
    }

    public void Enter()
    {
        lock (gate) { isHere = true; }
    }

    public void Point(int screen, ushort x, ushort y)
    {
        lock (gate)
        {
            // A monitor can disappear while a message is on its way.
            if (!isHere || screen >= screens.Count) { return; }
            (int pixelX, int pixelY) = screens[screen].PixelAt(x, y);
            MoveTo(pixelX, pixelY);
        }
    }

    /// <summary>Presses the left button exactly there, even if the pointer has moved on in the meantime.</summary>
    public void PressForDrag(Point pixel)
    {
        lock (gate)
        {
            Point now = Cursor.Position;
            MoveTo(pixel.X, pixel.Y);
            NativeInput.Mouse(NativeInput.LeftDown);
            isDragPressed = true;
            MoveTo(now.X, now.Y);
        }
    }

    public void ReleaseAfterDrag()
    {
        lock (gate)
        {
            if (!isDragPressed) { return; }
            isDragPressed = false;
            NativeInput.Mouse(NativeInput.LeftUp);
        }
    }

    /// <summary>Puts the pointer there, even though the Mac isn't steering it.</summary>
    public void Place(int screen, ushort x, ushort y)
    {
        lock (gate)
        {
            if (screen >= screens.Count) { return; }
            (int pixelX, int pixelY) = screens[screen].PixelAt(x, y);
            MoveTo(pixelX, pixelY);
        }
    }

    private static void MoveTo(int x, int y)
    {
        // SendInput wants positions as 0 to 65535 across all monitors together.
        Rectangle all = SystemInformation.VirtualScreen;
        NativeInput.Mouse(NativeInput.Move | NativeInput.Absolute | NativeInput.AllScreens,
            (int)Math.Round((x - all.Left) * 65535.0 / (all.Width - 1)),
            (int)Math.Round((y - all.Top) * 65535.0 / (all.Height - 1)));
    }

    public void Button(int button, bool down)
    {
        lock (gate)
        {
            if (down && !isHere) { return; }
            if (down ? !buttons.Add(button) : !buttons.Remove(button)) { return; }
            NativeInput.Mouse(button switch
            {
                0 => down ? NativeInput.LeftDown : NativeInput.LeftUp,
                1 => down ? NativeInput.RightDown : NativeInput.RightUp,
                _ => down ? NativeInput.MiddleDown : NativeInput.MiddleUp,
            });
        }
    }

    public void Scroll(int dx, int dy)
    {
        lock (gate)
        {
            if (!isHere) { return; }
            if (dy != 0) { NativeInput.Mouse(NativeInput.Wheel, data: dy); }
            if (dx != 0) { NativeInput.Mouse(NativeInput.HorizontalWheel, data: dx); }
        }
    }

    /// <param name="code">The position of the key (scan code).</param>
    /// <param name="isExtended">Tells keys with the same code apart, such as left and right Alt.</param>
    /// <param name="down">False when the key is let go.</param>
    /// <param name="plain">What the key types on the Mac without any modifiers, or 0.</param>
    /// <param name="typed">What the person typed with it, or 0.</param>
    public void Key(ushort code, bool isExtended, bool down, char plain, char typed)
    {
        lock (gate)
        {
            if (!down) { keys.Up(code, isExtended); }
            else if (isHere) { keys.Down(code, isExtended, plain, typed, KeyboardLayout.OfWindowInFront()); }
        }
    }

    public void Text(string text)
    {
        lock (gate)
        {
            if (isHere) { NativeInput.Text(text); }
        }
    }

    /// <summary>Lets go of everything, so nothing stays stuck when the pointer leaves or the link ends.</summary>
    public void Release()
    {
        lock (gate)
        {
            foreach (int button in buttons.ToList()) { Button(button, down: false); }
            keys.ReleaseAll();
            isHere = false;
        }
    }
}
