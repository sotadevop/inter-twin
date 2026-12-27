using System;
using System.Drawing;
using System.Runtime.InteropServices;
using System.Windows.Forms;

namespace InterTwin.App;

/// <summary>A tiny, nearly invisible window that sits under the pointer without taking the focus.</summary>
internal abstract class OverlayWindow : Form
{
    private const int Side = 24;
    private const int NoActivate = 0x08000000; // WS_EX_NOACTIVATE
    private const int ToolWindow = 0x00000080; // WS_EX_TOOLWINDOW: not in the task switcher

    protected OverlayWindow()
    {
        FormBorderStyle = FormBorderStyle.None;
        StartPosition = FormStartPosition.Manual;
        ShowInTaskbar = false;
        TopMost = true;
        Opacity = 0.01;
    }

    protected override bool ShowWithoutActivation => true;

    protected override CreateParams CreateParams
    {
        get
        {
            CreateParams parameters = base.CreateParams;
            parameters.ExStyle |= NoActivate | ToolWindow;
            return parameters;
        }
    }

    public virtual void ShowAt(Point center)
    {
        Bounds = new Rectangle(center.X - Side / 2, center.Y - Side / 2, Side, Side);
        Show();
        PutOnTop(this);
    }

    /// <summary>Whether a click at this point would really arrive here.</summary>
    public bool IsAt(Point point) => WindowFromPoint(point) == Handle;

    /// <summary>
    /// Also puts it above other windows that want to be on top, such as Task Manager. BringToFront
    /// isn't reliable here, because Windows restricts it to the program in front.
    /// </summary>
    internal static void PutOnTop(Form window)
    {
        IntPtr topmost = new(-1), notTopmost = new(-2);
        PlaceBehind(window, topmost);
        if (IsTopmost(window)) { return; }
        // Now and then Windows reports success but leaves the window among the ordinary ones. Asking
        // again changes nothing. Taking it off the top first does.
        PlaceBehind(window, notTopmost);
        PlaceBehind(window, topmost);
    }

    private static bool IsTopmost(Form window)
    {
        const int extendedStyle = -20, topmost = 0x8; // GWL_EXSTYLE, WS_EX_TOPMOST
        return (GetWindowLong(window.Handle, extendedStyle) & topmost) != 0;
    }

    private static void PlaceBehind(Form window, IntPtr other)
    {
        const uint keepSize = 0x1, keepPlace = 0x2, dontActivate = 0x10;
        SetWindowPos(window.Handle, other, 0, 0, 0, 0, keepSize | keepPlace | dontActivate);
    }

    [DllImport("user32.dll")]
    private static extern int GetWindowLong(IntPtr window, int index);

    [DllImport("user32.dll")]
    private static extern IntPtr WindowFromPoint(Point point);

    [DllImport("user32.dll", SetLastError = true)]
    private static extern bool SetWindowPos(IntPtr window, IntPtr after, int x, int y, int width, int height, uint flags);
}
