import XCTest
@testable import InterTwinCore

final class IncomingTests: XCTestCase {
    private var folder = URL(fileURLWithPath: "/")
    private let large = Data((0..<1_000_001).map { UInt8(truncatingIfNeeded: $0 &* 7) })

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
    }

    override func tearDown() { try? FileManager.default.removeItem(at: folder) }

    /// Plays the PC: answers every question from a list of contents.
    private func offer(_ list: [(path: String, contents: Data?)], size: Int? = nil) throws -> RemoteOffer {
        var files: IncomingFiles?
        files = IncomingFiles { frame in
            guard frame.type == .read, let request = try? ReadRequest(frame) else { return }
            let contents = list[request.item].contents ?? Data(), start = min(Int(request.offset), contents.count)
            let piece = contents[start..<min(start + request.length, contents.count)]
            DispatchQueue.global().async { try? files?.receive(Frame(.data, Frame.bytes(request.number) + piece)) }
        }
        var collector = OfferCollector()
        for (path, contents) in list {
            try collector.add(Frame(.offerItem, Frame.bytes(UInt32(7)) + Data([contents == nil ? 1 : 0]) + Frame.bytes(UInt32(0))
                + Frame.bytes(UInt32(size ?? contents?.count ?? 0)) + Data(path.utf8)))
        }
        return try collector.complete(Frame(.offerEnd, Frame.bytes(UInt32(7)) + Frame.bytes(UInt32(list.count))), files: XCTUnwrap(files))
    }

    func testFoldersArriveCompletelyAndMarked() throws {
        let offer = try offer([("Trip", nil), ("Trip/large.app", large), ("Trip/empty", nil), ("note.txt", Data("hi".utf8))])
        XCTAssertEqual(offer.top.map(\.name), ["Trip", "note.txt"])
        let place = folder.appendingPathComponent("Trip")
        try offer.write(offer.top[0], to: place)
        let file = place.appendingPathComponent("large.app")
        XCTAssertEqual(try Data(contentsOf: file), large)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: place.path).sorted(), ["empty", "large.app"])
        XCTAssertFalse(FileManager.default.isExecutableFile(atPath: file.path))
        XCTAssertNotNil(try file.resourceValues(forKeys: [.quarantinePropertiesKey]).quarantineProperties)
        XCTAssertNotNil(try place.resourceValues(forKeys: [.quarantinePropertiesKey]).quarantineProperties)
    }

    func testNeverReplacesAnything() throws {
        let offer = try offer([("note.txt", Data("new".utf8))])
        let place = folder.appendingPathComponent("note.txt")
        try Data("old".utf8).write(to: place)
        XCTAssertThrowsError(try offer.write(offer.top[0], to: place))
        XCTAssertEqual(try Data(contentsOf: place), Data("old".utf8))

        let link = folder.appendingPathComponent("link"), target = folder.appendingPathComponent("target")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: target)
        XCTAssertThrowsError(try offer.write(offer.top[0], to: link))
        XCTAssertFalse(FileManager.default.fileExists(atPath: target.path))
    }

    func testLeavesNothingBehindIfAFileChanges() throws {
        let offer = try offer([("Trip", nil), ("Trip/a.txt", Data("short".utf8))], size: 100)
        let place = folder.appendingPathComponent("Trip")
        XCTAssertThrowsError(try offer.write(offer.top[0], to: place))
        XCTAssertFalse(FileManager.default.fileExists(atPath: place.path))
    }

    func testDangerousNamesAreLeftOut() throws {
        let names = ["../a", "/etc/a", "a/../../b", "..", ".", "", "a//b", "a\u{0}b", "missing/a", String(repeating: "x", count: 256)]
        let offer = try offer(names.map { ($0, Data()) } + [("fine.txt", Data())])
        XCTAssertEqual(offer.items.map(\.path), [["fine.txt"]])
        XCTAssertEqual(offer.skipped, names.count)
    }

    func testAnIncompleteListIsRefused() throws {
        var collector = OfferCollector()
        try collector.add(Frame(.offerItem, Frame.bytes(UInt32(7)) + Data([0]) + Frame.bytes(UInt32(0)) + Frame.bytes(UInt32(0)) + Data("a".utf8)))
        XCTAssertThrowsError(try collector.complete(Frame(.offerEnd, Frame.bytes(UInt32(7)) + Frame.bytes(UInt32(2))), files: IncomingFiles { _ in }))
    }

    func testAskingAfterTheEndFailsAtOnce() {
        let files = IncomingFiles { _ in }
        let piece = files.ask(offer: 1, item: 0, offset: 0, length: 5)
        files.close()
        XCTAssertThrowsError(try piece.wait())
        XCTAssertThrowsError(try files.ask(offer: 1, item: 0, offset: 0, length: 5).wait())
    }
}
