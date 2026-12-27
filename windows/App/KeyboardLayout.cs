using System;
using System.Runtime.InteropServices;
using System.Text;
using InterTwin.Core;

namespace InterTwin.App;

/// <summary>Asks Windows what the keys type.</summary>
internal sealed class KeyboardLayout(IntPtr handle) : IKeyboardLayout
{
    private const int Shift = 0x10, Control = 0x11, Alt = 0x12, CapsLock = 0x14;

    /// <summary>Each window can have its own layout.</summary>
    public static KeyboardLayout OfWindowInFront() =>
        new(GetKeyboardLayout(GetWindowThreadProcessId(GetForegroundWindow(), IntPtr.Zero)));

    public ushort PositionOf(char symbol)
    {
        short found = VkKeyScanEx(symbol, handle);
        bool needsModifier = found >> 8 != 0; // also true if there's no such key
        uint code = needsModifier ? 0 : MapVirtualKeyEx((uint)found & 0xFF, 0, handle); // 0: from key to scan code
        return KeyPositions.IsTyping((int)code, isExtended: false) ? (ushort)code : (ushort)0;
    }

    public string Typed(ushort code, bool shift, bool altGr = false)
    {
        const uint leavesStateAlone = 4;
        byte[] state = new byte[256];
        if (shift) { state[Shift] = 0x80; }
        if (altGr) { state[Control] = state[Alt] = 0x80; }
        state[CapsLock] = (byte)(GetKeyState(CapsLock) & 1);
        uint key = MapVirtualKeyEx(code, 1, handle); // 1: from scan code to key
        StringBuilder text = new(8);
        int length = ToUnicodeEx(key, code, state, text, text.Capacity, leavesStateAlone, handle);
        return length > 0 ? text.ToString(0, length) : "";
    }

    [DllImport("user32.dll")]
    private static extern IntPtr GetForegroundWindow();

    [DllImport("user32.dll")]
    private static extern uint GetWindowThreadProcessId(IntPtr window, IntPtr process);

    [DllImport("user32.dll")]
    private static extern IntPtr GetKeyboardLayout(uint thread);

    [DllImport("user32.dll")]
    private static extern short GetKeyState(int key);

    [DllImport("user32.dll", CharSet = CharSet.Unicode)]
    private static extern short VkKeyScanEx(char symbol, IntPtr layout);

    [DllImport("user32.dll")]
    private static extern uint MapVirtualKeyEx(uint code, uint kind, IntPtr layout);

    [DllImport("user32.dll", CharSet = CharSet.Unicode)]
    private static extern int ToUnicodeEx(uint key, uint code, byte[] state, StringBuilder text, int size, uint flags, IntPtr layout);
}
