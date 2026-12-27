using System;
using System.Collections.Generic;
using System.IO;
using System.Threading.Tasks;

namespace InterTwin.Core;

/// <summary>
/// Reads one file from the Mac. It always asks for a few pieces in advance, because waiting for
/// every single answer would make large files slow.
/// </summary>
public sealed class RemoteFileReader(IRemoteFiles files, uint offer, OfferedItem item)
{
    public const int PieceSize = 60_000;
    /// <summary>Enough for a fast network, but little enough that the pointer doesn't lag behind the data.</summary>
    private const int PiecesInAdvance = 8;

    private readonly Queue<Task<byte[]>> asked = new();
    private long nextToAsk;
    private byte[] piece = Array.Empty<byte>();
    private int used;

    public long Position { get; private set; }
    public long Length => item.Size;

    public void Seek(long position)
    {
        if (position == Position) { return; }
        if (position < 0) { throw new IOException("Can't read before the start of a file."); }
        asked.Clear(); // answers that are still coming are ignored
        piece = Array.Empty<byte>();
        used = 0;
        Position = nextToAsk = position;
    }

    /// <summary>Fills as much of the buffer as the file allows. Returns less only at the end of the file.</summary>
    public int Read(byte[] buffer, int count)
    {
        int done = 0;
        while (done < count && Position < Length)
        {
            if (used == piece.Length) { NextPiece(); }
            int take = Math.Min(count - done, piece.Length - used);
            Buffer.BlockCopy(piece, used, buffer, done, take);
            used += take;
            done += take;
            Position += take;
        }
        return done;
    }

    private void NextPiece()
    {
        while (asked.Count < PiecesInAdvance && nextToAsk < Length)
        {
            int length = (int)Math.Min(PieceSize, Length - nextToAsk);
            asked.Enqueue(files.ReadAsync(offer, item.Number, nextToAsk, length));
            nextToAsk += length;
        }
        piece = asked.Dequeue().GetAwaiter().GetResult();
        used = 0;
    }
}
