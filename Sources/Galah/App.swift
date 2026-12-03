import AppKit
import AVFoundation
import Combine

@main
enum Main {
    static func main() {
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        app.setActivationPolicy(.regular)  // normal app with a Dock icon
        app.run()
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    enum State: Equatable { case loading, idle, recording, locked, busy, error(String) }

    private var settings: AppSettings!
    private var config: Config { settings.config }
    private let store = Store()
    private let recorder = Recorder()
    private let transcriber = Transcriber()
    private let models = ModelManager()
    private var overlay: Overlay!
    private var hotkey: Hotkey!
    private let window = WebWindow()
    private var bridge: Bridge!
    private var statusItem: NSStatusItem!
    private let statusLine = NSMenuItem(title: "Loading model…", action: nil, keyEquivalent: "")
    private let recentMenu = NSMenu()
    private var bag = Set<AnyCancellable>()

    private var state: State = .loading { didSet { render() } }
    private var pressTime = Date.distantPast
    private var lastTap = Date.distantPast
    private var targetApp: String?
    private var modelLoadID = 0
    private var transcriberReady = false
    private var tapRunning = false
    private var permissionTimer: Timer?
    private var lastPermissionSummary = ""

    /// A second press within this window after a short tap locks hands-free mode.
    private let doubleTapWindow = 0.35
    /// Presses shorter than this count as taps, not push-to-talk.
    private let tapMax = 0.25

    // MARK: Launch

    func applicationDidFinishLaunching(_ note: Notification) {
        settings = AppSettings(Config.load())
        settings.onChange = { [weak self] old, new in self?.settingsChanged(old, new) }
        overlay = Overlay()
        recorder.onLevel = { [weak self] rms in self?.overlay.model.meter.push(rms) }

        bridge = Bridge(web: window, store: store, settings: settings, models: models)
        bridge.status = { [weak self] in self?.statusSummary() ?? ("Ready", true) }
        models.$progress.sink { [weak self] _ in DispatchQueue.main.async { self?.render() } }.store(in: &bag)
        buildStatusItem()

        hotkey = Hotkey(name: config.hotkey)
        hotkey.onDown = { [weak self] in self?.keyDown() }
        hotkey.onUp = { [weak self] in self?.keyUp() }
        hotkey.onSpaceWhileHeld = { [weak self] in self?.lockHandsFree() }
        buildMainMenu()
        checkPermissions()
        loadModel()
        render()
        window.show()
    }

    /// Closing the window keeps dictation running in the background.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        window.show()  // clicking the Dock icon reopens the window
        return true
    }

    /// Standard app menu so ⌘Q, ⌘W, ⌘C/⌘V and ⌘, work while the window is focused.
    private func buildMainMenu() {
        let main = NSMenu()
        let appItem = NSMenuItem()
        let appMenu = NSMenu()
        appMenu.addItem(item("Settings…", #selector(openSettings), key: ","))
        appMenu.addItem(.separator())
        appMenu.addItem(NSMenuItem(title: "Hide Galah", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h"))
        appMenu.addItem(item("Quit Galah", #selector(quit), key: "q"))
        appItem.submenu = appMenu
        main.addItem(appItem)

        let editItem = NSMenuItem()
        let edit = NSMenu(title: "Edit")
        edit.addItem(NSMenuItem(title: "Undo", action: Selector(("undo:")), keyEquivalent: "z"))
        edit.addItem(.separator())
        edit.addItem(NSMenuItem(title: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x"))
        edit.addItem(NSMenuItem(title: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c"))
        edit.addItem(NSMenuItem(title: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v"))
        edit.addItem(NSMenuItem(title: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a"))
        editItem.submenu = edit
        main.addItem(editItem)

        let winItem = NSMenuItem()
        let win = NSMenu(title: "Window")
        win.addItem(NSMenuItem(title: "Close", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w"))
        win.addItem(NSMenuItem(title: "Minimize", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m"))
        winItem.submenu = win
        main.addItem(winItem)
        NSApp.mainMenu = main
    }

    // MARK: Permissions

    private static func permissionSummary() -> String {
        let mic: String = {
            switch AVCaptureDevice.authorizationStatus(for: .audio) {
            case .authorized: return "granted"
            case .denied: return "DENIED"
            case .restricted: return "restricted"
            default: return "not asked"
            }
        }()
        return "input-monitoring=\(Hotkey.hasListenAccess ? "granted" : "MISSING") "
            + "accessibility=\(Hotkey.hasPostAccess ? "granted" : "MISSING") mic=\(mic)"
    }

    /// Never blocks: asks for what's missing, then keeps checking so a permission granted
    /// in System Settings takes effect without relaunching.
    private func checkPermissions() {
        log("Launch \(Bundle.main.bundlePath) · \(Self.permissionSummary())")
        AVCaptureDevice.requestAccess(for: .audio) { ok in log("Microphone request → \(ok ? "granted" : "DENIED")") }
        if !Hotkey.hasListenAccess { CGRequestListenEventAccess() }
        if !Hotkey.hasPostAccess { Hotkey.requestAccessibility() }
        tryStartTap()
        permissionTimer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.recheckPermissions() }
        }
    }

    private func tryStartTap() {
        guard !tapRunning else { return }
        if Hotkey.hasListenAccess && hotkey.start() {
            tapRunning = true
            log("Hotkey listener started")
            if case .error = state { state = transcriberReady ? .idle : .loading }
        } else {
            state = .error("Turn on Galah in Privacy & Security → Input Monitoring")
        }
    }

    private func recheckPermissions() {
        let s = Self.permissionSummary()
        if s != lastPermissionSummary {
            log("Permissions: \(s)")
            lastPermissionSummary = s
            bridge.scheduleState()
        }
        tryStartTap()
        render()
    }

    // MARK: Model

    private func loadModel() {
        modelLoadID += 1
        let id = modelLoadID
        let model = config.model
        transcriberReady = false
        if case .error = state, !tapRunning {} else { state = .loading }
        let started = Date()
        Task {
            do {
                let loaded = try await models.load(model, custom: config.customModels)
                try await transcriber.load(loaded)
                guard id == modelLoadID else { return }
                log("Model \(model) ready in \(String(format: "%.1f", Date().timeIntervalSince(started)))s")
                transcriberReady = true
                if case .error = state, !tapRunning { return }
                state = .idle
            } catch {
                guard id == modelLoadID else { return }
                log("Model \(model) failed: \(error)")
                state = .error("Model failed to load: \(error.localizedDescription)")
            }
        }
    }

    private func settingsChanged(_ old: Config, _ new: Config) {
        if old.hotkey != new.hotkey { hotkey.set(new.hotkey); rebuildMenu() }
        if old.model != new.model { loadModel() }
    }

    // MARK: Hotkey state machine

    /// fn+Space: lock dictation on (hands-free) until the hotkey is pressed again.
    private func lockHandsFree() {
        switch state {
        case .recording:
            state = .locked
        case .idle:
            startRecording()
            guard state == .recording else { return }
            state = .locked
        default:
            return
        }
        log("Hands-free locked (hotkey+Space)")
        Sound.play("Morse", enabled: config.sounds)
    }

    private func keyDown() {
        let now = Date()
        pressTime = now
        switch state {
        case .locked:
            finish()
        case .recording where config.doubleTapToLock && now.timeIntervalSince(lastTap) < doubleTapWindow:
            state = .locked
            Sound.play("Morse", enabled: config.sounds)
        case .idle:
            startRecording()
        default:
            break
        }
    }

    private func keyUp() {
        guard state == .recording else { return }
        let now = Date()
        if config.doubleTapToLock && now.timeIntervalSince(pressTime) < tapMax {
            // A quick tap: wait briefly to see if a second tap locks hands-free.
            lastTap = now
            let tap = now
            DispatchQueue.main.asyncAfter(deadline: .now() + doubleTapWindow) { [weak self] in
                guard let self, self.state == .recording, self.lastTap == tap, !self.hotkey.isDown else { return }
                _ = self.recorder.stop()  // a single short tap is discarded
                self.state = .idle
            }
            return
        }
        finish()
    }

    private func startRecording() {
        targetApp = NSWorkspace.shared.frontmostApplication?.localizedName
        do {
            try recorder.start()
        } catch {
            log("Mic error: \(error)")
            overlay.flash(.error, for: 0.6)
            return
        }
        state = .recording
        Sound.play("Tink", enabled: config.sounds)
    }

    private func finish() {
        let samples = recorder.stop()
        Sound.play("Pop", enabled: config.sounds)
        guard Double(samples.count) >= config.minSeconds * Recorder.sampleRate else {
            state = .idle
            return
        }
        state = .busy
        let app = targetApp
        let cfg = config
        let started = Date()
        Task {
            do {
                let raw = try await transcriber.transcribe(samples)
                deliver(raw: raw, samples: samples, app: app, latency: Date().timeIntervalSince(started), cfg: cfg)
            } catch {
                log("Transcription error: \(error)")
                state = .idle
                overlay.flash(.error, for: 0.6)
            }
        }
    }

    private func deliver(raw: String, samples: [Float], app: String?, latency: Double, cfg: Config) {
        state = .idle
        let peak = samples.reduce(Float(0)) { max($0, abs($1)) }
        log(String(format: "%.1fs audio, peak %.3f → %.2fs, %d chars", Double(samples.count) / Recorder.sampleRate,
                   peak, latency, raw.count) + (debugLogging ? ": \(raw)" : ""))
        guard !raw.isEmpty else {
            if peak < 0.002 { log("Mic recorded silence — check the Microphone permission") }
            overlay.flash(.error, for: 0.6)
            return
        }
        let text = TextCleanup.apply(raw, replacements: cfg.replacements, trailingSpace: cfg.trailingSpace)
        if Hotkey.hasPostAccess {
            Paster.paste(text, restore: cfg.restoreClipboard)
            overlay.flash(.done, for: 0.75)
        } else {
            // Without Accessibility we can't press ⌘V, so leave it on the clipboard and say so.
            Paster.setClipboard(text)
            overlay.flash(.command("Copied · press ⌘V", symbol: "doc.on.clipboard"), for: 1.6)
        }
        store.add(text: text, raw: raw, samples: samples, latency: latency, app: app, saveAudio: cfg.saveAudio)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { self.rebuildRecent() }
    }

    // MARK: UI

    private func pillMode() -> PillMode {
        switch state {
        case .recording: return .recording
        case .locked: return .locked
        case .busy: return .busy
        default: return .idle
        }
    }

    private var loadingText: String {
        if let p = models.progress[config.model] { return "Downloading model… \(Int(p * 100))%" }
        return "Loading model…"
    }

    private func render() {
        overlay?.set(pillMode())
        let text: String = {
            switch state {
            case .loading: return loadingText
            case .idle: return Hotkey.hasPostAccess ? "Ready" : "Ready · copy only (turn on Accessibility to paste)"
            case .recording: return "Listening…"
            case .locked: return "Hands-free · press \(hotkeyName) to stop"
            case .busy: return "Transcribing…"
            case .error(let msg): return msg
            }
        }()
        bridge?.scheduleState()
        // The menu bar always shows the galah crest; it's dimmed while loading or after an error.
        if let button = statusItem?.button {
            button.image = Self.menuBarIcon
            switch state {
            case .loading, .error: button.appearsDisabled = true
            default: button.appearsDisabled = false
            }
            button.toolTip = "Galah · \(text)"
        }
        statusLine.title = text
    }

    /// Resources/MenuBarIcon(@2x).png as a template image, so macOS tints it for light and dark menu bars.
    private static let menuBarIcon: NSImage? = {
        let image = Bundle.main.image(forResource: "MenuBarIcon")
            ?? NSImage(systemSymbolName: "waveform", accessibilityDescription: nil)  // `swift run` has no bundle
        image?.isTemplate = true
        image?.size = NSSize(width: 18, height: 18)
        image?.accessibilityDescription = "Galah"
        return image
    }()

    private func statusSummary() -> (String, Bool) {
        switch state {
        case .loading: return (loadingText, false)
        case .error(let m): return (m, false)
        default:
            return (Hotkey.hasPostAccess ? "Ready · hold \(hotkeyName) to dictate" : "Ready · copy only (Accessibility off)", true)
        }
    }

    private var hotkeyName: String {
        Hotkey.displayNames[config.hotkey] ?? config.hotkey
    }

    private func buildStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        rebuildMenu()
    }

    private func rebuildMenu() {
        let menu = NSMenu()
        statusLine.isEnabled = false
        menu.addItem(statusLine)
        let hint = NSMenuItem(title: "Hold \(hotkeyName) to dictate · double-tap for hands-free", action: nil, keyEquivalent: "")
        hint.isEnabled = false
        menu.addItem(hint)
        menu.addItem(.separator())
        menu.addItem(item("Open Galah…", #selector(openWindow)))
        let recent = NSMenuItem(title: "Recent", action: nil, keyEquivalent: "")
        recent.submenu = recentMenu
        menu.addItem(recent)
        menu.addItem(.separator())
        menu.addItem(item("Quit Galah", #selector(quit), key: "q"))
        statusItem.menu = menu
        rebuildRecent()
    }

    private func rebuildRecent() {
        recentMenu.removeAllItems()
        let items = store.list(limit: 8)
        if items.isEmpty {
            let none = NSMenuItem(title: "Nothing yet", action: nil, keyEquivalent: "")
            none.isEnabled = false
            recentMenu.addItem(none)
            return
        }
        for d in items {
            var t = d.text.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "\n", with: " ")
            if t.count > 60 { t = String(t.prefix(57)) + "…" }
            let mi = item(t, #selector(copyRecent(_:)))
            mi.representedObject = d.text.trimmingCharacters(in: .whitespacesAndNewlines)
            recentMenu.addItem(mi)
        }
    }

    private func item(_ title: String, _ sel: Selector, key: String = "") -> NSMenuItem {
        let mi = NSMenuItem(title: title, action: sel, keyEquivalent: key)
        mi.target = self
        return mi
    }

    @objc private func openWindow() { window.show() }
    @objc private func openSettings() { window.show(tab: "settings") }
    @objc private func copyRecent(_ sender: NSMenuItem) { Paster.setClipboard(sender.representedObject as? String ?? "") }
    @objc private func quit() { NSApp.terminate(nil) }
}
