import XCTest
@testable import InterTwinCore

final class ClipTests: XCTestCase {
    private var mac = ClipExchange(), pc = ClipExchange()

    override func setUp() {
        mac.isSharing = true
        pc.isSharing = true
    }

    private func run(_ first: Frame?) throws -> Clip? {
        var next = first
        while let frame = next {
            let (question, clip) = try pc.handle(frame)
            if let clip { return clip }
            next = try question.flatMap { try mac.handle($0).answer }
        }
        return nil
    }

    func testLargePicturesArriveInPieces() throws {
        let picture = Clip(.png, Data((0..<200_001).map { UInt8(truncatingIfNeeded: $0 &* 7) }))
        XCTAssertEqual(try run(mac.offer(picture)), picture)
    }

    func testANewerCopyReplacesAnUnfinishedOne() throws {
        let question = try pc.handle(XCTUnwrap(mac.offer(Clip(.text, Data(count: 150_000))))).answer
        let newer = mac.offer(Clip(.text, Data([65])))
        XCTAssertNil(try mac.handle(XCTUnwrap(question)).answer)
        XCTAssertEqual(try run(newer), Clip(.text, Data([65])))
    }

    func testNothingMovesWhileSharingIsOff() throws {
        let offer = try XCTUnwrap(mac.offer(Clip(.text, Data([65]))))
        let question = try XCTUnwrap(pc.handle(offer).answer)
        pc.isSharing = false
        XCTAssertNil(try pc.handle(offer).answer)
        mac.isSharing = false
        XCTAssertNil(try mac.handle(question).answer)
        XCTAssertNil(mac.offer(Clip(.text, Data([65]))))
    }

    func testRefusesTooMuch() throws {
        XCTAssertThrowsError(try pc.handle(Frame(.clipOffer, Data([0, 0, 0, 1, 0, 0x7F, 0, 0, 0]))))
        XCTAssertThrowsError(try pc.handle(Frame(.clipOffer, Data([0, 0, 0, 1, 9, 0, 0, 0, 1]))))
        _ = try pc.handle(Frame(.clipOffer, Data([0, 0, 0, 1, 0, 0, 0, 0, 1])))
        XCTAssertThrowsError(try pc.handle(Frame(.clipData, Data([0, 0, 0, 1, 65, 66]))))
        XCTAssertNil(mac.offer(Clip(.text, Data(count: Clip.limit(.text) + 1))))
    }
}
