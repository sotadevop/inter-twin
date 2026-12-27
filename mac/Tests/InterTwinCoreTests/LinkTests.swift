import XCTest
@testable import InterTwinCore

/// Connects to the real server code from the Windows app, started by the CI as windows/Loopback.
/// Skipped when that server isn't running.
final class LinkTests: XCTestCase {
    private func port() throws -> UInt16 {
        guard let text = ProcessInfo.processInfo.environment["INTERTWIN_TEST_PORT"], let port = UInt16(text) else {
            throw XCTSkip("needs windows/Loopback")
        }
        return port
    }

    func testPairsReconnectsAndControls() throws {
        let macID = Pairing.randomBytes(Pairing.macIDSize)
        let known = try pair(macID)

        let answered = expectation(description: "the PC got the position and the text")
        var seen: [String] = []
        var inputs: [PCInput] = []
        var second: Link?
        second = Link(host: "127.0.0.1", port: try port(), macID: macID, known: known) { event in
            if case .input(let input) = event {
                inputs.append(input)
                if inputs.count == 3 { second?.send(.release(PCPosition(screen: 0, x: 7, y: 8))) }
            }
            guard case .screens(let screens) = event else { return }
            seen.append(screens[0].label)
            if seen.count == 1 { // the first list comes by itself
                XCTAssertEqual(screens[0].size, CGSize(width: 1280, height: 720))
                second?.send(Frame(.enter))
                second?.send(.point(PCPosition(screen: 0, x: 100, y: 65535)))
            } else if screens[0].label == "point 0 100 65535" {
                second?.send(.text("\u{20AC}"))
            } else if screens[0].label == "text \u{20AC}" {
                second?.send(Frame(.capture))
            } else if screens[0].label == "released 0 7 8" {
                second?.send(.key(0x15, extended: false, down: true, plain: 0x7A, typed: 0x5A))
            } else if screens[0].label == "key 21 z Z" {
                answered.fulfill()
            }
        }
        second?.start()
        wait(for: [answered], timeout: 15)
        XCTAssertEqual(inputs, [.move(CGVector(dx: 10, dy: -2)), .button(0, down: true), .key(0x1E, extended: false, down: true, plain: 0x71, typed: 0x71)])
        second?.close()
    }

    func testFilesArriveCompletely() throws {
        let macID = Pairing.randomBytes(Pairing.macIDSize)
        let known = try pair(macID)
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("Trip-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let large = Data((0..<1_000_001).map { UInt8(truncatingIfNeeded: $0 &* 7) })
        try large.write(to: folder.appendingPathComponent("large.bin"))
        try Data().write(to: folder.appendingPathComponent("nothing.txt"))

        func checksum(_ data: Data) -> String { Pairing.hash(data).prefix(4).map { String(format: "%02X", $0) }.joined() }
        func result(_ name: String, _ contents: Data) -> String { "\(name) \(contents.count) \(checksum(contents))" }
        let top = folder.lastPathComponent
        let list = [top, result("\(top)\\large.bin", large), result("\(top)\\nothing.txt", Data())].joined(separator: ";")
        let expected = "files " + checksum(Data(list.utf8))

        let arrived = expectation(description: "the PC read everything and is done")
        arrived.expectedFulfillmentCount = 2
        let files = FileSender()
        files.onProblem = { XCTFail($0) }
        var link: Link?
        files.send = { link?.send($0) }
        link = Link(host: "127.0.0.1", port: try port(), macID: macID, known: known) { event in
            switch event {
            case .ready: files.drop(files.offer([folder]))
            case .read(let request): files.read(request)
            case .offerDone(let offer):
                files.finish(offer)
                arrived.fulfill()
            case .screens(let screens) where screens[0].label == expected: arrived.fulfill()
            default: break
            }
        }
        link?.start()
        wait(for: [arrived], timeout: 15)
        link?.close()
    }

    func testFilesArriveFromWindows() throws {
        let macID = Pairing.randomBytes(Pairing.macIDSize)
        let known = try pair(macID)
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("FromPC-\(UUID().uuidString)")
        let source = folder.appendingPathComponent("Trip"), copy = folder.appendingPathComponent("Copy")
        try FileManager.default.createDirectory(at: source, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let large = Data((0..<1_000_001).map { UInt8(truncatingIfNeeded: $0 &* 7) })
        try large.write(to: source.appendingPathComponent("large.bin"))

        let written = expectation(description: "everything is copied")
        var link: Link?
        link = Link(host: "127.0.0.1", port: try port(), macID: macID, known: known) { event in
            switch event {
            case .ready: link?.send(.text("drag " + source.path))
            case .offered(let offer):
                DispatchQueue.global().async {
                    do { try offer.write(offer.top[0], to: copy) } catch { XCTFail("\(error)") }
                    offer.finish()
                    written.fulfill()
                }
            default: break
            }
        }
        link?.start()
        wait(for: [written], timeout: 15)
        link?.close()
        XCTAssertEqual(try Data(contentsOf: copy.appendingPathComponent("large.bin")), large)
    }

    func testCopiedThingsGoBothWays() throws {
        let macID = Pairing.randomBytes(Pairing.macIDSize)
        let known = try pair(macID)
        let picture = Clip(.png, Data((0..<1_000_001).map { UInt8(truncatingIfNeeded: $0 &* 7) }))
        let returned = expectation(description: "the PC sent the same thing back")
        var link: Link?
        link = Link(host: "127.0.0.1", port: try port(), macID: macID, known: known) { event in
            switch event {
            case .ready:
                link?.sharesClipboard = true
                link?.offer(picture)
            case .clip(let clip):
                XCTAssertEqual(clip, picture)
                returned.fulfill()
            default: break
            }
        }
        link?.start()
        wait(for: [returned], timeout: 15)
        link?.close()
    }

    private func pair(_ macID: Data) throws -> PairedPC {
        var saved: PairedPC?
        let ready = expectation(description: "paired and ready")
        var link: Link?
        link = Link(host: "127.0.0.1", port: try port(), macID: macID, known: nil) { event in
            switch event {
            case .code: link?.confirmCode()
            case .paired(let pc): saved = pc
            case .ready: ready.fulfill()
            default: break
            }
        }
        link?.start()
        wait(for: [ready], timeout: 15)
        link?.close()
        return try XCTUnwrap(saved)
    }

    func testRefusesAPCWithAnotherCertificate() throws {
        let known = PairedPC(certificateHash: Data(repeating: 1, count: 32), token: Data(repeating: 2, count: 32))
        let ended = expectation(description: "refused")
        let link = Link(host: "127.0.0.1", port: try port(), macID: Pairing.randomBytes(16), known: known) { event in
            if case .ended(let reason) = event {
                XCTAssertTrue(reason.contains("different certificate"), reason)
                ended.fulfill()
            }
        }
        link.start()
        wait(for: [ended], timeout: 15)
    }
}
