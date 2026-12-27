import AppKit
import InterTwinCore

final class AppDelegate: NSObject, NSApplicationDelegate {
    private let storage = Storage()
    private let capture = PointerCapture()
    private var settings = Settings()
    private var window: MainWindow?
    private var link: Link?
    private var activity: NSObjectProtocol?
    private var interruptSignal: DispatchSourceSignal?

    private var isPaired: Bool { settings.pairedPC != nil }

    func applicationDidFinishLaunching(_ notification: Notification) {
        quitCleanlyOnControlC()
        do {
            settings = try storage.load()
        } catch {
            NSAlert(error: error).runModal()
            NSApp.terminate(nil)
            return
        }

        let window = MainWindow(host: settings.host, isPaired: isPaired, protectsMenuBar: settings.protectsMenuBar)
        window.onConnect = { [weak self] host in self?.connect(to: host) }
        window.onDisconnect = { [weak self] in self?.link?.close() }
        window.onConfirm = { [weak self] in
            guard let self else { return }
            self.link?.confirmCode()
            self.window?.show(.connecting, "Confirmed here. Now confirm on Windows too.", isPaired: self.isPaired)
        }
        window.onForget = { [weak self] in
            guard let self else { return }
            self.settings.pairedPC = nil
            self.save()
            self.window?.show(.idle, "Forgotten. Click \"Pair a Mac\" on Windows, then Connect here.", isPaired: false)
        }
        window.onProtectMenuBar = { [weak self] isOn in
            guard let self else { return }
            self.settings.protectsMenuBar = isOn
            self.capture.protectsMenuBar = isOn
            self.save()
        }
        capture.protectsMenuBar = settings.protectsMenuBar
        self.window = window
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)

        capture.send = { [weak self] frame in self?.link?.send(frame) }
        capture.ping = { [weak self] in self?.link?.ping() }
        capture.timer.roundTrip = { [weak self] in self?.link?.roundTrip }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    func applicationWillTerminate(_ notification: Notification) {
        link?.close()
        capture.disable()
    }

    private func connect(to host: String) {
        settings.host = host
        save()
        window?.show(.connecting, "Connecting...", isPaired: isPaired)
        let link = Link(host: host, macID: settings.macID, known: settings.pairedPC) { [weak self] event in
            self?.handle(event)
        }
        self.link = link
        link.start()
    }

    private func handle(_ event: LinkEvent) {
        switch event {
        case .code(let code):
            window?.show(.asking, "Does Windows show the same code?", code: code, isPaired: isPaired)
        case .paired(let pc):
            settings.pairedPC = pc
            save()
        case .ready:
            // Keeps macOS from slowing the app down while its window is in the background.
            activity = ProcessInfo.processInfo.beginActivity(
                options: [.userInitiatedAllowingIdleSystemSleep, .latencyCritical], reason: "Steering the PC")
            capture.enable()
            window?.show(.connected, "Connected. Move the pointer over the top edge to go to Windows.", isPaired: true)
        case .leave(let position):
            capture.returnToMac(at: position)
        case .ended(let reason):
            capture.disable() // first of all, give the pointer back
            if let activity { ProcessInfo.processInfo.endActivity(activity) }
            activity = nil
            link = nil
            window?.show(.idle, reason, isPaired: isPaired)
        }
    }

    private func save() {
        do {
            try storage.save(settings)
        } catch {
            NSAlert(error: error).runModal()
        }
    }

    /// Control-C in Terminal would otherwise end the app without giving the pointer back.
    private func quitCleanlyOnControlC() {
        signal(SIGINT, SIG_IGN)
        let source = DispatchSource.makeSignalSource(signal: SIGINT, queue: .main)
        source.setEventHandler { NSApp.terminate(nil) }
        source.resume()
        interruptSignal = source
    }
}
