using System;
using System.Runtime.InteropServices;
using InterTwin.App;
using Xunit;

namespace InterTwin.AppTests;

/// <summary>Uses the real keyboard layouts of Windows.</summary>
public class KeyboardLayoutTests
{
    private const uint OnlyLoad = 0x80; // KLF_NOTELLSHELL
    private readonly KeyboardLayout german = new(LoadKeyboardLayout("00000407", OnlyLoad));
    private readonly KeyboardLayout american = new(LoadKeyboardLayout("00000409", OnlyLoad));

    [Fact]
    public void FindsLettersWhereTheyAre()
    {
        Assert.Equal((0x2C, 0x15), (german.PositionOf('y'), american.PositionOf('y')));
        Assert.Equal((0x1A, 0), (german.PositionOf('\u00FC'), american.PositionOf('\u00FC')));
        Assert.Equal((0, 0x35), (german.PositionOf('/'), american.PositionOf('/'))); // Shift-7 on a German keyboard
    }

    [Fact]
    public void KnowsWhatKeysType()
    {
        Assert.Equal("z", german.Typed(0x15, shift: false));
        Assert.Equal("Y", american.Typed(0x15, shift: true));
        Assert.Equal("@", german.Typed(0x10, shift: false, altGr: true));
        Assert.Equal("", german.Typed(0x29, shift: false)); // ^ waits for the next letter
    }

    [DllImport("user32.dll", CharSet = CharSet.Unicode)]
    private static extern IntPtr LoadKeyboardLayout(string name, uint flags);
}
