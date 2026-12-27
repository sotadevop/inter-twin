using System.Collections.Generic;
using System.Linq;
using InterTwin.Core;

namespace InterTwin.Tests;

/// <summary>Three keys of a German keyboard, where Y and Z are swapped.</summary>
internal sealed class FakeLayout : IKeyboardLayout
{
    private static readonly Dictionary<ushort, string> Keys = new() { [0x15] = "zZ", [0x2C] = "yY", [0x03] = "2\"" };

    public string AltGr { get; set; } = "";

    public ushort PositionOf(char symbol) => Keys.FirstOrDefault(key => key.Value[0] == symbol).Key;

    public string Typed(ushort code, bool shift, bool altGr = false) =>
        altGr ? AltGr : Keys.TryGetValue(code, out string? symbols) ? symbols[shift ? 1 : 0].ToString() : "";
}
