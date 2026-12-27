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
