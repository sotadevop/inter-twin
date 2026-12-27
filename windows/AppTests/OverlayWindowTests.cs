using System;
using System.Drawing;
using System.Runtime.InteropServices;
using System.Text;
using System.Threading;
using System.Windows.Forms;
using InterTwin.App;
using Xunit;

namespace InterTwin.AppTests;

/// <summary>InterTwin is almost never the program in front, and Windows then restricts what its windows may do.</summary>
public class OverlayWindowTests
{
    [Fact]
    public void CoversTheProgramInFront()
    {
        string problem = "The window didn't open.";
        Thread thread = new(() =>
        {
            using Overlay window = new();
            IntPtr front = GetForegroundWindow();
            GetWindowRect(front, out Edges edges);
            Point center = new((edges.Left + edges.Right) / 2, (edges.Top + edges.Bottom) / 2);
            window.ShowAt(center);
            Application.DoEvents();
            IntPtr found = WindowFromPoint(center);
            StringBuilder name = new(100);
            GetClassName(found, name, 100);
            problem = found == window.Handle ? ""
                : $"{name} is at {center} instead, and ours has style {GetWindowLong(window.Handle, -20):x}, front is ours: {front == window.Handle}";
        });
        thread.SetApartmentState(ApartmentState.STA);
        thread.Start();
        thread.Join(TimeSpan.FromSeconds(10));
        Assert.Equal("", problem);
    }

    private sealed class Overlay : OverlayWindow { }

    [StructLayout(LayoutKind.Sequential)]
    private struct Edges
    {
        public int Left, Top, Right, Bottom;
    }

    [DllImport("user32.dll")]
    private static extern IntPtr GetForegroundWindow();

    [DllImport("user32.dll")]
    private static extern IntPtr WindowFromPoint(Point point);

    [DllImport("user32.dll")]
    private static extern bool GetWindowRect(IntPtr window, out Edges edges);

    [DllImport("user32.dll", CharSet = CharSet.Unicode)]
    private static extern int GetClassName(IntPtr window, StringBuilder text, int size);

    [DllImport("user32.dll")]
    private static extern int GetWindowLong(IntPtr window, int index);
}
