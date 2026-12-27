import Carbon.HIToolbox
import CoreGraphics
import Foundation

/// What the keys of this Mac type. The PC can have another layout, with Y and Z swapped for example.
///
/// macOS only answers these questions on the main thread.
public struct KeyboardLayout {
    private let data: Data
    private let keyboardType: UInt32
    /// The keys that type a symbol without Shift.
    private var positions: [UInt16: CGKeyCode] = [:]

    /// The layout that's chosen in the menu bar now.
    public static func current() -> KeyboardLayout? {
        KeyboardLayout(TISCopyCurrentKeyboardLayoutInputSource()?.takeRetainedValue())
    }

    /// - Parameter name: for example "com.apple.keylayout.German"
    static func named(_ name: String) -> KeyboardLayout? {
        let wanted = [kTISPropertyInputSourceID as String: name] as CFDictionary
        let found = TISCreateInputSourceList(wanted, true)?.takeRetainedValue() as? [TISInputSource]
        return KeyboardLayout(found?.first)
    }

    private init?(_ source: TISInputSource?) {
        guard let source, let property = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData) else { return nil }
        data = Unmanaged<CFData>.fromOpaque(property).takeUnretainedValue() as Data
        keyboardType = UInt32(LMGetKbdType())
        // 10 and 50 are the keys next to 1 and the left Shift. Which is which depends on the keyboard.
        let typing = KeyTranslator.keys.filter { $1.isTyping }.map(\.key) + [10, 50]
        for code in typing.sorted() {
            if let symbol = typed(CGKeyCode(code), shift: false).single, positions[symbol] == nil { positions[symbol] = CGKeyCode(code) }
        }
    }

    /// The key that types this symbol without Shift.
    func position(of symbol: UInt16) -> CGKeyCode? { positions[symbol] }

    /// Empty for keys that type nothing by themselves, such as accents.
    func typed(_ code: CGKeyCode, shift: Bool) -> String {
        var waitingAccent: UInt32 = 0, length = 0
        var symbols = [UniChar](repeating: 0, count: 8)
        let status = data.withUnsafeBytes { bytes in
            UCKeyTranslate(bytes.bindMemory(to: UCKeyboardLayout.self).baseAddress, code, UInt16(kUCKeyActionDown),
                           shift ? UInt32(shiftKey >> 8) : 0, keyboardType, 0, &waitingAccent, symbols.count, &length, &symbols)
        }
        return status == noErr ? String(utf16CodeUnits: symbols, count: length) : ""
    }
}

extension String {
    /// The symbol as it travels to the PC, or nil if this isn't exactly one that can be typed.
    var single: UInt16? {
        guard utf16.count == 1, let symbol = utf16.first, isTypable else { return nil }
        return symbol
    }

    /// Arrow and function keys also have "characters", in a private range of Unicode.
    var isTypable: Bool {
        !isEmpty && unicodeScalars.allSatisfy { $0.value >= 0x20 && $0.value != 0x7F && !(0xF700...0xF8FE).contains($0.value) }
    }
}
