using System;
using System.Drawing;
using System.Threading;
using System.Threading.Tasks;
using System.Windows.Forms;
using InterTwin.Core;

namespace InterTwin.App;

/// <summary>
/// Continues a drag from the Mac as a real Windows drag, so that Explorer highlights folders and
/// accepts the drop as usual.
///
/// Windows only starts a drag from a pressed mouse button. So a tiny, nearly invisible window
/// appears under the pointer, and InterTwin presses its virtual button on it.
/// </summary>
internal sealed class FileDragger : IDisposable
{
    private static readonly TimeSpan StartLimit = TimeSpan.FromSeconds(2);
    /// <summary>Windows needs a moment after the start before it notices that the button was let go.</summary>
    private static readonly TimeSpan SettleTime = TimeSpan.FromMilliseconds(80);

    private readonly InputController input;
    private readonly Action<string> report;
    private readonly Thread thread;
    private readonly ManualResetEventSlim isReady = new();
    private CarrierWindow? carrier;
    private volatile Drag? current;

    public FileDragger(InputController input, Action<string> report)
    {
        this.input = input;
        this.report = report;
        // A drag blocks its thread until the drop, so it doesn't share one with the main window.
        thread = new Thread(Run) { IsBackground = true, Name = "File drag" };
        thread.SetApartmentState(ApartmentState.STA);
        thread.Start();
    }

    public void Begin(FileOffer offer)
    {
        if (offer.Skipped > 0) { report($"{offer.Skipped} file(s) skipped: Windows can't store their names."); }
        if (offer.Items.Count == 0 || current != null)
        {
            offer.Finish();
            return;
        }
        Drag drag = new(offer);
        current = drag;
        isReady.Wait();
        carrier!.BeginInvoke(new Action(() => Start(drag)));
        _ = GiveUpIfNotStartedAsync(drag);
    }

    public void Drop(uint offer) => _ = LetGoAsync(offer, cancel: false);
    public void Cancel(uint offer) => _ = LetGoAsync(offer, cancel: true);

    /// <summary>For when the link ends in the middle of a drag.</summary>
    public void CancelAny()
    {
        if (current is { } drag) { Cancel(drag.Offer.Id); }
    }

    public void Dispose()
    {
        CancelAny();
        isReady.Wait();
        carrier!.BeginInvoke(new Action(Application.ExitThread));
    }

    private void Run()
    {
        using (carrier = new CarrierWindow())
        {
            carrier.MouseDown += (_, _) => Perform();
            carrier.QueryContinueDrag += (_, e) =>
            {
                if (current?.IsCancelled == true) { e.Action = DragAction.Cancel; }
            };
            _ = carrier.Handle; // creates the window, so that BeginInvoke works
            isReady.Set();
            Application.Run();
        }
    }

    private void Start(Drag drag)
    {
        if (drag != current) { return; }
        Point pointer = Cursor.Position;
        carrier!.ShowAt(pointer);
        input.PressForDrag(pointer);
    }

    /// <summary>Runs when the virtual button arrives at the tiny window. Returns after the drop.</summary>
    private void Perform()
    {
        Drag? drag = current;
        if (drag == null || drag.Started.Task.IsCompleted) { return; }
        VirtualFiles files = new(drag.Offer, drag.Offer.Finish);
        try
        {
            drag.Started.TrySetResult(true);
            carrier!.DoDragDrop(files, DragDropEffects.Copy);
        }
        finally
        {
            current = null;
            input.ReleaseAfterDrag(); // safety net: the virtual button can never stay pressed
            carrier!.Hide();
            // If Explorer copies in the background, the files are finished when that ends.
            if (!files.IsCopying) { drag.Offer.Finish(); }
        }
    }

    private async Task LetGoAsync(uint offer, bool cancel)
    {
        Drag? drag = current;
        if (drag == null || drag.Offer.Id != offer) { return; }
        if (cancel) { drag.IsCancelled = true; }
        await drag.Started.Task.ConfigureAwait(false);
        await Task.Delay(SettleTime).ConfigureAwait(false);
        if (drag == current) { input.ReleaseAfterDrag(); }
    }

    private async Task GiveUpIfNotStartedAsync(Drag drag)
    {
        await Task.Delay(StartLimit).ConfigureAwait(false);
        if (drag.Started.Task.IsCompleted || drag != current) { return; }
        current = null;
        input.ReleaseAfterDrag();
        carrier!.BeginInvoke(new Action(carrier.Hide));
        drag.Offer.Finish();
        report("Windows didn't start the drag. Is a program with administrator rights in front?");
    }

    private sealed class Drag(FileOffer offer)
    {
        public FileOffer Offer { get; } = offer;
        public TaskCompletionSource<bool> Started { get; } = new(TaskCreationOptions.RunContinuationsAsynchronously);
        public volatile bool IsCancelled;
    }

    private sealed class CarrierWindow : Form
    {
        private const int Side = 24;
        private const int NoActivate = 0x08000000; // WS_EX_NOACTIVATE
        private const int ToolWindow = 0x00000080; // WS_EX_TOOLWINDOW: not in the task switcher

        public CarrierWindow()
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

        public void ShowAt(Point center)
        {
            Bounds = new Rectangle(center.X - Side / 2, center.Y - Side / 2, Side, Side);
            Show();
            BringToFront();
        }
    }
}
