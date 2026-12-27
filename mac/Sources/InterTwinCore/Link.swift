import Foundation
import Network
import Security

/// What the Mac remembers about the paired PC.
public struct PairedPC: Codable, Equatable, Sendable {
    public let certificateHash: Data
    public let token: Data

    public init(certificateHash: Data, token: Data) {
        self.certificateHash = certificateHash
        self.token = token
    }
}

public enum LinkEvent: Sendable {
    /// Show this code. After the person confirms it, call `confirmCode()`.
    case code(String)
    case paired(PairedPC)
    case ready
    /// The PC's monitors. Comes right after `ready`, and again whenever they change.
    case screens([PCScreen])
    /// The mouse or keyboard of the PC did something that concerns the Mac.
    case input(PCInput)
    /// macOS asks the person whether this app may use the local network. The link waits for the answer.
    case needsLocalNetwork
    /// Windows wants a piece of an offered file.
    case read(ReadRequest)
    /// Windows doesn't need the files of this offer any more.
    case offerDone(UInt32)
    /// The person holds these files, and they come from Windows.
    case offered(RemoteOffer)
    /// Windows has nothing to offer after all.
    case offerCancelled
    /// Something was copied on Windows.
    case clip(Clip)
    case ended(String)
}

/// The encrypted connection to the PC. Use it from the main queue only; events arrive there too.
public final class Link {
    public static let defaultPort: UInt16 = 47800
    private static let pingInterval: TimeInterval = 2
    private static let silenceLimit: TimeInterval = 6
    private static let connectLimit: TimeInterval = 10
    private static let cipherSuites: [tls_ciphersuite_t] = [
        .AES_256_GCM_SHA384, .AES_128_GCM_SHA256, .CHACHA20_POLY1305_SHA256, // TLS 1.3
        .ECDHE_RSA_WITH_AES_256_GCM_SHA384, .ECDHE_RSA_WITH_AES_128_GCM_SHA256, .ECDHE_RSA_WITH_CHACHA20_POLY1305_SHA256,
    ]

    private let macID: Data
    private let known: PairedPC?
    private let onEvent: (LinkEvent) -> Void
    private let connection: NWConnection
    private let peer: PeerCertificate

    private var reader = FrameReader()
    private var clips = ClipExchange()
    private var collector = OfferCollector()
    private lazy var incoming = IncomingFiles { [weak self] frame in
        DispatchQueue.main.async { self?.send(frame) }
    }
    private var commitment: Data?
    private var macNonce: Data?
    private var isCodeShown = false
    private var isConfirmed = false
    private var isReady = false
    private var hasEnded = false
    private var isOpen = false
    private var isWaitingForPermission = false
    private var startedAt = Date()
    private var lastHeard = Date()
    private var pingSentAt: Date?
    /// How long the latest ping took to the PC and back, in seconds.
    public private(set) var roundTrip: TimeInterval?
    private var timer: Timer?

    public init(host: String, port: UInt16 = Link.defaultPort, macID: Data, known: PairedPC?,
                onEvent: @escaping (LinkEvent) -> Void) {
        precondition(macID.count == Pairing.macIDSize)
        self.macID = macID
        self.known = known
        self.onEvent = onEvent
        let peer = PeerCertificate(expected: known?.certificateHash)
        self.peer = peer

        let tls = NWProtocolTLS.Options()
        sec_protocol_options_set_min_tls_protocol_version(tls.securityProtocolOptions, .TLSv12)
        // Only methods that make a new key for each connection. A key that is stolen later can't decrypt
        // what was recorded before.
        for suite in Link.cipherSuites { sec_protocol_options_append_tls_ciphersuite(tls.securityProtocolOptions, suite) }
        // The certificate is self-signed, so macOS can't judge it. A known PC must show exactly the
        // certificate from pairing. For a new PC, the 6-digit code covers the certificate.
        sec_protocol_options_set_verify_block(tls.securityProtocolOptions, { _, trust, complete in
            complete(peer.accept(sec_trust_copy_ref(trust).takeRetainedValue()))
        }, .main)
        let tcp = NWProtocolTCP.Options()
        tcp.noDelay = true // small, frequent messages: send each one at once
        connection = NWConnection(
            host: NWEndpoint.Host(host),
            port: NWEndpoint.Port(rawValue: port)!,
            using: NWParameters(tls: tls, tcp: tcp)
        )
    }

    public func start() {
        startedAt = Date()
        connection.stateUpdateHandler = { [weak self] state in self?.stateChanged(state) }
        connection.start(queue: .main)
        let timer = Timer(timeInterval: Link.pingInterval, repeats: true) { [weak self] _ in self?.tick() }
        RunLoop.main.add(timer, forMode: .common) // also runs while a menu is open
        self.timer = timer
    }

    public func confirmCode() {
        guard isCodeShown, !isConfirmed else { return }
        isConfirmed = true
        send(Frame(.confirm))
    }

    public func ping() {
        if pingSentAt == nil { pingSentAt = Date() }
        send(Frame(.ping))
    }

    public func send(_ frame: Frame) {
        guard !hasEnded else { return }
        connection.send(content: frame.encoded(), completion: .contentProcessed { [weak self] error in
            if error != nil { self?.end("The connection was lost.") }
        })
    }

    /// While this is off, neither computer sends what was copied. It starts off.
    public var sharesClipboard: Bool {
        get { clips.isSharing }
        set {
            guard isReady, newValue != clips.isSharing else { return }
            clips.isSharing = newValue
            send(Frame(.clipSharing, Data([newValue ? 1 : 0])))
        }
    }

    public func offer(_ clip: Clip) {
        if let frame = clips.offer(clip) { send(frame) }
    }

    public func close() { end("Disconnected.") }

    private func end(_ reason: String) {
        guard !hasEnded else { return }
        hasEnded = true
        timer?.invalidate()
        connection.cancel()
        incoming.close()
        onEvent(.ended(reason))
    }

    private func tick() {
        if !isOpen {
            if !isWaitingForPermission, Date().timeIntervalSince(startedAt) > Link.connectLimit {
                end("No answer. Check the address, and that InterTwin is open on Windows.")
            }
        } else if Date().timeIntervalSince(lastHeard) > Link.silenceLimit {
            end("The PC stopped answering.")
        } else {
            ping()
        }
    }

    private func stateChanged(_ state: NWConnection.State) {
        switch state {
        case .ready:
            isOpen = true
            lastHeard = Date()
            sayHello()
            receive()
        case .waiting where connection.currentPath?.unsatisfiedReason == .localNetworkDenied:
            // macOS tries again by itself as soon as the person allows it.
            guard !isWaitingForPermission else { return }
            isWaitingForPermission = true
            onEvent(.needsLocalNetwork)
        case .preparing where isWaitingForPermission:
            isWaitingForPermission = false
            startedAt = Date()
        case .failed(let error), .waiting(let error):
            // "Waiting" would retry silently for a long time. A clear message is more useful.
            if peer.didMismatch {
                end("This PC shows a different certificate than the one you paired with. Pair again only if you know why.")
            } else {
                end("Can't connect: \(error.localizedDescription)")
            }
        default:
            break
        }
    }

    private func sayHello() {
        var payload = Data([Frame.protocolVersion, known == nil ? 0 : 1]) + macID
        if let known { payload += known.token }
        send(Frame(.hello, payload))
    }

    private func receive() {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] data, _, isComplete, error in
            guard let self, !self.hasEnded else { return }
            if let data, !data.isEmpty {
                self.lastHeard = Date()
                self.reader.append(data)
                do {
                    while !self.hasEnded, let frame = try self.reader.next() { try self.handle(frame) }
                } catch {
                    self.end("The PC sent something unexpected.")
                }
            }
            if isComplete || error != nil {
                self.end("The PC closed the connection.")
            } else if !self.hasEnded {
                self.receive()
            }
        }
    }

    private func handle(_ frame: Frame) throws {
        switch frame.type {
        case .ping:
            if let pingSentAt { roundTrip = Date().timeIntervalSince(pingSentAt) }
            pingSentAt = nil
        case .commit where known == nil && commitment == nil:
            commitment = try frame.expect(size: Pairing.secretSize).payload
            let nonce = Pairing.randomBytes(Pairing.secretSize)
            macNonce = nonce
            send(Frame(.nonce, nonce))
        case .reveal where !isCodeShown:
            let pcNonce = try frame.expect(size: Pairing.secretSize).payload
            guard let macNonce, let certificateHash = peer.hash, Pairing.commitment(pcNonce: pcNonce) == commitment else {
                throw ProtocolError.malformed("the nonce doesn't match its commitment")
            }
            isCodeShown = true
            onEvent(.code(Pairing.code(certificateHash: certificateHash, macNonce: macNonce, pcNonce: pcNonce)))
        case .token where isConfirmed && !isReady:
            let token = try frame.expect(size: Pairing.secretSize).payload
            guard let certificateHash = peer.hash else { throw ProtocolError.malformed("no certificate") }
            onEvent(.paired(PairedPC(certificateHash: certificateHash, token: token)))
        case .welcome where !isReady && (known != nil || isConfirmed):
            isReady = true
            onEvent(.ready)
        case .screens where isReady:
            onEvent(.screens(try PCScreen.list(from: frame)))
        case .read where isReady:
            onEvent(.read(try ReadRequest(frame)))
        case .offerDone where isReady:
            var reader = PayloadReader(try frame.expect(size: 4).payload)
            onEvent(.offerDone(try reader.uint32()))
        case .offerItem where isReady:
            try collector.add(frame)
        case .offerEnd where isReady:
            onEvent(.offered(try collector.complete(frame, files: incoming)))
        case .offerCancel where isReady:
            _ = try frame.expect(size: 4)
            onEvent(.offerCancelled)
        case .data where isReady, .readFailed where isReady:
            try incoming.receive(frame)
        case .clipOffer where isReady, .clipRead where isReady, .clipData where isReady:
            let (answer, clip) = try clips.handle(frame)
            if let answer { send(answer) }
            if let clip { onEvent(.clip(clip)) }
        case .reject:
            end(Link.explain(RejectReason(rawValue: try frame.expect(size: 1).payload[0])))
        default:
            if isReady, let input = try PCInput(frame) {
                onEvent(.input(input))
                return
            }
            throw ProtocolError.malformed("\(frame.type) is not allowed at this point")
        }
    }

    private static func explain(_ reason: RejectReason?) -> String {
        switch reason {
        case .version: return "The two apps have different versions. Update both."
        case .unknownMac: return "The PC no longer knows this Mac. Press \"Forget PC\" and pair again."
        case .pairingClosed: return "Click \"Pair a Mac\" on Windows first, then connect again."
        case .declined: return "Pairing was cancelled on Windows."
        case nil: return "The PC refused the connection."
        }
    }
}

/// Remembers which certificate the PC showed, and refuses a wrong one.
private final class PeerCertificate {
    private let expected: Data?
    private(set) var hash: Data?
    private(set) var didMismatch = false

    init(expected: Data?) { self.expected = expected }

    func accept(_ trust: SecTrust) -> Bool {
        guard let chain = SecTrustCopyCertificateChain(trust) as? [SecCertificate], let first = chain.first else { return false }
        let found = Pairing.hash(SecCertificateCopyData(first) as Data)
        hash = found
        didMismatch = expected != nil && expected != found
        return !didMismatch
    }
}
