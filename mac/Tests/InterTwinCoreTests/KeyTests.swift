import XCTest
@testable import InterTwinCore

final class KeyTests: XCTestCase {
    private var keys = KeyTranslator(isISOKeyboard: true)
    private let command: UInt = 0x100008, option: UInt = 0x80020, none: UInt = 0x100

    private func down(_ code: UInt16, extended: Bool = false) -> Frame { .key(code, extended: extended, down: true) }
    private func up(_ code: UInt16, extended: Bool = false) -> Frame { .key(code, extended: extended, down: false) }

    func testLettersGoByPosition() {
        XCTAssertEqual(keys.keyDown(0, characters: "a", modifiers: none), [down(0x1E)])
        XCTAssertEqual(keys.keyUp(0), [up(0x1E)])
        XCTAssertEqual(keys.keyDown(123, characters: "\u{F702}", modifiers: none), [down(0x4B, extended: true)])
    }

    func testCommandCBecomesControlCAndNothingStaysPressed() {
        XCTAssertEqual(keys.modifiersChanged(55, modifiers: command), [down(0x1D)])
        XCTAssertEqual(keys.keyDown(8, characters: "c", modifiers: command), [down(0x2E)])
        // macOS never reports letting go of C here.
        XCTAssertEqual(keys.modifiersChanged(55, modifiers: none), [up(0x2E), up(0x1D)])
    }

    func testOptionTypesTheMacSymbol() {
        XCTAssertEqual(keys.modifiersChanged(58, modifiers: option), [])
        XCTAssertEqual(keys.keyDown(37, characters: "@", modifiers: option), [.text("@")])
        XCTAssertEqual(keys.keyUp(37), [])
        XCTAssertEqual(keys.modifiersChanged(58, modifiers: none), [])
    }

    func testOptionF4BecomesAltF4() {
        XCTAssertEqual(keys.keyDown(118, characters: "\u{F707}", modifiers: option), [down(0x38), down(0x3E)])
        XCTAssertEqual(keys.keyUp(118), [up(0x3E)])
        XCTAssertEqual(keys.modifiersChanged(58, modifiers: none), [up(0x38)])
    }

    func testAModifierHeldBeforeCrossingIsNotReleasedOnWindows() {
        XCTAssertEqual(keys.modifiersChanged(56, modifiers: none), [])
    }

    func testTheExtraKeyOfEuropeanKeyboards() {
        XCTAssertEqual(keys.keyDown(50, characters: "<", modifiers: none), [down(0x56)])
        var american = KeyTranslator(isISOKeyboard: false)
        XCTAssertEqual(american.keyDown(50, characters: "`", modifiers: none), [down(0x29)])
    }
}
