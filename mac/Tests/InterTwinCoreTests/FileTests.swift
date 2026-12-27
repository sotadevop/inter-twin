import XCTest
@testable import InterTwinCore

final class FileTests: XCTestCase {
    private var folder = URL(fileURLWithPath: "/")

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder.appendingPathComponent("Trip/empty"), withIntermediateDirectories: true)
        try Data("hello".utf8).write(to: folder.appendingPathComponent("Trip/a\u{308}.txt"))
        try Data().write(to: folder.appendingPathComponent("Trip/.DS_Store"))
        try FileManager.default.createSymbolicLink(at: folder.appendingPathComponent("Trip/link"),
                                                   withDestinationURL: URL(fileURLWithPath: "/etc/passwd"))
    }

    override func tearDownWithError() throws { try FileManager.default.removeItem(at: folder) }

    func testListsFoldersWithoutLinks() throws {
        let items = try OfferedFiles([folder.appendingPathComponent("Trip")]).items
        XCTAssertEqual(items.map(\.path).sorted(), ["Trip", "Trip/empty", "Trip/\u{e4}.txt"])
        XCTAssertEqual(items.first { !$0.isFolder }?.size, 5)
        XCTAssertThrowsError(try OfferedFiles([folder], limit: 2))
    }

    func testOnlyDownloadsAreMarkedAsFromTheInternet() throws {
        XCTAssertTrue(Quarantine.isDownload(mark: "0083;5f000000;Safari;"))
        XCTAssertFalse(Quarantine.isDownload(mark: "0082;5f000000;TextEdit;"))
        XCTAssertTrue(Quarantine.isDownload(mark: "unknown"))

        let file = folder.appendingPathComponent("file.txt")
        try Data("x".utf8).write(to: file)
        XCTAssertEqual(try OfferedFiles([file]).frames(offer: 1)[0].payload[4], 0)
        let mark = "0083;5f000000;Safari;"
        XCTAssertEqual(setxattr(file.path, "com.apple.quarantine", mark, mark.utf8.count, 0, 0), 0)
        XCTAssertEqual(try OfferedFiles([file]).frames(offer: 1)[0].payload[4], 2)
    }

    func testAFileThatBecameALinkIsNotRead() throws {
        let file = folder.appendingPathComponent("swapped.txt")
        try Data("mine".utf8).write(to: file)
        let sender = FileSender()
        var expected = expectation(description: "offered")
        var last: FrameType?
        sender.send = { frame in
            last = frame.type
            if [.offerEnd, .data, .readFailed].contains(frame.type) { expected.fulfill() }
        }
        sender.drop(sender.offer([file]))
        wait(for: [expected], timeout: 5)
        try FileManager.default.removeItem(at: file)
        try FileManager.default.createSymbolicLink(at: file, withDestinationURL: URL(fileURLWithPath: "/etc/passwd"))
        expected = expectation(description: "answered")
        sender.read(try ReadRequest(Frame(.read, [9, 1, 0, 0, 0, 3].reduce(into: Data()) { $0 += Frame.bytes($1 as UInt32) })))
        wait(for: [expected], timeout: 5)
        XCTAssertEqual(last, .readFailed)
    }

    func testContentsAreOnlyReadableBetweenDropAndFinish() throws {
        let sender = FileSender()
        var sent: [Frame] = []
        var onSent: (() -> Void)?
        sender.send = { sent.append($0); onSent?() }
        func waitFor(_ type: FrameType) {
            let arrived = expectation(description: "\(type)")
            onSent = { if sent.last?.type == type { onSent = nil; arrived.fulfill() } }
            wait(for: [arrived], timeout: 5)
        }
        func request(item: UInt32 = 0) throws -> ReadRequest {
            try ReadRequest(Frame(.read, [9, 1, item, 0, 1, 3].reduce(into: Data()) { $0 += Frame.bytes($1 as UInt32) }))
        }

        let id = sender.offer([folder.appendingPathComponent("Trip/a\u{308}.txt")])
        waitFor(.offerEnd)
        sender.read(try request())
        XCTAssertEqual(sent.last?.type, .readFailed) // not dropped yet

        sender.drop(id)
        sender.read(try request())
        waitFor(.data)
        XCTAssertEqual(sent.last?.payload, Frame.bytes(UInt32(9)) + Data("ell".utf8))
        sender.read(try request(item: 1))
        XCTAssertEqual(sent.last?.type, .readFailed) // not in the list

        sender.finish(id)
        sender.read(try request())
        XCTAssertEqual(sent.last?.type, .readFailed)
    }
}
