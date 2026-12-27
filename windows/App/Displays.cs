using System;
using System.Collections.Generic;
using System.Drawing;
using System.Linq;
using System.Runtime.InteropServices;
using System.Text;
using System.Windows.Forms;
using InterTwin.Core;

namespace InterTwin.App;

/// <summary>Describes the monitors of this PC.</summary>
internal static class Displays
{
    private const uint NearestMonitor = 2;
    private const uint GetInterfaceName = 1;

    public static IReadOnlyList<ScreenInfo> List()
    {
        List<ScreenInfo> screens = new();
        foreach (Screen screen in Screen.AllScreens)
        {
            Rectangle area = screen.Bounds;
            string label = $"Windows {screens.Count + 1}{(screen.Primary ? " (main)" : "")}\n{area.Width} x {area.Height}";
            string id = Id(screen.DeviceName);
            if (screens.Any(other => other.Id == id)) { id += "-" + screens.Count; }
            screens.Add(new ScreenInfo(id, label, area.X, area.Y, area.Width, area.Height, ScaleAt(area)));
        }
        return screens;
    }

    /// <summary>Names like \\.\DISPLAY1 can move to another monitor, so this uses the monitor's own name, shortened.</summary>
    private static string Id(string deviceName)
    {
        DisplayDevice device = new() { Size = Marshal.SizeOf(typeof(DisplayDevice)) };
        string name = EnumDisplayDevices(deviceName, 0, ref device, GetInterfaceName) && device.Id.Length > 0 ? device.Id : deviceName;
        byte[] hash = Pairing.Hash(Encoding.UTF8.GetBytes(name));
        return string.Concat(hash.Take(8).Select(part => part.ToString("x2")));
    }

    private static double ScaleAt(Rectangle area)
    {
        NativePoint middle = new() { X = area.Left + area.Width / 2, Y = area.Top + area.Height / 2 };
        return GetDpiForMonitor(MonitorFromPoint(middle, NearestMonitor), 0, out uint dpi, out _) == 0 ? dpi / 96.0 : 1.0;
    }

    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
    private struct DisplayDevice
    {
        public int Size;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 32)] public string Name;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 128)] public string Description;
        public uint State;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 128)] public string Id;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 128)] public string Key;
    }

    [StructLayout(LayoutKind.Sequential)]
    private struct NativePoint
    {
        public int X;
        public int Y;
    }

    [DllImport("user32.dll", CharSet = CharSet.Unicode)]
    [return: MarshalAs(UnmanagedType.Bool)]
    private static extern bool EnumDisplayDevices(string device, uint index, ref DisplayDevice result, uint flags);

    [DllImport("user32.dll")]
    private static extern IntPtr MonitorFromPoint(NativePoint point, uint flags);

    [DllImport("shcore.dll")]
    private static extern int GetDpiForMonitor(IntPtr monitor, int type, out uint dpiX, out uint dpiY);
}
