import XCTest
@testable import InterTwinCore

final class CoreTests: XCTestCase {
    private static let vectors: [String: String] = {
        let file = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appending(path: "protocol/vectors.txt")
        let lines = (try? String(contentsOf: file, encoding: .utf8))?.split(separator: "\n") ?? []
        return Dictionary(uniqueKeysWithValues: lines.compactMap { line in
            let parts = line.split(separator: "=")
            return parts.count == 2 ? (String(parts[0]), String(parts[1])) : nil
        })
    }()

    private func bytes(_ name: String) throws -> Data {
        let hex = Array(try XCTUnwrap(CoreTests.vectors[name]))
        return Data(stride(from: 0, to: hex.count, by: 2).map { UInt8(String(hex[$0...$0 + 1]), radix: 16)! })
    }

    func testPairingMatchesTheSharedVectors() throws {
        XCTAssertEqual(Pairing.commitment(pcNonce: try bytes("pcNonce")), try bytes("commitment"))
        XCTAssertEqual(
            Pairing.code(certificateHash: try bytes("certificateHash"), macNonce: try bytes("macNonce"), pcNonce: try bytes("pcNonce")),
            CoreTests.vectors["code"])
    }

    func testFramesMatchTheSharedVectors() throws {
        XCTAssertEqual(Frame.pair(.move, 16, -24).encoded(), try bytes("moveFrame"))
        XCTAssertEqual(Frame.enter(at: 0x8000).encoded(), try bytes("enterFrame"))
    }

    func testReaderHandlesFramesThatArriveInPieces() throws {
        var reader = FrameReader()
        let stream = try bytes("moveFrame") + bytes("enterFrame")
        var frames: [Frame] = []
        for byte in stream {
            reader.append(Data([byte]))
            while let frame = try reader.next() { frames.append(frame) }
        }
        XCTAssertEqual(frames, [Frame.pair(.move, 16, -24), Frame.enter(at: 0x8000)])
    }

    func testReaderRefusesOversizedFrames() {
        var reader = FrameReader()
        reader.append(Data([21, 0xff, 0xff]))
        XCTAssertThrowsError(try reader.next())
    }

    private let screen = CGRect(x: 0, y: 0, width: 1000, height: 600)

    func testOnlyMovingUpAtTheVeryEdgeCrosses() {
        var detector = EdgeDetector()
        let top = CGPoint(x: 500, y: 600)
        XCTAssertNil(detector.moved(to: CGPoint(x: 500, y: 590), deltaY: -30, screen: screen)) // in the menu bar
        XCTAssertNil(detector.moved(to: top, deltaY: 0, screen: screen)) // sideways along the edge
        XCTAssertNil(detector.moved(to: top, deltaY: 5, screen: screen))
        XCTAssertEqual(detector.moved(to: top, deltaY: -5, screen: screen), 32768)
    }

    func testMenuBarProtectionAsksForAPush() {
        var detector = EdgeDetector(protectsMenuBar: true)
        let top = CGPoint(x: 500, y: 600)
        XCTAssertNil(detector.moved(to: top, deltaY: -15, screen: screen))
        XCTAssertNil(detector.moved(to: CGPoint(x: 500, y: 590), deltaY: 10, screen: screen)) // starts over
        XCTAssertNil(detector.moved(to: top, deltaY: -15, screen: screen))
        XCTAssertEqual(detector.moved(to: top, deltaY: -15, screen: screen), 32768)
    }

    func testSettingsFromTheFirstVersionStillOpen() throws {
        let old = #"{"macID":"AAAAAAAAAAAAAAAAAAAAAA==","host":"pc","pairedPC":{"certificateHash":"AQ==","token":"Ag=="}}"#
        let settings = try JSONDecoder().decode(Settings.self, from: Data(old.utf8))
        XCTAssertEqual(settings.pairedPC?.token, Data([2])) // nobody has to pair again after an update
        XCTAssertFalse(settings.protectsMenuBar)
    }

    func testSmallMovementsAreNotLost() {
        var accumulator = DeltaAccumulator(scale: 1)
        XCTAssertNil(accumulator.add(0.4, 0))
        XCTAssertNil(accumulator.add(0.4, 0))
        let moved = accumulator.add(0.4, 0)
        XCTAssertEqual(moved?.0, 1)
        XCTAssertEqual(moved?.1, 0)
    }
}
