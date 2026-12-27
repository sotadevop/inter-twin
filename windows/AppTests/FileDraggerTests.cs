using System;
using System.Drawing;
using System.Threading;
using System.Threading.Tasks;
using System.Windows.Forms;
using InterTwin.App;
using InterTwin.Core;
using Xunit;

namespace InterTwin.AppTests;

/// <summary>Starts real drags with the virtual mouse button and drops them onto a window. Moves the real pointer.</summary>
public sealed class FileDraggerTests : IDisposable
{
    private static readonly TimeSpan Limit = TimeSpan.FromSeconds(10);

    private readonly InputController input = new();
    private readonly FileDragger dragger;
    private readonly NoFiles files = new();
    private readonly TaskCompletionSource<bool> hovered = new(TaskCreationOptions.RunContinuationsAsynchronously);
    private readonly TaskCompletionSource<bool> dropped = new(TaskCreationOptions.RunContinuationsAsynchronously);
    private Form? target;

    public FileDraggerTests()
    {
        dragger = new FileDragger(input, _ => { });
        TaskCompletionSource<bool> shown = new();
        Thread thread = new(() =>
        {
            // Must be created here: a window made on the test's own thread would make "await" wait forever.
            target = new Form
            {
                AllowDrop = true, TopMost = true, FormBorderStyle = FormBorderStyle.None,
                StartPosition = FormStartPosition.Manual, Bounds = new Rectangle(300, 300, 300, 300),
            };
            target.DragEnter += (_, e) =>
            {
                e.Effect = DragDropEffects.Copy;
                hovered.TrySetResult(true);
            };
            target.DragDrop += (_, e) => dropped.TrySetResult(e.Data.GetDataPresent("FileGroupDescriptorW"));
            target.Shown += (_, _) => shown.TrySetResult(true);
            Application.Run(target);
        }) { IsBackground = true };
        thread.SetApartmentState(ApartmentState.STA);
        thread.Start();
        Assert.True(shown.Task.Wait(Limit), "The test window didn't open.");
        input.Enter();
    }

    public void Dispose()
    {
        dragger.Dispose();
        target!.BeginInvoke(new Action(target.Close));
    }

    [Fact]
    public async Task DropsWhereThePointerIs()
    {
        PointAt(50, 50);
        dragger.Begin(Offer(1));
        await MoveToTargetAsync();
        dragger.Drop(1);
        Assert.True(await WithinLimit(dropped.Task));
        Assert.Equal(1u, await WithinLimit(files.Finished.Task));
        Assert.Equal(MouseButtons.None, Control.MouseButtons);
    }

    [Fact]
    public async Task ACancelledDragDropsNothingAndTheNextOneWorks()
    {
        PointAt(50, 50);
        dragger.Begin(Offer(1));
        await MoveToTargetAsync();
        dragger.Cancel(1);
        Assert.Equal(1u, await WithinLimit(files.Finished.Task));
        Assert.False(dropped.Task.IsCompleted);
        Assert.Equal(MouseButtons.None, Control.MouseButtons);

        PointAt(50, 50);
        dragger.Begin(Offer(2));
        await Task.Delay(300);
        PointAt(450, 450);
        await Task.Delay(300);
        dragger.Drop(2);
        Assert.True(await WithinLimit(dropped.Task));
    }

    private async Task MoveToTargetAsync()
    {
        await Task.Delay(300);
        for (int step = 0; step < 100 && !hovered.Task.IsCompleted; step++)
        {
            PointAt(440 + step % 10, 450); // keeps moving, like a real hand
            await Task.Delay(30);
        }
        Assert.True(hovered.Task.IsCompleted, "The drag never arrived at the window.");
    }

    private void PointAt(int x, int y)
    {
        Rectangle screen = Screen.PrimaryScreen.Bounds;
        input.Point(0, (ushort)(x * 65535 / (screen.Width - 1)), (ushort)(y * 65535 / (screen.Height - 1)));
    }

    private FileOffer Offer(uint id) => new(id, new[] { new OfferedItem(0, "a.txt", false, 0) }, 0, files);

    private static async Task<T> WithinLimit<T>(Task<T> task)
    {
        Assert.Same(task, await Task.WhenAny(task, Task.Delay(Limit)));
        return await task;
    }

    private sealed class NoFiles : IRemoteFiles
    {
        public TaskCompletionSource<uint> Finished { get; } = new(TaskCreationOptions.RunContinuationsAsynchronously);
        public Task<byte[]> ReadAsync(uint offer, int item, long offset, int length) => Task.FromResult(new byte[length]);
        public void Finish(uint offer) => Finished.TrySetResult(offer);
    }
}
