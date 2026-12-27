using System;
using System.Collections.Generic;
using System.IO;
using System.Threading.Tasks;

namespace InterTwin.Core;

/// <summary>
/// Sends mouse and keyboard input in the right order without making Windows wait for the network.
/// Movements that pile up are merged, so the pointer catches up instead of lagging behind.
/// </summary>
internal sealed class InputQueue(Func<Frame, Task> send)
{
    private readonly object gate = new();
    private readonly LinkedList<Frame> waiting = new();
    private bool isSending;

    public void Add(Frame frame)
    {
        lock (gate)
        {
            if (waiting.Last?.Value is { } last && Merge(last, frame) is { } merged) { waiting.Last.Value = merged; }
            else { waiting.AddLast(frame); }
            if (isSending) { return; }
            isSending = true;
        }
        _ = Task.Run(SendAllAsync); // the caller is a Windows hook, which has to return quickly
    }

    private static Frame? Merge(Frame last, Frame next)
    {
        if (last.Type != next.Type) { return null; }
        if (next.Type == FrameType.Moved) { return next; } // only the newest position matters
        if (next.Type != FrameType.Move) { return null; }
        int x = last.Int16At(0) + next.Int16At(0), y = last.Int16At(2) + next.Int16At(2);
        return Math.Abs(x) > short.MaxValue || Math.Abs(y) > short.MaxValue ? null : LocalPointer.MoveFrame(x, y);
    }

    private async Task SendAllAsync()
    {
        while (true)
        {
            Frame frame;
            lock (gate)
            {
                if (waiting.First == null)
                {
                    isSending = false;
                    return;
                }
                frame = waiting.First.Value;
                waiting.RemoveFirst();
            }
            try
            {
                await send(frame).ConfigureAwait(false);
            }
            catch (Exception problem) when (problem is IOException or ObjectDisposedException or InvalidOperationException)
            {
                return; // the connection ended, and with it this queue
            }
        }
    }
}
