import CoreGraphics

/// Translates Windows keys into Mac keys, and keeps track of the held modifiers.
///
/// It's the reverse of `KeyTranslator`: left Ctrl becomes Command, so Ctrl-C still copies.
public struct GuestKeys {
    public struct Stroke: Equatable {
        public let keyCode: CGKeyCode
        public let down: Bool
        public let isRepeat: Bool
        /// Everything that's held after this stroke.
        public let flags: CGEventFlags
    }

    private struct Modifier {
        let keyCode: CGKeyCode
        let flag: CGEventFlags
        /// macOS also tells left and right apart.
        let side: UInt64
        var flags: CGEventFlags { [flag, CGEventFlags(rawValue: side)] }
    }

    private static let modifiers: [KeyTranslator.Key: Modifier] = [
        .init(0x1D): Modifier(keyCode: 55, flag: .maskCommand, side: 0x8),
        .init(0x1D, extended: true): Modifier(keyCode: 62, flag: .maskControl, side: 0x2000),
        .init(0x5B, extended: true): Modifier(keyCode: 59, flag: .maskControl, side: 0x1),
        .init(0x5C, extended: true): Modifier(keyCode: 62, flag: .maskControl, side: 0x2000),
        .init(0x38): Modifier(keyCode: 58, flag: .maskAlternate, side: 0x20),
        .init(0x38, extended: true): Modifier(keyCode: 61, flag: .maskAlternate, side: 0x40),
        .init(0x2A): Modifier(keyCode: 56, flag: .maskShift, side: 0x2),
        .init(0x36): Modifier(keyCode: 60, flag: .maskShift, side: 0x4),
    ]
    private static let keys = Dictionary(KeyTranslator.keys.map { ($1, $0) }, uniquingKeysWith: { first, _ in first })
    private static let arrows: ClosedRange<CGKeyCode> = 123...126
    /// F1 to F12 and the block with Home and End. macOS marks them and the arrows with the Fn flag.
    private static let functionKeys: Set<CGKeyCode> = [122, 120, 99, 118, 96, 97, 98, 100, 101, 109, 103, 111,
                                                       114, 115, 116, 117, 119, 121, 123, 124, 125, 126]

    private let isISOKeyboard: Bool
    private var held: [KeyTranslator.Key: CGKeyCode] = [:]

    public init(isISOKeyboard: Bool) { self.isISOKeyboard = isISOKeyboard }

    /// What clicks and scrolling need to know, for example for Command-click.
    public var flags: CGEventFlags {
        held.keys.reduce(into: []) { flags, key in
            if let modifier = GuestKeys.modifiers[key] { flags.formUnion(modifier.flags) }
        }
    }

    /// Returns nil for keys that don't exist on the Mac.
    public mutating func key(_ code: UInt16, extended: Bool, down: Bool) -> Stroke? {
        let key = KeyTranslator.Key(code, extended: extended)
        if down {
            guard let keyCode = translate(key) else { return nil }
            let isRepeat = held[key] != nil
            if isRepeat && GuestKeys.modifiers[key] != nil { return nil }
            held[key] = keyCode
            return stroke(keyCode, down: true, isRepeat: isRepeat)
        }
        guard let keyCode = held.removeValue(forKey: key) else { return nil }
        // Another key may stand for the same Mac key, such as right Ctrl and right Windows.
        if held.values.contains(keyCode) { return nil }
        return stroke(keyCode, down: false, isRepeat: false)
    }

    /// Lets go of everything, so nothing stays stuck when the PC leaves. Modifiers go last.
    public mutating func releaseAll() -> [Stroke] {
        let plain = held.keys.filter { GuestKeys.modifiers[$0] == nil }, modifiers = held.keys.filter { GuestKeys.modifiers[$0] != nil }
        return (plain + modifiers).compactMap { key($0.code, extended: $0.isExtended, down: false) }
    }

    private func stroke(_ keyCode: CGKeyCode, down: Bool, isRepeat: Bool) -> Stroke {
        var flags = self.flags
        if GuestKeys.functionKeys.contains(keyCode) { flags.insert(.maskSecondaryFn) }
        if GuestKeys.arrows.contains(keyCode) { flags.insert(.maskNumericPad) }
        return Stroke(keyCode: keyCode, down: down, isRepeat: isRepeat, flags: flags)
    }

    private func translate(_ key: KeyTranslator.Key) -> CGKeyCode? {
        if let modifier = GuestKeys.modifiers[key] { return modifier.keyCode }
        // European keyboards have an extra key next to the left Shift, and macOS numbers the two keys the other way round.
        if key == .init(0x29) { return isISOKeyboard ? 10 : 50 }
        if key == .init(0x56) { return isISOKeyboard ? 50 : 10 }
        return GuestKeys.keys[key]
    }
}
