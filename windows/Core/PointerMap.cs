using System;
using System.Collections.Generic;
using System.Linq;

namespace InterTwin.Core;

/// <summary>A monitor in physical pixels. Right and Bottom are the first pixels outside it.</summary>
public readonly struct ScreenArea(int left, int top, int right, int bottom, double scale)
{
    public int Left { get; } = left;
    public int Top { get; } = top;
    public int Right { get; } = right;
    public int Bottom { get; } = bottom;
    /// <summary>1.0 at 100% display scaling, 1.5 at 150%, and so on.</summary>
    public double Scale { get; } = scale;

    public bool Contains(double x, double y) => x >= Left && x < Right && y >= Top && y < Bottom;
}

/// <summary>Works out where the Windows pointer goes, and when it returns to the Mac.</summary>
public sealed class PointerMap
{
    /// <summary>How far to push past the bottom edge before returning, so a trembling finger doesn't switch computers.</summary>
    public const double ReturnPush = 5;

    private readonly IReadOnlyList<ScreenArea> screens;
    private readonly ScreenArea entry;
    private ScreenArea current;
    private double x;
    private double y;
    private double push;

    public PointerMap(IReadOnlyList<ScreenArea> screens, ScreenArea entry)
    {
        this.screens = screens;
        this.entry = entry;
        current = entry;
    }

    public int X => (int)x;
    public int Y => (int)y;

    /// <summary>The Mac sits below the entry screen, so the pointer comes in at its bottom edge.</summary>
    public void Enter(ushort position)
    {
        current = entry;
        x = entry.Left + (entry.Right - 1 - entry.Left) * (position / 65535.0);
        y = entry.Bottom - 1;
        push = 0;
    }

    /// <summary>Returns the position along the edge if the pointer goes back to the Mac, otherwise null.</summary>
    public ushort? Move(double dx, double dy)
    {
        double nextX = x + dx * current.Scale;
        double nextY = y + dy * current.Scale;

        int found = screens.ToList().FindIndex(screen => screen.Contains(nextX, nextY));
        if (found >= 0)
        {
            current = screens[found];
            x = nextX;
            y = nextY;
            push = 0;
            return null;
        }

        push = current.Equals(entry) && nextY >= entry.Bottom ? push + nextY - (entry.Bottom - 1) : 0;
        x = Clamp(nextX, current.Left, current.Right - 1);
        y = Clamp(nextY, current.Top, current.Bottom - 1);
        if (push < ReturnPush * current.Scale) { return null; }

        push = 0;
        return (ushort)Math.Round((x - entry.Left) / (entry.Right - 1 - entry.Left) * 65535);
    }

    private static double Clamp(double value, double low, double high) => Math.Max(low, Math.Min(high, value));
}
