using System;
using System.IO;
using System.Threading.Tasks;

namespace InterTwin.Core;

public enum FrameType : byte
{
    Hello = 1, Commit = 2, Nonce = 3, Reveal = 4, Confirm = 5, Token = 6, Welcome = 7, Reject = 8, Ping = 9,
    Enter = 20, Move = 21, Button = 22, Scroll = 23, Leave = 24,
}

public enum RejectReason : byte { Version = 1, UnknownMac = 2, PairingClosed = 3, Declined = 4 }

/// <summary>One message of the protocol described in protocol/README.md.</summary>
public sealed class Frame
{
    public const byte ProtocolVersion = 1;
    public const int MaxPayload = 1024;
    private const int HeaderSize = 3;

    public Frame(FrameType type, params byte[] payload)
    {
        if (payload.Length > MaxPayload) { throw new ArgumentException("Payload is too large.", nameof(payload)); }
        Type = type;
        Payload = payload;
    }

    public FrameType Type { get; }
    public byte[] Payload { get; }

    public static Frame Leave(ushort position) => new(FrameType.Leave, (byte)(position >> 8), (byte)position);

    public ushort UInt16At(int offset) => (ushort)((Payload[offset] << 8) | Payload[offset + 1]);
    public short Int16At(int offset) => (short)UInt16At(offset);

    /// <summary>Throws unless the payload has exactly this size, so later reads can't run past the end.</summary>
    public Frame Expect(int size)
    {
        if (Payload.Length != size) { throw new InvalidDataException($"{Type} has {Payload.Length} bytes instead of {size}."); }
        return this;
    }

    public byte[] Encode()
    {
        byte[] bytes = new byte[HeaderSize + Payload.Length];
        bytes[0] = (byte)Type;
        bytes[1] = (byte)(Payload.Length >> 8);
        bytes[2] = (byte)Payload.Length;
        Payload.CopyTo(bytes, HeaderSize);
        return bytes;
    }

    public static async Task<Frame> ReadAsync(Stream stream)
    {
        byte[] header = await ReadExactlyAsync(stream, HeaderSize).ConfigureAwait(false);
        int length = (header[1] << 8) | header[2];
        if (length > MaxPayload) { throw new InvalidDataException($"A frame of {length} bytes is too large."); }
        return new Frame((FrameType)header[0], await ReadExactlyAsync(stream, length).ConfigureAwait(false));
    }

    private static async Task<byte[]> ReadExactlyAsync(Stream stream, int count)
    {
        byte[] buffer = new byte[count];
        int done = 0;
        while (done < count)
        {
            int read = await stream.ReadAsync(buffer, done, count - done).ConfigureAwait(false);
            if (read == 0) { throw new EndOfStreamException(); }
            done += read;
        }
        return buffer;
    }
}
