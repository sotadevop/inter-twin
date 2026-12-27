import AppKit
import InterTwinCore

final class AppDelegate: NSObject, NSApplicationDelegate {
    private let storage = Storage()
    private let files = FileSender()
    private lazy var capture = PointerCapture(files: files)
    private var settings = Settings()
    private var window: MainWindow?
    private var link: Link?
    private var activity: NSObjectProtocol?
    private var pcScreens: [PCScreen] = []
    private var screenObserver: NSObjectProtocol?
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
        window.desk.onChange = { [weak self] layout in self?.arranged(layout) }
        capture.protectsMenuBar = settings.protectsMenuBar
        screenObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
        ) { [weak self] _ in self?.updateLayout() }
        self.window = window
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)

        capture.send = { [weak self] frame in self?.link?.send(frame) }
        files.send = { [weak self] frame in self?.link?.send(frame) }
        files.onProblem = { [weak self] text in
            guard let self, self.link != nil else { return }
            self.window?.show(.connected, text, isPaired: true)
        }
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
            window?.show(.connected, "Connected. Move the pointer over an edge to go to Windows.", isPaired: true)
        case .screens(let screens):
            pcScreens = screens
            updateLayout()
        case .read(let request):
            files.read(request)
        case .offerDone(let offer):
            files.finish(offer)
        case .ended(let reason):
            capture.disable() // first of all, give the pointer back
            files.finishAll()
            if let activity { ProcessInfo.processInfo.endActivity(activity) }
            activity = nil
            link = nil
            pcScreens = []
            updateLayout()
            window?.show(.idle, reason, isPaired: isPaired)
        }
    }

    /// Runs whenever a screen of either computer appears, disappears or changes.
    private func updateLayout() {
        let layout = DeskLayout(mac: Desk.macScreens(), pc: pcScreens, places: settings.places)
        capture.layout = layout
        window?.show(pcScreens.isEmpty ? nil : layout)
    }

    private func arranged(_ layout: DeskLayout) {
        capture.layout = layout
        settings.places.merge(layout.places) { _, new in new } // keeps places of monitors that are unplugged now
        save()
        window?.show(layout)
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
