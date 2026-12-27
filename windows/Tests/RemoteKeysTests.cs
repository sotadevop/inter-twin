using System.Collections.Generic;
using InterTwin.Core;
using Xunit;

namespace InterTwin.Tests;

/// <summary>A Mac with an American keyboard types on a PC with a German one.</summary>
public class RemoteKeysTests
{
    private const ushort Shift = 0x2A, Control = 0x1D;

    private readonly List<string> done = new();
    private readonly FakeLayout german = new();
    private readonly RemoteKeys keys;

    public RemoteKeysTests() =>
        keys = new RemoteKeys((code, _, down) => done.Add($"{(down ? "down" : "up")} {code:x}"), text => done.Add("type " + text));

    [Fact]
    public void YStaysY()
    {
        keys.Down(0x15, false, 'y', 'y', german);
        keys.Down(0x15, false, 'y', 'y', german); // held
        keys.Up(0x15, false);
        Assert.Equal(new[] { "down 2c", "down 2c", "up 2c" }, done);
    }

    [Fact]
    public void ShortcutsGoByLetterToo()
    {
        keys.Down(Control, false, '\0', '\0', german);
        keys.Down(0x2C, false, 'z', '\0', german);
        keys.ReleaseAll();
        Assert.Equal(new[] { "down 1d", "down 15" }, done.GetRange(0, 2));
        Assert.Equal(4, done.Count);
    }

    [Fact]
    public void ASymbolThatSitsElsewhereIsTyped()
    {
        keys.Down(Shift, false, '\0', '\0', german);
        keys.Down(0x03, false, '2', '@', german); // Shift-2 types " on a German keyboard
        keys.Up(0x03, false);
        Assert.Equal(new[] { "down 2a", "type @" }, done);
    }

    [Fact]
    public void KeysWithoutASymbolGoByPosition()
    {
        keys.Down(0x4B, true, '\0', '\0', german);
        keys.Up(0x4B, true);
        keys.Up(0x4B, true);
        Assert.Equal(new[] { "down 4b", "up 4b" }, done);
    }
}
