using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Text;
using System.Threading.Tasks;

namespace InterTwin.Core;

/// <summary>The file part of one connection: collects offers, and asks the Mac for contents.</summary>
internal sealed class IncomingFiles(Func<Frame, Task> send) : IRemoteFiles
{
    private const int MaxItems = 10_000;
    private const int ItemHeader = 13;

    private readonly object gate = new();
    private readonly Dictionary<uint, (int Length, TaskCompletionSource<byte[]> Answer)> waiting = new();
    private uint lastRequest;
    private bool isClosed;

    private uint collecting;
    private int received;
    private int skipped;
    private List<OfferedItem> items = new();

    /// <summary>Item: offer (4), flags (1: 1 = folder, 2 = from the internet), size (8), path (UTF-8, "/" between folders).</summary>
    public void AddItem(Frame frame)
    {
        if (frame.Payload.Length <= ItemHeader) { throw new InvalidDataException("An offered file has no name."); }
        uint offer = frame.UInt32At(0);
        if (offer != collecting)
        {
            collecting = offer;
            items = new List<OfferedItem>();
            received = skipped = 0;
        }
        if (received >= MaxItems) { throw new InvalidDataException("Too many files at once."); }

        long size = ((long)frame.UInt32At(5) << 32) | frame.UInt32At(9);
        if (size < 0) { throw new InvalidDataException("An offered file has an impossible size."); }
        string? path = SafePath.FromMac(Encoding.UTF8.GetString(frame.Payload, ItemHeader, frame.Payload.Length - ItemHeader));
        if (path == null) { skipped++; } else { items.Add(new OfferedItem(received, path, (frame.Payload[4] & 1) != 0, size, (frame.Payload[4] & 2) != 0)); }
        received++;
    }

    /// <summary>End of the list: offer (4), number of items (4).</summary>
    public FileOffer Complete(Frame frame)
    {
        frame.Expect(8);
        if (frame.UInt32At(0) != collecting || frame.UInt32At(4) != received)
        {
            throw new InvalidDataException("The list of offered files is incomplete.");
        }
        return new FileOffer(collecting, items, skipped, this);
    }

    public Task<byte[]> ReadAsync(uint offer, int item, long offset, int length)
    {
        TaskCompletionSource<byte[]> answer = new(TaskCreationOptions.RunContinuationsAsynchronously);
        uint request;
        lock (gate)
        {
            if (isClosed) { throw new IOException("The connection to the Mac is gone."); }
            request = ++lastRequest;
            waiting[request] = (length, answer);
        }
        byte[] payload = new[] { request, offer, (uint)item, (uint)(offset >> 32), (uint)offset, (uint)length }
            .SelectMany(Frame.Bytes).ToArray();
        _ = SendAsync(new Frame(FrameType.Read, payload), request);
        return answer.Task;
    }

    public void Finish(uint offer) => _ = SendAsync(new Frame(FrameType.OfferDone, Frame.Bytes(offer)), null);

    /// <summary>Contents: request (4), then the bytes.</summary>
    public void Receive(Frame frame)
    {
        if (frame.Payload.Length < 4) { throw new InvalidDataException("An answer has no number."); }
        if (Take(frame.UInt32At(0)) is not { } expected) { return; }
        if (frame.Payload.Length - 4 == expected.Length)
        {
            byte[] piece = new byte[expected.Length];
            Buffer.BlockCopy(frame.Payload, 4, piece, 0, piece.Length);
            expected.Answer.TrySetResult(piece);
        }
        else
        {
            expected.Answer.TrySetException(new IOException("The file changed on the Mac while it was copied."));
        }
    }

    public void ReceiveFailure(Frame frame) =>
        Take(frame.Expect(4).UInt32At(0))?.Answer.TrySetException(new IOException("The Mac can't read this file."));

    /// <summary>Without this, Explorer would wait forever for a Mac that is gone.</summary>
    public void Close()
    {
        List<TaskCompletionSource<byte[]>> open;
        lock (gate)
        {
            isClosed = true;
            open = waiting.Values.Select(entry => entry.Answer).ToList();
            waiting.Clear();
        }
        foreach (TaskCompletionSource<byte[]> answer in open)
        {
            answer.TrySetException(new IOException("The connection to the Mac is gone."));
        }
    }

    private (int Length, TaskCompletionSource<byte[]> Answer)? Take(uint request)
    {
        lock (gate)
        {
            if (!waiting.TryGetValue(request, out (int, TaskCompletionSource<byte[]>) entry)) { return null; }
            waiting.Remove(request);
            return entry;
        }
    }

    private async Task SendAsync(Frame frame, uint? request)
    {
        try
        {
            await send(frame).ConfigureAwait(false);
        }
        catch (Exception problem) when (problem is IOException or ObjectDisposedException or InvalidOperationException)
        {
            if (request is { } number) { Take(number)?.Answer.TrySetException(new IOException("The connection to the Mac is gone.")); }
        }
    }
}
