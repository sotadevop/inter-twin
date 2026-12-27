using System;
using System.Collections.Generic;
using System.Linq;
using System.Text;

namespace InterTwin.Core;

/// <summary>
/// Passes the keys of this PC to the Mac while its mouse is there. Keys travel by position. The
/// exception is AltGr plus a key: that types a symbol such as @, which sits elsewhere on the Mac.
/// </summary>
public sealed class LocalKeys(Action<Frame> send)
{
    public enum Answer
    {
        /// <summary>Windows handles the key as usual.</summary>
        Pass,
        /// <summary>Windows must ignore the key.</summary>
        Swallow,
        /// <summary>Alt-Tab: the person wants to be back on Windows.</summary>
        BackToWindows,
    }

    /// <summary>Windows reports AltGr as this invisible Ctrl key plus the right Alt key.</summary>
    private const int AltGrControl = 0x21D;
    private const ushort Alt = 0x38, Tab = 0x0F;

    /// <summary>Keys that Windows didn't see going down, and whether the Mac did.</summary>
    private readonly Dictionary<(ushort Code, bool IsExtended), bool> taken = new();
    private bool isAltGr;

    /// <summary>True while a key is held that Windows knows nothing about.</summary>
    public bool HoldsKeys => taken.Count > 0;

    /// <param name="code">The position of the key (scan code).</param>
    /// <param name="isExtended">Tells keys with the same code apart, such as left and right Alt.</param>
    /// <param name="down">False when the key is let go.</param>
    /// <param name="isCaptured">Whether new keys go to the Mac.</param>
    /// <param name="symbol">Finds out what AltGr plus this key types on this PC.</param>
    public Answer Key(int code, bool isExtended, bool down, bool isCaptured, Func<string> symbol)
    {
        if (code == AltGrControl)
        {
            if (!isCaptured && !isAltGr) { return Answer.Pass; }
            isAltGr = down;
            return Answer.Swallow;
        }
        if (code is <= 0 or > 0x7F) { return Answer.Pass; }

        (ushort, bool) key = ((ushort)code, isExtended);
        if (!down)
        {
            if (!taken.TryGetValue(key, out bool isOnMac)) { return Answer.Pass; }
            taken.Remove(key);
            if (isOnMac && isCaptured) { send(KeyFrame((ushort)code, isExtended, down: false)); }
            return Answer.Swallow;
        }
        if (!isCaptured) { return Answer.Pass; }
        if (code == Tab && taken.ContainsKey((Alt, false)))
        {
            taken.Remove((Alt, false)); // Windows gets Alt and Tab again, so it also has to see them go up
            return Answer.BackToWindows;
        }

        if (isAltGr)
        {
            // AltGr itself isn't sent: the Mac would take it for Option and change the symbol.
            string text = code == Alt ? "" : symbol();
            bool isTyped = text.Length > 0 && text.All(letter => !char.IsControl(letter));
            if (isTyped) { send(new Frame(FrameType.Text, Encoding.BigEndianUnicode.GetBytes(text))); }
            taken[key] = false;
            return Answer.Swallow;
        }
        taken[key] = true;
        send(KeyFrame((ushort)code, isExtended, down: true)); // also for repeats while a key is held
        return Answer.Swallow;
    }

    private static Frame KeyFrame(ushort code, bool isExtended, bool down) => new(FrameType.Key,
        new[] { (byte)((down ? 1 : 0) | (isExtended ? 2 : 0)) }.Concat(Frame.Bytes(code)).ToArray());
}
