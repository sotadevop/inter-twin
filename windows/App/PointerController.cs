using System;
using System.Collections.Generic;
using System.Drawing;
using System.Linq;
using System.Runtime.InteropServices;
using System.Windows.Forms;
using InterTwin.Core;

namespace InterTwin.App;

/// <summary>Moves the real Windows pointer and presses its buttons.</summary>
internal sealed class PointerController
{
    private readonly object gate = new();
    private readonly HashSet<int> pressed = new();
    private PointerMap? map;

    /// <summary>The device name of the monitor that stands above the Mac.</summary>
    public string? EntryScreen { get; set; }

    public void Enter(ushort position)
    {
        lock (gate)
        {
            // Read the monitors on every crossing, because they can be plugged in or out at any time.
            Screen[] screens = Screen.AllScreens;
            Screen entry = screens.FirstOrDefault(screen => screen.DeviceName == EntryScreen) ?? Screen.PrimaryScreen;
            map = new PointerMap(screens.Select(Area).ToList(), Area(entry));
            map.Enter(position);
            MoveTo(map.X, map.Y);
        }
    }

    public ushort? Move(double dx, double dy)
    {
        lock (gate)
        {
            if (map == null) { return null; }
            ushort? leaving = map.Move(dx, dy);
            if (leaving != null && pressed.Count == 0)
            {
                map = null;
                return leaving;
            }
            MoveTo(map.X, map.Y);
            return null; // while a button is held, the pointer stays on Windows
        }
    }

    public void Button(int button, bool down)
    {
        lock (gate)
        {
            if (down && map == null) { return; }
            if (down ? !pressed.Add(button) : !pressed.Remove(button)) { return; }
            uint flag = button switch
            {
                0 => down ? NativeMethods.LeftDown : NativeMethods.LeftUp,
                1 => down ? NativeMethods.RightDown : NativeMethods.RightUp,
                _ => down ? NativeMethods.MiddleDown : NativeMethods.MiddleUp,
            };
            NativeMethods.SendMouse(flag);
        }
    }

    public void Scroll(int dx, int dy)
    {
        lock (gate)
        {
            if (map == null) { return; }
            if (dy != 0) { NativeMethods.SendMouse(NativeMethods.Wheel, data: dy); }
            if (dx != 0) { NativeMethods.SendMouse(NativeMethods.HorizontalWheel, data: dx); }
        }
    }

    /// <summary>Lets go of everything, so no button stays stuck when the link ends.</summary>
    public void Release()
    {
        lock (gate)
        {
            foreach (int button in pressed.ToList()) { Button(button, down: false); }
            map = null;
        }
    }

    private static ScreenArea Area(Screen screen)
    {
        Rectangle bounds = screen.Bounds;
        return new ScreenArea(bounds.Left, bounds.Top, bounds.Right, bounds.Bottom, NativeMethods.ScaleAt(bounds));
    }

    private static void MoveTo(int x, int y)
    {
        // SendInput wants positions as 0 to 65535 across all monitors together.
        Rectangle all = SystemInformation.VirtualScreen;
        int scaledX = (int)Math.Round((x - all.Left) * 65535.0 / (all.Width - 1));
        int scaledY = (int)Math.Round((y - all.Top) * 65535.0 / (all.Height - 1));
        NativeMethods.SendMouse(NativeMethods.MoveFlag | NativeMethods.Absolute | NativeMethods.AllScreens, scaledX, scaledY);
    }

    private static class NativeMethods
    {
        public const uint MoveFlag = 0x0001;
        public const uint LeftDown = 0x0002;
        public const uint LeftUp = 0x0004;
        public const uint RightDown = 0x0008;
        public const uint RightUp = 0x0010;
        public const uint MiddleDown = 0x0020;
        public const uint MiddleUp = 0x0040;
        public const uint Wheel = 0x0800;
        public const uint HorizontalWheel = 0x1000;
        public const uint AllScreens = 0x4000;
        public const uint Absolute = 0x8000;
        private const uint NearestMonitor = 2;

        public static void SendMouse(uint flags, int x = 0, int y = 0, int data = 0)
        {
            Input[] inputs = { new() { Type = 0, Mouse = new MouseInput { X = x, Y = y, Data = data, Flags = flags } } };
            SendInput(1, inputs, Marshal.SizeOf(typeof(Input)));
        }

        public static double ScaleAt(Rectangle bounds)
        {
            PointInput middle = new() { X = bounds.Left + bounds.Width / 2, Y = bounds.Top + bounds.Height / 2 };
            IntPtr monitor = MonitorFromPoint(middle, NearestMonitor);
            return GetDpiForMonitor(monitor, 0, out uint dpi, out _) == 0 ? dpi / 96.0 : 1.0;
        }

        // INPUT also has keyboard and hardware variants, but the mouse one is the largest,
        // so this layout has the size that SendInput expects.
        [StructLayout(LayoutKind.Sequential)]
        private struct Input
        {
            public uint Type;
            public MouseInput Mouse;
        }

        [StructLayout(LayoutKind.Sequential)]
        private struct MouseInput
        {
            public int X;
            public int Y;
            public int Data;
            public uint Flags;
            public uint Time;
            public IntPtr ExtraInfo;
        }

        [StructLayout(LayoutKind.Sequential)]
        private struct PointInput
        {
            public int X;
            public int Y;
        }

        [DllImport("user32.dll", SetLastError = true)]
        private static extern uint SendInput(uint count, Input[] inputs, int size);

        [DllImport("user32.dll")]
        private static extern IntPtr MonitorFromPoint(PointInput point, uint flags);

        [DllImport("shcore.dll")]
        private static extern int GetDpiForMonitor(IntPtr monitor, int type, out uint dpiX, out uint dpiY);
    }
}
