import AppKit
@testable import InterTwinCore

enum ControlPermission { enum Status { case granted }; static var status: Status { .granted } }
setvbuf(stdout, nil, _IONBF, 0)
print("trusted", AXIsProcessTrusted(), "screens", NSScreen.screens.map(\.frame))
let app = NSApplication.shared
app.setActivationPolicy(.accessory)
let size = NSScreen.screens[0].frame.size
let mac = DeskScreen(id: "mac", label: "Mac", owner: .mac, frame: CGRect(origin: .zero, size: size))
let layout = DeskLayout(mac: [mac], pc: [PCScreen(id: "pc", label: "PC", origin: .zero, size: CGSize(width: 1000, height: size.height))], places: ["pc": CGPoint(x: size.width, y: 0)])
print(layout.screens.map(\.frame))
let desktop = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Desktop")
func list() -> [String] { ((try? FileManager.default.contentsOfDirectory(atPath: desktop.path)) ?? []).sorted() }
print("desktop before", list())
let contents = Data(repeating: 65, count: 200_000)
var finished: [UInt32] = []
var files: IncomingFiles!
files = IncomingFiles { frame in
    if frame.type == .offerDone { print("offerDone"); return }
    guard let r = try? ReadRequest(frame) else { return }
    DispatchQueue.global().async { try? files.receive(Frame(.data, Frame.bytes(r.number) + contents[Int(r.offset)..<Int(r.offset) + r.length])) }
}
func offer(_ id: UInt32, _ name: String) -> RemoteOffer {
    var c = OfferCollector()
    func add(_ path: String, _ folder: Bool) { try! c.add(Frame(.offerItem, Frame.bytes(id) + Data([folder ? 1 : 0]) + Frame.bytes(UInt32(0)) + Frame.bytes(UInt32(folder ? 0 : 200_000)) + Data(path.utf8))) }
    add("\(name).txt", false); add("\(name) folder", true); add("\(name) folder/inside.txt", false)
    return try! c.complete(Frame(.offerEnd, Frame.bytes(id) + Frame.bytes(UInt32(3))), files: files)
}
let guest = GuestControl()
guest.layout = layout
guest.makeRoom = { true }
guest.send = { print("sent", $0.type) }
guest.onProblem = { print("problem", $0) }
func shot(_ n: String) { let p = Process(); p.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture"); p.arguments = ["-x", "-C", "/tmp/shot-\(n).png"]; try? p.run(); p.waitUntilExit() }
func wait(_ t: TimeInterval) { Thread.sleep(forTimeInterval: t) }
func main(_ f: @escaping () -> Void) { DispatchQueue.main.sync(execute: f) }
func round(_ id: UInt32, _ name: String, cancel: Bool) {
    print("--", name)
    main { guest.handle(.edge(PCPosition(screen: 0, x: 0, y: 30000), CGVector(dx: -20, dy: 0), withFiles: true))
    guest.receive(offer(id, name)) }
    wait(0.5)
    print("button", NSEvent.pressedMouseButtons, "pointer", NSEvent.mouseLocation)
    for _ in 0..<30 { main { guest.handle(.move(CGVector(dx: -size.width / 60, dy: 0))) }; wait(0.02) }
    wait(0.5)
    shot(name)
    main { if cancel { guest.stop() } else { guest.handle(.button(0, down: false)) } }
    wait(4)
    print("desktop", list(), "button", NSEvent.pressedMouseButtons)
    main { guest.stop() }
}
DispatchQueue.global().async {
    wait(1)
    round(1, "first", cancel: false)
    round(2, "cancelled", cancel: true)
    print("-- quick")
    main {
        guest.handle(.edge(PCPosition(screen: 0, x: 0, y: 30000), CGVector(dx: -20, dy: 0), withFiles: true))
        guest.receive(offer(4, "quick"))
        guest.handle(.button(0, down: false))
    }
    wait(3)
    print("desktop", list(), "button", NSEvent.pressedMouseButtons)
    main { guest.stop() }
    for f in ["first.txt", "first folder/inside.txt"] {
        let u = desktop.appendingPathComponent(f)
        print(f, (try? Data(contentsOf: u)) == contents, (try? u.resourceValues(forKeys: [.quarantinePropertiesKey]).quarantineProperties?.count) as Any)
    }
    exit(0)
}
app.run()
