import Foundation

/// Asks the PC for the contents of files, and hands out the answers. Works from any thread.
final class IncomingFiles: @unchecked Sendable { // everything that changes is behind the lock
    enum Problem: LocalizedError {
        case disconnected, unreadable, changed

        var errorDescription: String? {
            switch self {
            case .disconnected: return "The connection to the PC is gone."
            case .unreadable: return "The PC can't read this file."
            case .changed: return "The file changed on the PC while it was copied."
            }
        }
    }

    /// The answer to one request.
    final class Piece: @unchecked Sendable { // the semaphore passes the result on
        fileprivate let length: Int
        private var result: Result<Data, Problem> = .failure(.disconnected)
        private let isThere = DispatchSemaphore(value: 0)

        fileprivate init(length: Int) { self.length = length }

        fileprivate func answer(_ result: Result<Data, Problem>) {
            self.result = result
            isThere.signal()
        }

        /// Call it once, and never on the main thread.
        func wait() throws -> Data {
            isThere.wait()
            return try result.get()
        }
    }

    private let send: @Sendable (Frame) -> Void
    private let lock = NSLock()
    private var waiting: [UInt32: Piece] = [:]
    private var lastRequest: UInt32 = 0
    private var isClosed = false

    init(send: @escaping @Sendable (Frame) -> Void) { self.send = send }

    func ask(offer: UInt32, item: Int, offset: UInt64, length: Int) -> Piece {
        let piece = Piece(length: length)
        let request: UInt32? = lock.withLock {
            guard !isClosed else { return nil }
            lastRequest &+= 1
            waiting[lastRequest] = piece
            return lastRequest
        }
        guard let request else {
            piece.answer(.failure(.disconnected))
            return piece
        }
        send(Frame(.read, Frame.bytes(request) + Frame.bytes(offer) + Frame.bytes(UInt32(item))
            + Frame.bytes(UInt32(offset >> 32)) + Frame.bytes(UInt32(offset & 0xffff_ffff)) + Frame.bytes(UInt32(length))))
        return piece
    }

    /// The PC won't be asked for these files any more.
    func finish(offer: UInt32) { send(Frame(.offerDone, Frame.bytes(offer))) }

    func receive(_ frame: Frame) throws {
        var reader = PayloadReader(frame.payload)
        guard let piece = take(try reader.uint32()) else { return }
        guard frame.type == .data else { return piece.answer(.failure(.unreadable)) }
        let contents = Data(frame.payload.dropFirst(4))
        piece.answer(contents.count == piece.length ? .success(contents) : .failure(.changed))
    }

    /// Without this, Finder would wait forever for a PC that is gone.
    func close() {
        let open = lock.withLock {
            isClosed = true
            defer { waiting = [:] }
            return Array(waiting.values)
        }
        open.forEach { $0.answer(.failure(.disconnected)) }
    }

    private func take(_ request: UInt32) -> Piece? { lock.withLock { waiting.removeValue(forKey: request) } }
}
