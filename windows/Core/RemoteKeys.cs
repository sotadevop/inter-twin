using System;
using System.Collections.Generic;
using System.Linq;

namespace InterTwin.Core;

/// <summary>
/// Presses the keys of the Mac on this PC. Letters go by what they mean: if Y sits elsewhere here,
/// that key is pressed, so shortcuts are right too. If no key here types the symbol, it's typed directly.
/// </summary>
public sealed class RemoteKeys(Action<ushort, bool, bool> press, Action<string> type)
{
    private static readonly (ushort, bool) LeftShift = (0x2A, false), RightShift = (0x36, false);

    /// <summary>The held keys of the Mac, and which key is pressed here for each. Null if its symbol was typed directly.</summary>
    private readonly Dictionary<(ushort Code, bool IsExtended), (ushort Code, bool IsExtended)?> held = new();

    /// <param name="code">The position of the key (scan code).</param>
    /// <param name="isExtended">Tells keys with the same code apart, such as left and right Alt.</param>
    /// <param name="plain">What the key types on the Mac without any modifiers, or 0.</param>
    /// <param name="typed">What the person typed with it, or 0 if it's a shortcut or not a symbol.</param>
    /// <param name="layout">The layout of the window that gets the key.</param>
    public void Down(ushort code, bool isExtended, char plain, char typed, IKeyboardLayout layout)
    {
        // While a key is held it repeats, and has to stay the same key.
        if (!held.TryGetValue((code, isExtended), out (ushort Code, bool IsExtended)? target) || target == null)
        {
            ushort position = plain == 0 ? (ushort)0 : layout.PositionOf(plain);
            target = position == 0 ? (code, isExtended) : (position, false);
            bool isShift = held.ContainsValue(LeftShift) || held.ContainsValue(RightShift);
            if (typed != 0 && layout.Typed(target.Value.Code, isShift) != typed.ToString()) { target = null; }
            held[(code, isExtended)] = target;
        }
        if (target is { } key) { press(key.Code, key.IsExtended, true); } else { type(typed.ToString()); }
    }

    public void Up(ushort code, bool isExtended)
    {
        if (!held.TryGetValue((code, isExtended), out (ushort Code, bool IsExtended)? target)) { return; }
        held.Remove((code, isExtended));
        // Another key of the Mac may stand for the same key here.
        if (target is { } key && !held.ContainsValue(key)) { press(key.Code, key.IsExtended, false); }
    }

    public void ReleaseAll()
    {
        foreach ((ushort code, bool isExtended) in held.Keys.ToList()) { Up(code, isExtended); }
    }
}
