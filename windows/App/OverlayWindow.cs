using System.Drawing;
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
        BringToFront();
    }
}
