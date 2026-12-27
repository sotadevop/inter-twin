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

    func testControlCBecomesCommandC() {
        var keys = GuestKeys(isISOKeyboard: true)
        XCTAssertEqual(keys.key(0x1D, extended: false, down: true)?.keyCode, 55)
        let c = keys.key(0x2E, extended: false, down: true)
        XCTAssertEqual(c?.keyCode, 8)
        XCTAssertEqual(c?.flags.contains(.maskCommand), true)
        XCTAssertEqual(keys.key(0x2E, extended: false, down: true)?.isRepeat, true)
        let released = keys.releaseAll()
        XCTAssertEqual(released.map(\.keyCode), [8, 55]) // the shortcut ends before Command does
        XCTAssertEqual(released.last?.flags, [])
        XCTAssertNil(keys.key(0x2E, extended: false, down: false))
    }

    func testKeysThatDifferBetweenKeyboards() {
        var iso = GuestKeys(isISOKeyboard: true), ansi = GuestKeys(isISOKeyboard: false)
        XCTAssertEqual(iso.key(0x56, extended: false, down: true)?.keyCode, 50)
        XCTAssertEqual(iso.key(0x29, extended: false, down: true)?.keyCode, 10)
        XCTAssertEqual(ansi.key(0x29, extended: false, down: true)?.keyCode, 50)
        XCTAssertEqual(iso.key(0x4B, extended: true, down: true)?.keyCode, 123) // arrow
        XCTAssertEqual(iso.key(0x4B, extended: false, down: true)?.keyCode, 86) // number pad
        XCTAssertNil(iso.key(0x7F, extended: false, down: true))
    }

    func testRefusesBrokenInput() throws {
        XCTAssertThrowsError(try PCInput(Frame(.move, Data([0, 1]))))
        XCTAssertThrowsError(try PCInput(Frame(.button, Data([7, 1]))))
        XCTAssertNil(try PCInput(Frame(.welcome)))
    }
}
