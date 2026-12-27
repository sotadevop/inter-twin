import XCTest
@testable import InterTwinCore

/// The way back: mouse and keyboard of the PC steer the Mac.
final class GuestTests: XCTestCase {
    // A Windows monitor above the Mac.
    private let layout = DeskLayout(
        mac: [DeskScreen(id: "mac-0", label: "Mac", owner: .mac, frame: CGRect(x: 0, y: 0, width: 1500, height: 1000))],
        pc: [PCScreen(id: "ext", label: "External", origin: .zero, size: CGSize(width: 1500, height: 1000))],
        places: ["ext": CGPoint(x: 0, y: -1000)])
    private let bottomCentre = PCPosition(screen: 0, x: 0x8000, y: 0xffff)

    private func guest(protectsMenuBar: Bool = false) throws -> GuestPointer {
        try XCTUnwrap(GuestPointer(layout: layout, position: bottomCentre, push: CGVector(dx: 0, dy: 8), protectsMenuBar: protectsMenuBar))
    }

    func testComesInOnlyWhereTheMacStands() throws {
        let point = try guest().point
        XCTAssertEqual(point.x, 750, accuracy: 1)
        XCTAssertEqual(point.y, 7, accuracy: 1)
        XCTAssertNil(GuestPointer(layout: layout, position: bottomCentre, push: CGVector(dx: 0, dy: -8), protectsMenuBar: false))
        XCTAssertNil(GuestPointer(layout: layout, position: PCPosition(screen: 9, x: 0, y: 0), push: CGVector(dx: 0, dy: 8), protectsMenuBar: false))
    }

    func testMovesStopsAndGoesBack() throws {
        var pointer = try guest()
        XCTAssertEqual(pointer.move(by: CGVector(dx: -5000, dy: 100), in: layout, staysOnMac: false), .onMac(CGPoint(x: 0, y: pointer.point.y)))
        XCTAssertEqual(pointer.move(by: CGVector(dx: 0, dy: -500), in: layout, staysOnMac: true), .onMac(.zero))
        guard case .backToPC(let position) = pointer.move(by: CGVector(dx: 0, dy: -10), in: layout, staysOnMac: false) else {
            return XCTFail("should go back")
        }
        XCTAssertEqual(position.x, 0)
        XCTAssertGreaterThan(position.y, 64000)
    }

    func testMenuBarProtectionAlsoWorksForTheOtherMouse() throws {
        var pointer = try guest(protectsMenuBar: true)
        _ = pointer.move(by: CGVector(dx: 0, dy: -7), in: layout, staysOnMac: false)
        guard case .onMac = pointer.move(by: CGVector(dx: 0, dy: -5), in: layout, staysOnMac: false) else { return XCTFail("too early") }
        guard case .backToPC = pointer.move(by: CGVector(dx: 0, dy: -25), in: layout, staysOnMac: false) else { return XCTFail("too late") }
    }

    private func keyCode(_ keys: inout GuestKeys, _ code: UInt16, extended: Bool = false, _ plain: Character? = nil, _ typed: Character? = nil) -> CGKeyCode? {
        guard case .press(let stroke) = keys.keyDown(code, extended: extended, plain: plain?.utf16.first ?? 0, typed: typed?.utf16.first ?? 0)
        else { return nil }
        return stroke.keyCode
    }

    func testControlCBecomesCommandC() {
        var keys = GuestKeys(isISOKeyboard: true, layout: nil)
        XCTAssertEqual(keyCode(&keys, 0x1D), 55)
        guard case .press(let c) = keys.keyDown(0x2E, extended: false) else { return XCTFail("no key") }
        XCTAssertEqual(c.keyCode, 8)
        XCTAssertTrue(c.flags.contains(.maskCommand))
        guard case .press(let again) = keys.keyDown(0x2E, extended: false) else { return XCTFail("no key") }
        XCTAssertTrue(again.isRepeat)
        let released = keys.releaseAll()
        XCTAssertEqual(released.map(\.keyCode), [8, 55]) // the shortcut ends before Command does
        XCTAssertEqual(released.last?.flags, [])
        XCTAssertNil(keys.keyUp(0x2E, extended: false))
    }

    func testKeysThatDifferBetweenKeyboards() {
        var iso = GuestKeys(isISOKeyboard: true, layout: nil), ansi = GuestKeys(isISOKeyboard: false, layout: nil)
        XCTAssertEqual(keyCode(&iso, 0x56), 50)
        XCTAssertEqual(keyCode(&iso, 0x29), 10)
        XCTAssertEqual(keyCode(&ansi, 0x29), 50)
        XCTAssertEqual(keyCode(&iso, 0x4B, extended: true), 123) // arrow
        XCTAssertEqual(keyCode(&iso, 0x4B), 86) // number pad
        XCTAssertNil(keyCode(&iso, 0x7F))
    }

    /// A PC with a German keyboard types on a Mac with an American one.
    func testLettersGoByWhatTheyMean() throws {
        let american = try XCTUnwrap(KeyboardLayout.named("com.apple.keylayout.US"))
        var keys = GuestKeys(isISOKeyboard: true, layout: american)
        XCTAssertEqual(keyCode(&keys, 0x15, "z", "z"), 6) // the key next to X, where Z is on the Mac
        XCTAssertEqual(keys.keyUp(0x15, extended: false)?.keyCode, 6)
        XCTAssertEqual(keys.keyDown(0x1A, extended: false, plain: 0xFC, typed: 0xFC), .type("\u{FC}")) // no such key here
        XCTAssertNil(keys.keyUp(0x1A, extended: false))
        XCTAssertEqual(keyCode(&keys, 0x2A), 56)
        XCTAssertEqual(keyCode(&keys, 0x15, "z", "Z"), 6)
        XCTAssertEqual(keys.keyDown(0x08, extended: false, plain: 0x37, typed: 0x2F), .type("/")) // Shift-7
    }

    func testKnowsTheLayoutsOfMacOS() throws {
        let german = try XCTUnwrap(KeyboardLayout.named("com.apple.keylayout.German"))
        XCTAssertEqual(german.position(of: 0x79), 6) // y
        XCTAssertEqual(german.typed(16, shift: true), "Z")
        XCTAssertNotNil(KeyboardLayout.current())
    }

    func testTheMacContinuesWhereTheOtherMouseIs() throws {
        XCTAssertEqual(try XCTUnwrap(RemotePointer(layout: layout, position: bottomCentre)).position, bottomCentre)
        XCTAssertNil(RemotePointer(layout: layout, position: PCPosition(screen: 9, x: 0, y: 0)))
    }

    func testTheTrackpadCanBringThePCAlong() {
        var pointer = GuestPointer(at: CGPoint(x: 10, y: 10), protectsMenuBar: false)
        XCTAssertEqual(pointer.move(by: CGVector(dx: 5, dy: 5), in: layout, staysOnMac: false), .onMac(CGPoint(x: 15, y: 15)))
    }

    func testRefusesBrokenInput() throws {
        XCTAssertThrowsError(try PCInput(Frame(.move, Data([0, 1]))))
        XCTAssertThrowsError(try PCInput(Frame(.button, Data([7, 1]))))
        XCTAssertNil(try PCInput(Frame(.welcome)))
    }
}
