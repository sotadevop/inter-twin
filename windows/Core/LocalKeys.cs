using System;
using System.Collections.Generic;
using System.Linq;
using System.Text;

namespace InterTwin.Core;

/// <summary>
/// Passes the keys of this PC to the Mac while its mouse is there. A key travels with its position
/// and with what it types here, because the Mac may have another layout. AltGr plus a key types a
/// symbol such as @, and only that is sent.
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
    private const ushort Alt = 0x38, Tab = 0x0F, Control = 0x1D, LeftShift = 0x2A, RightShift = 0x36, LeftWindows = 0x5B, RightWindows = 0x5C;

    /// <summary>Keys that Windows didn't see going down, and whether the Mac did.</summary>
    private readonly Dictionary<(ushort Code, bool IsExtended), bool> taken = new();
    private bool isAltGr;

    /// <summary>True while a key is held that Windows knows nothing about.</summary>
    public bool HoldsKeys => taken.Count > 0;

    /// <param name="code">The position of the key (scan code).</param>
    /// <param name="isExtended">Tells keys with the same code apart, such as left and right Alt.</param>
    /// <param name="down">False when the key is let go.</param>
    /// <param name="isCaptured">Whether new keys go to the Mac.</param>
    /// <param name="layout">What the keys type on this PC.</param>
    public Answer Key(int code, bool isExtended, bool down, bool isCaptured, IKeyboardLayout layout)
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

        bool isShift = IsDown(LeftShift) || IsDown(RightShift);
        if (isAltGr)
        {
            // AltGr itself isn't sent: the Mac would take it for Option and change the symbol.
            string text = code == Alt ? "" : layout.Typed((ushort)code, isShift, altGr: true);
            bool isTyped = text.Length > 0 && text.All(letter => !char.IsControl(letter));
            if (isTyped) { send(new Frame(FrameType.Text, Encoding.BigEndianUnicode.GetBytes(text))); }
            taken[key] = false;
            return Answer.Swallow;
        }
        taken[key] = true;
        char plain = '\0', typed = '\0';
        if (KeyPositions.IsTyping(code, isExtended))
        {
            bool isShortcut = IsDown(Control) || IsDown(Alt) || IsDown(LeftWindows) || IsDown(RightWindows);
            plain = Single(layout.Typed((ushort)code, shift: false));
            typed = isShortcut ? '\0' : Single(layout.Typed((ushort)code, isShift));
        }
        send(KeyFrame((ushort)code, isExtended, down: true, plain, typed)); // also for repeats while a key is held
        return Answer.Swallow;
    }

    private bool IsDown(ushort code) => taken.ContainsKey((code, false)) || taken.ContainsKey((code, true));

    private static char Single(string text) => text.Length == 1 && !char.IsControl(text[0]) ? text[0] : '\0';

    private static Frame KeyFrame(ushort code, bool isExtended, bool down, char plain = '\0', char typed = '\0') =>
        new(FrameType.Key, new[] { (byte)((down ? 1 : 0) | (isExtended ? 2 : 0)) }
            .Concat(Frame.Bytes(code)).Concat(Frame.Bytes(plain)).Concat(Frame.Bytes(typed)).ToArray());
}
