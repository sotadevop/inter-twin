using System;
using System.Drawing;
using System.Threading;
using System.Windows.Forms;

namespace InterTwin.App;

/// <summary>
/// Finds out which files the person is dragging. Windows only tells the window under the pointer, so
/// a tiny, nearly invisible one appears there for a moment. It never accepts the files itself.
/// </summary>
internal sealed class FileCatcher : IDisposable
{
    private const int ShownFor = 300; // milliseconds
    private static readonly TimeSpan AskAgainAfter = TimeSpan.FromMilliseconds(600);
    private static readonly TimeSpan ExitLimit = TimeSpan.FromSeconds(3);

    private readonly Thread thread;
    private readonly ManualResetEventSlim isReady = new();
    private readonly object gate = new();
    private Catcher? window;
    private System.Windows.Forms.Timer? patience;
    private string[]? files;
    /// <summary>Counts how often the button was let go, so a late answer can't be taken for the next drag.</summary>
    private int drag;
    private DateTime askedAt;

    public FileCatcher()
    {
        // The program that the files come from may answer slowly, so this can't share the thread that watches the mouse.
        thread = new Thread(Run) { IsBackground = true, Name = "File catcher" };
        thread.SetApartmentState(ApartmentState.STA);
        thread.Start();
        isReady.Wait();
    }

    /// <summary>What is being dragged now, as far as it's known.</summary>
    public string[]? Files
    {
        get { lock (gate) { return files; } }
    }

    /// <summary>Returns at once. The answer appears in Files shortly after, if there are any.</summary>
    public void AskAt(Point pointer)
    {
        int asked;
        lock (gate)
        {
            if (files != null || DateTime.UtcNow - askedAt < AskAgainAfter) { return; }
            askedAt = DateTime.UtcNow;
            asked = drag;
        }
        window!.BeginInvoke(new Action(() =>
        {
            window.Drag = asked;
            window.ShowAt(pointer);
            // Windows looks for the window under the pointer when it moves.
            NativeInput.Mouse(NativeInput.Move, 1);
            NativeInput.Mouse(NativeInput.Move, -1);
            patience!.Stop();
            patience.Start();
        }));
    }

    /// <summary>For when the button was let go.</summary>
    public void Forget()
    {
        lock (gate)
        {
            files = null;
            askedAt = default;
            drag++;
        }
    }

    public void Dispose()
    {
        window!.BeginInvoke(new Action(Application.ExitThread));
        thread.Join(ExitLimit); // a window that is still open while the program ends can crash it
    }

    private void Run()
    {
        using (window = new Catcher())
        using (patience = new System.Windows.Forms.Timer { Interval = ShownFor })
        {
            patience.Tick += (_, _) => Hide();
            window.DragEnter += (_, e) =>
            {
                e.Effect = DragDropEffects.None;
                string[]? found = e.Data.GetData(DataFormats.FileDrop) as string[];
                lock (gate)
                {
                    if (window.Drag == drag && found is { Length: > 0 }) { files = found; }
                }
                // Out of the way at once, because there may be a folder or the taskbar underneath.
                window.BeginInvoke(new Action(Hide));
            };
            _ = window.Handle; // creates the window, so that BeginInvoke works
            isReady.Set();
            Application.Run();
        }
    }

    private void Hide()
    {
        patience!.Stop();
        window!.Hide();
    }

    private sealed class Catcher : OverlayWindow
    {
        public Catcher() => AllowDrop = true;
        public int Drag { get; set; }
    }
}
