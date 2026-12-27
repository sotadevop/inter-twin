using System;
using System.Collections.Generic;
using System.Text;

namespace InterTwin.Core;

/// <summary>One monitor of this PC, in pixels. The Mac needs it to know where screens begin and end.</summary>
public sealed class ScreenInfo(string id, string label, int x, int y, int width, int height, double scale)
{
    private const int MaxText = 60;

    /// <summary>Stays the same for the same monitor, so the Mac can remember its place on the desk.</summary>
    public string Id { get; } = id;
    public string Label { get; } = label;
    public int X { get; } = x;
    public int Y { get; } = y;
    public int Width { get; } = width;
    public int Height { get; } = height;
    /// <summary>1.0 at 100% display scaling, 1.5 at 150%, and so on.</summary>
    public double Scale { get; } = scale;

    /// <summary>Turns a position from the Mac (0 to 65535 along each side) into a pixel.</summary>
    public (int X, int Y) PixelAt(ushort x, ushort y) =>
        (X + (int)Math.Round(x / 65535.0 * (Width - 1)), Y + (int)Math.Round(y / 65535.0 * (Height - 1)));

    public bool Contains(int x, int y) => x >= X && x < X + Width && y >= Y && y < Y + Height;

    /// <summary>The opposite of <see cref="PixelAt"/>.</summary>
    public (ushort X, ushort Y) PositionOf(int pixelX, int pixelY) =>
        (Share(pixelX - X, Width), Share(pixelY - Y, Height));

    private static ushort Share(int offset, int length) =>
        (ushort)Math.Round(Math.Min(Math.Max(offset / (length - 1.0), 0), 1) * 65535);

    public static Frame Encode(IReadOnlyList<ScreenInfo> screens)
    {
        List<byte> bytes = new() { (byte)screens.Count };
        foreach (ScreenInfo screen in screens)
        {
            AddNumber(bytes, (uint)screen.X, 4);
            AddNumber(bytes, (uint)screen.Y, 4);
            AddNumber(bytes, (uint)screen.Width, 2);
            AddNumber(bytes, (uint)screen.Height, 2);
            AddNumber(bytes, (uint)Math.Round(screen.Scale * 100), 2);
            AddText(bytes, screen.Id);
            AddText(bytes, screen.Label);
        }
        return new Frame(FrameType.Screens, bytes.ToArray());
    }

    private static void AddNumber(List<byte> bytes, uint value, int size)
    {
        for (int shift = (size - 1) * 8; shift >= 0; shift -= 8) { bytes.Add((byte)(value >> shift)); }
    }

    private static void AddText(List<byte> bytes, string text)
    {
        byte[] encoded = Encoding.UTF8.GetBytes(text.Length > MaxText ? text.Substring(0, MaxText) : text);
        bytes.Add((byte)encoded.Length);
        bytes.AddRange(encoded);
    }
}
