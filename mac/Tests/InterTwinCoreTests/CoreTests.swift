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
        XCTAssertEqual(Frame.scroll(16, -24).encoded(), try bytes("scrollFrame"))
        XCTAssertEqual(Frame.point(PCPosition(screen: 1, x: 0x8000, y: 0xffff)).encoded(), try bytes("pointFrame"))
        XCTAssertEqual(Frame.text("@\u{20AC}").encoded(), try bytes("textFrame"))
    }

    func testReadsTheSharedScreenList() throws {
        var reader = FrameReader()
        reader.append(try bytes("screensFrame"))
        let screens = try PCScreen.list(from: try XCTUnwrap(reader.next()))
        XCTAssertEqual(screens.map(\.label), ["Main", "Side"])
        XCTAssertEqual(screens[1].origin, CGPoint(x: -1920, y: 100))
        XCTAssertEqual(screens[0].size.height, 1600 / 1.5, accuracy: 0.01)
        XCTAssertThrowsError(try PCScreen.list(from: Frame(.screens, Data([3, 0, 0]))))
    }

    func testReaderHandlesFramesThatArriveInPieces() throws {
        var reader = FrameReader()
        let stream = try bytes("scrollFrame") + bytes("pointFrame")
        var frames: [Frame] = []
        for byte in stream {
            reader.append(Data([byte]))
            while let frame = try reader.next() { frames.append(frame) }
        }
        XCTAssertEqual(frames, [Frame.scroll(16, -24), Frame.point(PCPosition(screen: 1, x: 0x8000, y: 0xffff))])
    }

    func testSettingsFromTheFirstVersionStillOpen() throws {
        let old = #"{"macID":"AAAAAAAAAAAAAAAAAAAAAA==","host":"pc","pairedPC":{"certificateHash":"AQ==","token":"Ag=="}}"#
        let settings = try JSONDecoder().decode(Settings.self, from: Data(old.utf8))
        XCTAssertEqual(settings.oldPairing?.token, Data([2])) // nobody has to pair again after an update
        XCTAssertTrue(settings.isPaired)
        XCTAssertFalse(settings.sharesClipboard)
        XCTAssertFalse(settings.protectsMenuBar)
        XCTAssertEqual(settings.places, [:])
    }

    func testTheOldPairingLeavesTheFile() throws {
        let old = #"{"macID":"AAAAAAAAAAAAAAAAAAAAAA==","host":"pc","pairedPC":{"certificateHash":"AQ==","token":"Ag=="}}"#
        var settings = try JSONDecoder().decode(Settings.self, from: Data(old.utf8))
        settings.forgetOldPairing()
        let saved = try JSONEncoder().encode(settings)
        XCTAssertFalse(String(decoding: saved, as: UTF8.self).contains("token"))
        XCTAssertTrue(try JSONDecoder().decode(Settings.self, from: saved).isPaired)
    }

    func testTheKeychainKeepsThePairing() throws {
        let store = PairingStore(service: "InterTwin test \(UUID().uuidString)")
        defer { try? store.forget() }
        XCTAssertNil(try store.load())
        for token in [Data([1]), Data([2])] {
            try store.save(PairedPC(certificateHash: Data([9]), token: token))
            XCTAssertEqual(try store.load()?.token, token)
        }
        try store.forget()
        XCTAssertNil(try store.load())
    }

    func testSmallMovementsAreNotLost() {
        var accumulator = DeltaAccumulator()
        XCTAssertNil(accumulator.add(0.4, 0))
        XCTAssertNil(accumulator.add(0.4, 0))
        let moved = accumulator.add(0.4, 0)
        XCTAssertEqual(moved?.0, 1)
        XCTAssertEqual(moved?.1, 0)
    }
}
