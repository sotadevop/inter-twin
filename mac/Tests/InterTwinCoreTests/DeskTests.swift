import XCTest
@testable import InterTwinCore

final class DeskTests: XCTestCase {
    // A MacBook with an external Windows monitor above it and a Windows laptop to its right.
    private let mac = DeskScreen(id: "mac-0", label: "Mac", owner: .mac, frame: CGRect(x: 0, y: 0, width: 1512, height: 982))
    private let external = PCScreen(id: "ext", label: "External", origin: .zero, size: CGSize(width: 1920, height: 1080))
    private let laptop = PCScreen(id: "lap", label: "Laptop", origin: CGPoint(x: 1920, y: 0), size: CGSize(width: 1280, height: 800))

    private func desk() -> DeskLayout {
        DeskLayout(mac: [mac], pc: [external, laptop],
                   places: ["ext": CGPoint(x: -204, y: -1080), "lap": CGPoint(x: 1512, y: 100)])
    }

    private func frame(_ id: String, in layout: DeskLayout) throws -> CGRect {
        try XCTUnwrap(layout.screens.first { $0.id == id }).frame
    }

    // MARK: Arranging

    func testNewScreensStartAboveTheMacAndAreReachable() throws {
        let layout = DeskLayout(mac: [mac], pc: [external, laptop], places: [:])
        XCTAssertEqual(try frame("ext", in: layout), CGRect(x: -204, y: -1080, width: 1920, height: 1080))
        XCTAssertEqual(try frame("lap", in: layout).minX, 1716)
        XCTAssertTrue(layout.unreachable.isEmpty)
    }

    func testADroppedScreenSnapsToTheMacWithoutOverlapping() throws {
        var layout = desk()
        layout.place("lap", at: CGPoint(x: 1450, y: 20)) // dropped partly on top of the Mac
        let laptop = try frame("lap", in: layout)
        XCTAssertEqual(laptop.minX, 1512)
        XCTAssertEqual(laptop.minY, 0) // nearly aligned, so it lines up
        XCTAssertTrue(layout.unreachable.isEmpty)
    }

    func testNoArrangementEverOverlaps() {
        var random = SystemRandomNumberGenerator()
        var layout = desk()
        for _ in 0..<500 {
            let id = Bool.random(using: &random) ? "ext" : "lap"
            layout.place(id, at: CGPoint(x: .random(in: -4000...4000), y: .random(in: -3000...3000)))
            for a in layout.screens {
                for b in layout.screens where a.id != b.id {
                    let shared = a.frame.intersection(b.frame)
                    XCTAssertTrue(shared.isNull || shared.width < 1 || shared.height < 1, "\(layout)")
                }
            }
        }
    }

    func testAScreenThatLostItsNeighbourIsReported() {
        var layout = DeskLayout(mac: [mac], pc: [external, laptop], places: [:]) // the laptop only touches the external one
        layout.place("ext", at: CGPoint(x: -1920, y: 0))
        XCTAssertEqual(layout.unreachable, ["lap"])
    }

    func testScreensStayReachableAfterAChangedMacResolution() {
        let smaller = DeskScreen(id: "mac-0", label: "Mac", owner: .mac, frame: CGRect(x: 0, y: 0, width: 1280, height: 800))
        let layout = DeskLayout(mac: [smaller], pc: [external, laptop], places: desk().places)
        // The exact place may shift, but every screen has to stay within reach.
        XCTAssertTrue(layout.unreachable.isEmpty)
    }

    // MARK: Leaving the Mac

    func testLeavesThroughEachEdgeOnlyWhereAScreenStands() {
        var exit = MacExit(protectsMenuBar: false)
        let layout = desk()
        XCTAssertEqual(exit.moved(to: CGPoint(x: 700, y: 0), by: CGVector(dx: 0, dy: -5), in: layout)?.screen.id, "ext")
        XCTAssertEqual(exit.moved(to: CGPoint(x: 1511, y: 500), by: CGVector(dx: 5, dy: 0), in: layout)?.screen.id, "lap")
        XCTAssertNil(exit.moved(to: CGPoint(x: 1511, y: 50), by: CGVector(dx: 5, dy: 0), in: layout)) // above the laptop
        XCTAssertNil(exit.moved(to: CGPoint(x: 0, y: 500), by: CGVector(dx: -5, dy: 0), in: layout))
        XCTAssertNil(exit.moved(to: CGPoint(x: 700, y: 981), by: CGVector(dx: 0, dy: 5), in: layout))
        XCTAssertNil(exit.moved(to: CGPoint(x: 700, y: 10), by: CGVector(dx: 0, dy: -30), in: layout)) // in the menu bar
        XCTAssertNil(exit.moved(to: CGPoint(x: 700, y: 0), by: CGVector(dx: 5, dy: 0), in: layout)) // along the edge
    }

    func testKeepsItsPlaceAndSpeedWhenCrossing() throws {
        var exit = MacExit(protectsMenuBar: false)
        let next = try XCTUnwrap(exit.moved(to: CGPoint(x: 700, y: 0), by: CGVector(dx: 3, dy: -40), in: desk()))
        XCTAssertEqual(next.point, CGPoint(x: 700, y: -40))
    }

    func testMenuBarProtectionAsksForAPushAtTheTopOnly() {
        var exit = MacExit(protectsMenuBar: true)
        let layout = desk(), top = CGPoint(x: 500, y: 0)
        XCTAssertNil(exit.moved(to: top, by: CGVector(dx: 0, dy: -15), in: layout))
        XCTAssertNil(exit.moved(to: CGPoint(x: 500, y: 10), by: CGVector(dx: 0, dy: 10), in: layout)) // starts over
        XCTAssertNil(exit.moved(to: top, by: CGVector(dx: 0, dy: -15), in: layout))
        XCTAssertNotNil(exit.moved(to: top, by: CGVector(dx: 0, dy: -15), in: layout))
        XCTAssertNotNil(exit.moved(to: CGPoint(x: 1511, y: 500), by: CGVector(dx: 2, dy: 0), in: layout))
    }

    // MARK: On Windows

    private func pointer(on id: String, at point: CGPoint) throws -> RemotePointer {
        let layout = desk()
        return RemotePointer(layout: layout, screen: try XCTUnwrap(layout.screens.first { $0.id == id }), point: point)
    }

    func testReturnsToTheMacAfterASmallPush() throws {
        var pointer = try pointer(on: "ext", at: CGPoint(x: 700, y: -1))
        guard case .onPC = pointer.move(by: CGVector(dx: 0, dy: 3), staysOnPC: false) else { return XCTFail("too early") }
        XCTAssertEqual(pointer.move(by: CGVector(dx: 0, dy: 10), staysOnPC: false), .backToMac(CGPoint(x: 700, y: 9)))
    }

    func testAHeldButtonKeepsThePointerOnWindows() throws {
        var pointer = try pointer(on: "ext", at: CGPoint(x: 700, y: -1))
        guard case .onPC = pointer.move(by: CGVector(dx: 0, dy: 100), staysOnPC: true) else { return XCTFail("left") }
    }

    func testStopsWhereNoScreenStands() throws {
        var pointer = try pointer(on: "ext", at: CGPoint(x: 0, y: -500))
        XCTAssertEqual(pointer.move(by: CGVector(dx: -5000, dy: 0), staysOnPC: false), .onPC(.point(PCPosition(screen: 0, x: 0, y: 35227))))
    }

    func testMovesBetweenWindowsScreensTheWayTheyStand() throws {
        var layout = desk()
        layout.place("lap", at: CGPoint(x: 1716, y: -900)) // right of the external monitor
        var pointer = RemotePointer(layout: layout, screen: try XCTUnwrap(layout.screens.first { $0.id == "ext" }),
                                    point: CGPoint(x: 1700, y: -500))
        guard case .onPC(let frame) = pointer.move(by: CGVector(dx: 30, dy: 0), staysOnPC: false) else { return XCTFail("left") }
        XCTAssertEqual(frame.payload[0], 1)
    }
}
