import Foundation

/// Translates Mac keys into Windows keys.
///
/// A key travels with its position and with what it types here, because Windows may have another
/// layout. Option plus a letter types a symbol on the Mac (such as @ on a German keyboard), and
/// only that is sent.
public struct KeyTranslator {
    /// The held modifiers, with separate bits for left and right. The values come from macOS.
    private enum Bit {
        static let leftControl: UInt = 0x1, rightControl: UInt = 0x2000
        static let leftShift: UInt = 0x2, rightShift: UInt = 0x4
        static let leftCommand: UInt = 0x8, rightCommand: UInt = 0x10
        static let leftOption: UInt = 0x20, rightOption: UInt = 0x40
        static let options = leftOption | rightOption
        static let shortcuts = leftControl | rightControl | leftCommand | rightCommand
    }

    struct Key: Hashable {
        let code: UInt16
        let isExtended: Bool
        init(_ code: UInt16, extended: Bool = false) { (self.code, isExtended) = (code, extended) }
        /// Letters, digits and punctuation. Keys on the number pad don't depend on the layout.
        var isTyping: Bool {
            guard !isExtended else { return false }
            return switch code {
            case 0x02...0x0D, 0x10...0x1B, 0x1E...0x29, 0x2B...0x35, 0x56: true
            default: false
            }
        }
        func frame(down: Bool) -> Frame { .key(code, extended: isExtended, down: down) }
    }

    private static let alt = Key(0x38)
    private static let capsLock = Key(0x3A)

    /// Command becomes Ctrl, so that Command-C still copies. The right Command key is the Windows key.
    private static let modifiers: [UInt16: (bit: UInt, key: Key)] = [
        55: (Bit.leftCommand, Key(0x1D)), 54: (Bit.rightCommand, Key(0x5B, extended: true)),
        59: (Bit.leftControl, Key(0x1D, extended: true)), 62: (Bit.rightControl, Key(0x1D, extended: true)),
        56: (Bit.leftShift, Key(0x2A)), 60: (Bit.rightShift, Key(0x36)),
    ]

    static let keys: [UInt16: Key] = {
        let plain: [UInt16: UInt16] = [
            // Letters
            0: 0x1E, 1: 0x1F, 2: 0x20, 3: 0x21, 4: 0x23, 5: 0x22, 6: 0x2C, 7: 0x2D, 8: 0x2E, 9: 0x2F, 11: 0x30,
            12: 0x10, 13: 0x11, 14: 0x12, 15: 0x13, 16: 0x15, 17: 0x14, 31: 0x18, 32: 0x16, 34: 0x17, 35: 0x19,
            37: 0x26, 38: 0x24, 40: 0x25, 45: 0x31, 46: 0x32,
            // Digits
            18: 0x02, 19: 0x03, 20: 0x04, 21: 0x05, 23: 0x06, 22: 0x07, 26: 0x08, 28: 0x09, 25: 0x0A, 29: 0x0B,
            // Punctuation, named by position: - = [ ] ; ' \ , . /
            27: 0x0C, 24: 0x0D, 33: 0x1A, 30: 0x1B, 41: 0x27, 39: 0x28, 42: 0x2B, 43: 0x33, 47: 0x34, 44: 0x35,
            // Return, Tab, Space, Backspace, Escape
            36: 0x1C, 48: 0x0F, 49: 0x39, 51: 0x0E, 53: 0x01,
            // F1 to F12
            122: 0x3B, 120: 0x3C, 99: 0x3D, 118: 0x3E, 96: 0x3F, 97: 0x40, 98: 0x41, 100: 0x42, 101: 0x43, 109: 0x44,
            103: 0x57, 111: 0x58,
            // Number pad: Clear (Num Lock), digits, decimal, * + -
            71: 0x45, 82: 0x52, 83: 0x4F, 84: 0x50, 85: 0x51, 86: 0x4B, 87: 0x4C, 88: 0x4D, 89: 0x47, 91: 0x48, 92: 0x49,
            65: 0x53, 67: 0x37, 69: 0x4E, 78: 0x4A,
        ]
        let extended: [UInt16: UInt16] = [
            // Arrows, Home, End, Page Up, Page Down, Forward Delete, Help (Insert), menu key
            123: 0x4B, 124: 0x4D, 125: 0x50, 126: 0x48, 115: 0x47, 119: 0x4F, 116: 0x49, 121: 0x51, 117: 0x53, 114: 0x52, 110: 0x5D,
            // Number pad: Enter and /
            76: 0x1C, 75: 0x35,
        ]
        return plain.mapValues { Key($0) }.merging(extended.mapValues { Key($0, extended: true) }) { first, _ in first }
    }()

    /// European keyboards have an extra key next to the left Shift, and macOS numbers the two keys the other way round.
    private let isISOKeyboard: Bool
    private var pressed: [UInt16: Key] = [:]
    private var isAltSent = false

    public init(isISOKeyboard: Bool) { self.isISOKeyboard = isISOKeyboard }

    /// - Parameters:
    ///   - characters: what the person typed
    ///   - plain: what the key types without any modifiers
    public mutating func keyDown(_ code: UInt16, characters: String, plain: String, modifiers: UInt) -> [Frame] {
        guard let key = translate(code) else { return [] }
        var frames: [Frame] = []
        if modifiers & Bit.options != 0 {
            if modifiers & Bit.shortcuts == 0, characters.isTypable { return [.text(characters)] }
            if !isAltSent {
                isAltSent = true
                frames.append(KeyTranslator.alt.frame(down: true))
            }
        }
        pressed[code] = key
        guard key.isTyping else { return frames + [key.frame(down: true)] }
        let isShortcut = modifiers & (Bit.shortcuts | Bit.options) != 0
        return frames + [.key(key.code, extended: false, down: true, plain: plain.single ?? 0, typed: isShortcut ? 0 : characters.single ?? 0)]
    }

    public mutating func keyUp(_ code: UInt16) -> [Frame] {
        pressed.removeValue(forKey: code).map { [$0.frame(down: false)] } ?? []
    }

    public mutating func modifiersChanged(_ code: UInt16, modifiers: UInt) -> [Frame] {
        if code == 57 { return [KeyTranslator.capsLock.frame(down: true), KeyTranslator.capsLock.frame(down: false)] }
        if code == 58 || code == 61 {
            // Pressing Option alone sends nothing yet: on Windows, Alt would jump into the menu.
            guard isAltSent, modifiers & Bit.options == 0 else { return [] }
            isAltSent = false
            return [KeyTranslator.alt.frame(down: false)]
        }
        guard let (bit, key) = KeyTranslator.modifiers[code] else { return [] }
        if modifiers & bit != 0 {
            pressed[code] = key
            return [key.frame(down: true)]
        }
        guard pressed.removeValue(forKey: code) != nil else { return [] }
        var frames: [Frame] = []
        if code == 55 || code == 54 {
            // macOS doesn't report letting go of a key while Command is held, so release those now.
            for (held, heldKey) in pressed where KeyTranslator.modifiers[held] == nil {
                frames.append(heldKey.frame(down: false))
                pressed[held] = nil
            }
        }
        if !pressed.values.contains(key) { frames.append(key.frame(down: false)) }
        return frames
    }

    private func translate(_ code: UInt16) -> Key? {
        switch code {
        case 10: return Key(0x29)
        case 50: return Key(isISOKeyboard ? 0x56 : 0x29)
        default: return KeyTranslator.keys[code]
        }
    }
}
