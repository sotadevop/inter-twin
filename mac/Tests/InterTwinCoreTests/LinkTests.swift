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
        var saved: PairedPC?

        let firstReady = expectation(description: "paired and ready")
        var first: Link?
        first = Link(host: "127.0.0.1", port: try port(), macID: macID, known: nil) { event in
            switch event {
            case .code: first?.confirmCode()
            case .paired(let pc): saved = pc
            case .ready: firstReady.fulfill()
            default: break
            }
        }
        first?.start()
        wait(for: [firstReady], timeout: 15)
        first?.close()

        let known = try XCTUnwrap(saved)
        let answered = expectation(description: "the PC got the position and the text")
        var seen: [String] = []
        var second: Link?
        second = Link(host: "127.0.0.1", port: try port(), macID: macID, known: known) { event in
            guard case .screens(let screens) = event else { return }
            seen.append(screens[0].label)
            if seen.count == 1 { // the first list comes by itself
                XCTAssertEqual(screens[0].size, CGSize(width: 1280, height: 720))
                second?.send(Frame(.enter))
                second?.send(.point(screen: 0, x: 100, y: 65535))
            } else if screens[0].label == "point 0 100 65535" {
                second?.send(.text("\u{20AC}"))
            } else if screens[0].label == "text \u{20AC}" {
                answered.fulfill()
            }
        }
        second?.start()
        wait(for: [answered], timeout: 15)
        second?.close()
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
