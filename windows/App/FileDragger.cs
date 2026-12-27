using System;
using System.Diagnostics;
using System.Drawing;
using System.Linq;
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
    private static readonly TimeSpan PressLimit = TimeSpan.FromMilliseconds(200);
    private static readonly TimeSpan ExitLimit = TimeSpan.FromSeconds(3);
    private static readonly TimeSpan RetryBreak = TimeSpan.FromMilliseconds(15);
    /// <summary>Windows needs a moment after the start before it notices that the button was let go.</summary>
    private static readonly TimeSpan SettleTime = TimeSpan.FromMilliseconds(80);

    private readonly InputController input;
    private readonly Action<string> report;
    private readonly Thread thread;
    private readonly ManualResetEventSlim isReady = new();
    private CarrierWindow? carrier;
    /// <summary>The drag that Windows is performing now.</summary>
    private volatile Drag? current;
    /// <summary>The newest drag. It waits if the one before it is still being cancelled.</summary>
    private volatile Drag? latest;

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
        if (offer.Items.Count == 0)
        {
            offer.Finish();
            return;
        }
        Drag? before = latest;
        Drag drag = new(offer);
        latest = drag;
        if (before != null) { Cancel(before.Offer.Id); }
        _ = StartAsync(drag, before);
    }

    public void Drop(uint offer) => _ = LetGoAsync(offer, cancel: false);
    public void Cancel(uint offer) => _ = LetGoAsync(offer, cancel: true);

    /// <summary>For when the link ends in the middle of a drag.</summary>
    public void CancelAny()
    {
        if (latest is { } drag) { Cancel(drag.Offer.Id); }
    }

    public void Dispose()
    {
        CancelAny();
        isReady.Wait();
        carrier!.BeginInvoke(new Action(Application.ExitThread));
        thread.Join(ExitLimit); // a window that is still open while the program ends can crash it
    }

    private void Run()
    {
        using (carrier = new CarrierWindow())
        {
            carrier.MouseDown += (_, _) => Perform();
            carrier.QueryContinueDrag += (_, e) =>
            {
                carrier.MoveAway(); // the drag runs now, and the window would only be in the way of the drop
                if (current?.IsCancelled == true) { e.Action = DragAction.Cancel; }
            };
            _ = carrier.Handle; // creates the window, so that BeginInvoke works
            isReady.Set();
            Application.Run();
        }
    }

    private async Task StartAsync(Drag drag, Drag? before)
    {
        if (before != null) { await before.Ended.Task.ConfigureAwait(false); }
        isReady.Wait();
        carrier!.BeginInvoke(new Action(() => _ = PressAsync(drag)));
    }

    /// <summary>
    /// Presses the virtual button on the tiny window. Another window can get in between, or the press
    /// can get lost, so it tries again for a while. Runs on the carrier's thread.
    /// </summary>
    private async Task PressAsync(Drag drag)
    {
        current = drag;
        Stopwatch waited = Stopwatch.StartNew();
        while (waited.Elapsed < StartLimit && !drag.IsCancelled)
        {
            Point pointer = Cursor.Position;
            carrier!.ShowAt(pointer);
            // Never press on anything else: that would be a click in whatever program is there.
            if (carrier.IsAt(pointer))
            {
                drag.IsPressed = true;
                input.PressForDrag(pointer);
                await Task.WhenAny(drag.Started.Task, Task.Delay(PressLimit));
                if (drag.Started.Task.IsCompleted) { return; }
                drag.IsPressed = false; // a late press must not start a drag that is over at once
                input.ReleaseAfterDrag();
            }
            await Task.Delay(RetryBreak);
        }
        carrier!.Hide();
        End(drag);
        drag.Offer.Finish();
        if (!drag.IsCancelled) { report("Windows didn't start the drag. Is a program with administrator rights in front?"); }
    }

    /// <summary>Runs when the virtual button arrives at the tiny window. Returns after the drop.</summary>
    private void Perform()
    {
        Drag? drag = current;
        if (drag == null || !drag.IsPressed || drag.Started.Task.IsCompleted) { return; }
        DownloadMarks marks = new(drag.Offer.Items);
        void Finish()
        {
            drag.Offer.Finish();
            _ = marks.FinishAsync();
        }
        VirtualFiles files = new(drag.Offer, Finish);
        try
        {
            drag.Started.TrySetResult(true);
            carrier!.DoDragDrop(files, DragDropEffects.Copy);
        }
        finally
        {
            input.ReleaseAfterDrag(); // safety net: the virtual button can never stay pressed
            carrier!.Hide();
            End(drag);
            // If Explorer copies in the background, the files are finished when that ends.
            if (!files.IsCopying) { Finish(); }
        }
    }

    private async Task LetGoAsync(uint offer, bool cancel)
    {
        Drag? drag = new[] { latest, current }.FirstOrDefault(known => known?.Offer.Id == offer);
        if (drag == null) { return; }
        if (cancel) { drag.IsCancelled = true; }
        await Task.WhenAny(drag.Started.Task, drag.Ended.Task).ConfigureAwait(false);
        await Task.Delay(SettleTime).ConfigureAwait(false);
        if (drag == current) { input.ReleaseAfterDrag(); }
    }

    private void End(Drag drag)
    {
        if (current == drag) { current = null; }
        drag.Ended.TrySetResult(true);
    }

    private sealed class Drag(FileOffer offer)
    {
        public FileOffer Offer { get; } = offer;
        public TaskCompletionSource<bool> Started { get; } = new(TaskCreationOptions.RunContinuationsAsynchronously);
        public TaskCompletionSource<bool> Ended { get; } = new(TaskCreationOptions.RunContinuationsAsynchronously);
        public volatile bool IsCancelled;
        public volatile bool IsPressed;
    }

    private sealed class CarrierWindow : OverlayWindow
    {
        public void MoveAway() => Location = new Point(-32000, -32000);
    }
}
