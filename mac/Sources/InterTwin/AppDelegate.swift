import AppKit
import InterTwinCore

final class AppDelegate: NSObject, NSApplicationDelegate {
    private let storage = Storage()
    private let files = FileSender()
    private lazy var capture = PointerCapture(files: files)
    private let guest = GuestControl()
    private let clipboard = SharedClipboard()
    private let pairing = PairingStore()
    private var settings = Settings()
    private var window: MainWindow?
    private var link: Link?
    private var activity: NSObjectProtocol?
    private var pcScreens: [PCScreen] = []
    private var screenObserver: NSObjectProtocol?
    private var interruptSignal: DispatchSourceSignal?

    private var isPaired: Bool { settings.isPaired }

    func applicationDidFinishLaunching(_ notification: Notification) {
        quitCleanlyOnControlC()
        do {
            settings = try storage.load()
        } catch {
            NSAlert(error: error).runModal()
            NSApp.terminate(nil)
            return
        }

        let window = MainWindow(host: settings.host, isPaired: isPaired, protectsMenuBar: settings.protectsMenuBar,
                                sharesClipboard: settings.sharesClipboard)
        window.onConnect = { [weak self] host in self?.connect(to: host) }
        window.onDisconnect = { [weak self] in self?.link?.close() }
        window.onConfirm = { [weak self] in
            guard let self else { return }
            self.link?.confirmCode()
            self.window?.show(.connecting, "Confirmed here. Now confirm on Windows too.", isPaired: self.isPaired)
        }
        window.onForget = { [weak self] in
            guard let self else { return }
            do {
                try self.pairing.forget()
            } catch {
                NSAlert(error: error).runModal()
                return
            }
            self.settings.isPaired = false
            self.settings.forgetOldPairing()
            self.save()
            self.window?.show(.idle, "Forgotten. Click \"Pair a Mac\" on Windows, then Connect here.", isPaired: false)
        }
        window.onProtectMenuBar = { [weak self] isOn in
            guard let self else { return }
            self.settings.protectsMenuBar = isOn
            self.capture.protectsMenuBar = isOn
            self.guest.protectsMenuBar = isOn
            self.save()
        }
        window.onShareClipboard = { [weak self] isOn in
            guard let self else { return }
            self.settings.sharesClipboard = isOn
            self.save()
            self.clipboard.isOn = isOn
            self.link?.sharesClipboard = isOn
            if isOn, !SharedClipboard.mayRead { SharedClipboard.requestPermission() }
        }
        window.desk.onChange = { [weak self] layout in self?.arranged(layout) }
        window.onAllowControl = { ControlPermission.request() }
        capture.protectsMenuBar = settings.protectsMenuBar
        guest.protectsMenuBar = settings.protectsMenuBar
        screenObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
        ) { [weak self] _ in self?.updateLayout() }
        self.window = window
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)

        capture.send = { [weak self] frame in self?.link?.send(frame) }
        capture.willCross = { [weak self] position in self?.guest.giveBack(at: position) }
        capture.didArrive = { [weak self] in self?.clipboard.share() }
        clipboard.offer = { [weak self] clip in self?.link?.offer(clip) }
        capture.didReturn = { [weak self] point in self?.guest.join(at: point) }
        capture.onOwnMovement = { [weak self] point in self?.guest.ownPointerMoved(to: point) }
        guest.send = { [weak self] frame in self?.link?.send(frame) }
        guest.makeRoom = { [weak self] in self?.capture.makeRoomForGuest() ?? false }
        guest.onReturn = { [weak self] position in self?.capture.join(at: position) }
        guest.onMissingPermission = { [weak self] in self?.window?.showPermissions() }
        files.send = { [weak self] frame in self?.link?.send(frame) }
        let showProblem: (String) -> Void = { [weak self] text in
            guard let self, self.link != nil else { return }
            self.window?.show(.connected, text, isPaired: true)
        }
        files.onProblem = showProblem
        guest.onProblem = showProblem
        capture.ping = { [weak self] in self?.link?.ping() }
        capture.timer.roundTrip = { [weak self] in self?.link?.roundTrip }
    }

    /// You probably come back from System Settings.
    func applicationDidBecomeActive(_ notification: Notification) { window?.showPermissions() }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    func applicationWillTerminate(_ notification: Notification) {
        link?.close()
        capture.disable()
        guest.stop()
    }

    private func connect(to host: String) {
        guard isPaired else {
            connect(to: host, known: nil)
            return
        }
        window?.show(.connecting, "Reading the pairing from your keychain. After an update, macOS asks for your Mac password.", isPaired: true)
        let old = settings.oldPairing
        // Not on the main thread, because macOS may be waiting for the person's password.
        DispatchQueue.global(qos: .userInitiated).async { [weak self, pairing] in
            let result = Result<PairedPC?, Error> {
                guard let old else { return try pairing.load() }
                try pairing.save(old)
                return old
            }
            DispatchQueue.main.async {
                switch result {
                case .success(let known): self?.connect(to: host, known: known)
                case .failure(let problem): self?.window?.show(.idle, problem.localizedDescription, isPaired: true)
                }
            }
        }
    }

    private func connect(to host: String, known: PairedPC?) {
        settings.forgetOldPairing() // it's in the keychain now
        settings.isPaired = known != nil
        settings.host = host
        save()
        window?.show(.connecting, "Connecting...", isPaired: isPaired)
        let link = Link(host: host, macID: settings.macID, known: known) { [weak self] event in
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
            do {
                try pairing.save(pc)
                settings.isPaired = true
                save()
            } catch {
                NSAlert(error: error).runModal()
            }
        case .ready:
            // Keeps macOS from slowing the app down while its window is in the background.
            activity = ProcessInfo.processInfo.beginActivity(
                options: [.userInitiatedAllowingIdleSystemSleep, .latencyCritical], reason: "Steering the PC")
            capture.enable()
            clipboard.isOn = settings.sharesClipboard
            link?.sharesClipboard = settings.sharesClipboard
            window?.show(.connected, "Connected. Move the pointer over an edge to go to Windows.", isPaired: true)
        case .screens(let screens):
            pcScreens = screens
            updateLayout()
        case .input(.moved(let position)):
            capture.remotePointerMoved(to: position)
        case .input(.back):
            guest.stop()
            capture.stop()
        case .input(let input):
            guest.handle(input)
        case .needsLocalNetwork:
            window?.show(.connecting, "macOS asks whether InterTwin may find devices on your local network. Allow it to reach your PC. "
                + "No question? Turn it on in System Settings > Privacy & Security > Local Network.", isPaired: isPaired)
        case .read(let request):
            files.read(request)
        case .offerDone(let offer):
            files.finish(offer)
        case .offered(let offer):
            guest.receive(offer)
        case .offerCancelled:
            guest.forgetFiles()
        case .clip(let clip):
            clipboard.put(clip)
        case .ended(let reason):
            clipboard.isOn = false
            capture.disable() // first of all, give the pointer back
            guest.stop()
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
        guest.layout = layout
        window?.show(pcScreens.isEmpty ? nil : layout)
    }

    private func arranged(_ layout: DeskLayout) {
        capture.layout = layout
        guest.layout = layout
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
