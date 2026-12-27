using System;
using System.IO;
using System.Linq;

namespace InterTwin.Core;

public enum ClipKind : byte { Text = 0, Png = 1 }

/// <summary>Something that was copied. Text is UTF-8 with \n as the line break.</summary>
public sealed class Clip(ClipKind kind, byte[] contents)
{
    public ClipKind Kind { get; } = kind;
    public byte[] Contents { get; } = contents;

    public static int Limit(ClipKind kind) => kind == ClipKind.Text ? 4 << 20 : 32 << 20;
}

/// <summary>
/// Moves copied things between the computers. The receiving side asks for one piece at a time, so a
/// large picture never holds up the pointer.
/// </summary>
public sealed class ClipExchange(Action<Frame> send, Action<Clip> received)
{
    private const int PieceSize = 60000;

    private readonly object gate = new();
    private uint lastId;
    private Clip? offered;
    private (uint Id, ClipKind Kind, int Size)? expected;
    private MemoryStream arrived = new();

    /// <summary>Replaces what was offered before. Too large things stay here.</summary>
    public void Offer(Clip clip)
    {
        if (clip.Contents.Length == 0 || clip.Contents.Length > Clip.Limit(clip.Kind)) { return; }
        lock (gate)
        {
            offered = clip;
            lastId++;
            send(new Frame(FrameType.ClipOffer,
                Frame.Bytes(lastId).Concat(new[] { (byte)clip.Kind }).Concat(Frame.Bytes((uint)clip.Contents.Length)).ToArray()));
        }
    }

    /// <summary>For when sharing is turned off: nothing more is given out or accepted.</summary>
    public void Stop()
    {
        lock (gate)
        {
            offered = null;
            expected = null;
        }
    }

    /// <param name="frame">An offer, read or data frame.</param>
    /// <param name="isSharing">Offers are ignored while sharing is off.</param>
    public void Handle(Frame frame, bool isSharing)
    {
        Clip? complete = null;
        lock (gate)
        {
            switch (frame.Type)
            {
                case FrameType.ClipOffer:
                    frame.Expect(9);
                    ClipKind kind = (ClipKind)frame.Payload[4];
                    uint size = frame.UInt32At(5);
                    if (kind > ClipKind.Png || size == 0 || size > Clip.Limit(kind)) { throw new InvalidDataException("Broken clipboard offer."); }
                    if (!isSharing) { return; }
                    expected = (frame.UInt32At(0), kind, (int)size);
                    arrived = new MemoryStream();
                    Ask();
                    break;
                case FrameType.ClipRead:
                    frame.Expect(8);
                    uint offset = frame.UInt32At(4);
                    // An older offer may still be asked for. Its answer isn't needed any more.
                    if (offered == null || frame.UInt32At(0) != lastId || offset >= offered.Contents.Length) { return; }
                    byte[] piece = new byte[Math.Min(PieceSize, offered.Contents.Length - (int)offset)];
                    Array.Copy(offered.Contents, (int)offset, piece, 0, piece.Length);
                    send(new Frame(FrameType.ClipData, Frame.Bytes(lastId).Concat(piece).ToArray()));
                    break;
                case FrameType.ClipData:
                    if (frame.Payload.Length < 5) { throw new InvalidDataException("Empty clipboard data."); }
                    if (expected is not { } clip || frame.UInt32At(0) != clip.Id) { return; }
                    if (arrived.Length + frame.Payload.Length - 4 > clip.Size) { throw new InvalidDataException("Too much clipboard data."); }
                    arrived.Write(frame.Payload, 4, frame.Payload.Length - 4);
                    if (arrived.Length < clip.Size) { Ask(); break; }
                    complete = new Clip(clip.Kind, arrived.ToArray());
                    expected = null;
                    break;
            }
        }
        if (complete != null) { received(complete); }
    }

    private void Ask() => send(new Frame(FrameType.ClipRead, Frame.Bytes(expected!.Value.Id).Concat(Frame.Bytes((uint)arrived.Length)).ToArray()));
}
