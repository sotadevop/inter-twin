import CoreGraphics

/// Translates Windows keys into Mac keys, and keeps track of the held modifiers.
///
/// It's the reverse of `KeyTranslator`: left Ctrl becomes Command, so Ctrl-C still copies. Letters go
/// by what they mean: if Y sits elsewhere on the Mac, that key is pressed. If no key here types the
/// symbol, it's typed directly.
public struct GuestKeys {
    public enum Action: Equatable {
        case press(Stroke)
        case type(String)
    }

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

    private static let shortcuts: CGEventFlags = [.maskCommand, .maskControl, .maskAlternate]

    private let isISOKeyboard: Bool
    private let layout: KeyboardLayout?
    private var held: [KeyTranslator.Key: CGKeyCode] = [:]

    /// - Parameter layout: without one, all keys go by position
    public init(isISOKeyboard: Bool, layout: KeyboardLayout?) { (self.isISOKeyboard, self.layout) = (isISOKeyboard, layout) }

    /// What clicks and scrolling need to know, for example for Command-click.
    public var flags: CGEventFlags {
        held.keys.reduce(into: []) { flags, key in
            if let modifier = GuestKeys.modifiers[key] { flags.formUnion(modifier.flags) }
        }
    }

    /// Returns nil for keys that don't exist on the Mac.
    /// - Parameters:
    ///   - plain: what the key types on the PC without any modifiers, or 0
    ///   - typed: what the person typed with it, or 0 if it's a shortcut or not a symbol
    public mutating func keyDown(_ code: UInt16, extended: Bool, plain: UInt16 = 0, typed: UInt16 = 0) -> Action? {
        let key = KeyTranslator.Key(code, extended: extended)
        // While a key is held it repeats, and has to stay the same key.
        guard let keyCode = held[key] ?? layout?.position(of: plain) ?? translate(key) else { return nil }
        if typed != 0, held[key] == nil, let layout, flags.isDisjoint(with: GuestKeys.shortcuts),
           layout.typed(keyCode, shift: flags.contains(.maskShift)).single != typed {
            return .type(String(utf16CodeUnits: [typed], count: 1))
        }
        return press(key, keyCode, down: true).map(Action.press)
    }

    public mutating func keyUp(_ code: UInt16, extended: Bool) -> Stroke? {
        let key = KeyTranslator.Key(code, extended: extended)
        return held[key].flatMap { press(key, $0, down: false) }
    }

    private mutating func press(_ key: KeyTranslator.Key, _ keyCode: CGKeyCode, down: Bool) -> Stroke? {
        if down {
            let isRepeat = held[key] != nil
            if isRepeat && GuestKeys.modifiers[key] != nil { return nil }
            held[key] = keyCode
            return stroke(keyCode, down: true, isRepeat: isRepeat)
        }
        held[key] = nil
        // Another key may stand for the same Mac key, such as right Ctrl and right Windows.
        if held.values.contains(keyCode) { return nil }
        return stroke(keyCode, down: false, isRepeat: false)
    }

    /// Lets go of everything, so nothing stays stuck when the PC leaves. Modifiers go last.
    public mutating func releaseAll() -> [Stroke] {
        let plain = held.keys.filter { GuestKeys.modifiers[$0] == nil }, modifiers = held.keys.filter { GuestKeys.modifiers[$0] != nil }
        return (plain + modifiers).compactMap { keyUp($0.code, extended: $0.isExtended) }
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
