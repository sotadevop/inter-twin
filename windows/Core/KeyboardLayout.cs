namespace InterTwin.Core;

/// <summary>What the keys of this PC type. The Mac can have another layout, with Y and Z swapped for example.</summary>
public interface IKeyboardLayout
{
    /// <returns>The key (scan code) that types this symbol without Shift, or 0 if there's none.</returns>
    ushort PositionOf(char symbol);

    /// <returns>What the key types, or an empty text if it types nothing by itself, such as an accent.</returns>
    string Typed(ushort code, bool shift, bool altGr = false);
}

public static class KeyPositions
{
    /// <summary>The keys with letters, digits and punctuation. Those on the number pad don't depend on the layout.</summary>
    public static bool IsTyping(int code, bool isExtended) => !isExtended
        && code is (>= 0x02 and <= 0x0D) or (>= 0x10 and <= 0x1B) or (>= 0x1E and <= 0x29) or (>= 0x2B and <= 0x35) or 0x56;
}
