import AppKit
import AVFoundation
import Combine
import UniformTypeIdentifiers
import WebKit

/// Serves the bundled web UI (Resources/web) from a private pf:// scheme, so nothing is
/// loaded from the network and the page's CSP can lock everything to 'self'.
final class AppSchemeHandler: NSObject, WKURLSchemeHandler {
    let root: URL
    init(root: URL) { self.root = root }

    func webView(_ webView: WKWebView, start task: WKURLSchemeTask) {
        guard let url = task.request.url else { return }
        var path = url.path.isEmpty || url.path == "/" ? "/index.html" : url.path
        if path.contains("..") { path = "/index.html" }
        let file = root.appendingPathComponent(String(path.dropFirst()))
        guard let data = try? Data(contentsOf: file) else {
            task.didFailWithError(NSError(domain: NSURLErrorDomain, code: NSURLErrorFileDoesNotExist))
            return
        }
        let mime = UTType(filenameExtension: file.pathExtension)?.preferredMIMEType ?? "application/octet-stream"
        task.didReceive(URLResponse(url: url, mimeType: mime, expectedContentLength: data.count, textEncodingName: "utf-8"))
        task.didReceive(data)
        task.didFinish()
    }

    func webView(_ webView: WKWebView, stop task: WKURLSchemeTask) {}
}

/// The main window: a WKWebView running the React UI, plus a two-way JSON bridge.
@MainActor
final class WebWindow: NSObject, WKScriptMessageHandler, NSWindowDelegate {
    private(set) var window: NSWindow!
    private var web: WKWebView!
    private var loaded = false
    private var queued: [String] = []
    var onCommand: (String, [String: Any]) -> Void = { _, _ in }
    var onReady: () -> Void = {}

    func show(tab: String? = nil) {
        if window == nil { build() }
        if let tab { navigate(tab) }
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }

    private func build() {
        let root = Bundle.main.resourceURL!.appendingPathComponent("web")
        let cfg = WKWebViewConfiguration()
        cfg.setURLSchemeHandler(AppSchemeHandler(root: root), forURLScheme: "pf")
        cfg.userContentController.add(WeakHandler(self), name: "pf")
        web = WKWebView(frame: .zero, configuration: cfg)
        web.setValue(false, forKey: "drawsBackground")
        #if DEBUG
        web.isInspectable = true
        #endif

        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 980, height: 680),
                          styleMask: [.titled, .closable, .miniaturizable, .resizable],
                          backing: .buffered, defer: false)
        window.title = "Galah"
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.backgroundColor = NSColor(name: nil) { a in
            a.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
                ? NSColor(white: 0.08, alpha: 1) : NSColor(red: 0.937, green: 0.937, blue: 0.925, alpha: 1)
        }
        window.minSize = NSSize(width: 760, height: 520)
        window.isReleasedWhenClosed = false
        window.contentView = web
        window.delegate = self
        window.center()
        window.setFrameAutosaveName("GalahWindow")
        web.load(URLRequest(url: URL(string: "pf://app/index.html")!))
    }

    nonisolated func userContentController(_ c: WKUserContentController, didReceive message: WKScriptMessage) {
        guard let body = message.body as? [String: Any], let cmd = body["cmd"] as? String else { return }
        let box = UncheckedBox(body.filter { $0.key != "cmd" })
        Task { @MainActor in
            if cmd == "ready" {
                self.loaded = true
                self.queued.forEach { self.web.evaluateJavaScript($0) }
                self.queued.removeAll()
                self.onReady()
                return
            }
            self.onCommand(cmd, box.value)
        }
    }

    /// Sends {type, data} to the page. Before the page is ready, messages queue up.
    func push(_ type: String, _ data: Any) {
        guard let json = try? JSONSerialization.data(withJSONObject: ["type": type, "data": data]),
              let str = String(data: json, encoding: .utf8) else { return }
        run("window.__pf && window.__pf(\(str))")
    }

    func navigate(_ tab: String) {
        push("navigate", tab)
    }

    private func run(_ js: String) {
        if loaded { web.evaluateJavaScript(js) } else if web != nil { queued.append(js) }
    }
}

/// Avoids a retain cycle between WKUserContentController and the window.
private final class WeakHandler: NSObject, WKScriptMessageHandler {
    weak var target: (any WKScriptMessageHandler)?
    init(_ t: any WKScriptMessageHandler) { target = t }
    func userContentController(_ c: WKUserContentController, didReceive m: WKScriptMessage) {
        target?.userContentController(c, didReceive: m)
    }
}

struct UncheckedBox<T>: @unchecked Sendable { let value: T; init(_ v: T) { value = v } }

// MARK: - Bridge: app state → JSON, commands → actions

@MainActor
final class Bridge {
    let web: WebWindow
    let store: Store
    let settings: AppSettings
    let models: ModelManager
    var status: () -> (text: String, ready: Bool) = { ("Ready", true) }
    private var bag = Set<AnyCancellable>()
    private var stateScheduled = false
    private var player: AVAudioPlayer?

    init(web: WebWindow, store: Store, settings: AppSettings, models: ModelManager) {
        self.web = web; self.store = store; self.settings = settings; self.models = models

        web.onReady = { [weak self] in self?.pushAll() }
        web.onCommand = { [weak self] cmd, args in self?.handle(cmd, args) }

        store.$revision.sink { [weak self] _ in DispatchQueue.main.async { self?.pushDictations() } }.store(in: &bag)
        Publishers.Merge(
            settings.objectWillChange.map { _ in () },
            models.objectWillChange.map { _ in () }
        ).sink { [weak self] in self?.scheduleState() }.store(in: &bag)
    }

    /// Coalesces bursts of changes (e.g. download progress) into one push per 100 ms.
    func scheduleState() {
        guard !stateScheduled else { return }
        stateScheduled = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { [weak self] in
            self?.stateScheduled = false
            self?.pushState()
        }
    }

    func pushAll() { pushState(); pushDictations() }

    func pushState() {
        let c = settings.config
        let st = status()
        let mic = AVCaptureDevice.authorizationStatus(for: .audio) == .authorized
        let state: [String: Any] = [
            "status": st.text, "ready": st.ready,
            "permissions": ["inputMonitoring": Hotkey.hasListenAccess, "accessibility": Hotkey.hasPostAccess, "mic": mic],
            "settings": ["model": c.model, "hotkey": c.hotkey, "doubleTapToLock": c.doubleTapToLock,
                         "restoreClipboard": c.restoreClipboard, "sounds": c.sounds, "saveAudio": c.saveAudio,
                         "trailingSpace": c.trailingSpace],
            "models": modelRows(),
        ]
        web.push("state", state)
    }

    private func modelRows() -> [[String: Any]] {
        let c = settings.config
        func row(id: String, name: String, detail: String, languages: String, url: String, custom: Bool,
                 unavailable: String?) -> [String: Any] {
            [
                "id": id, "name": name, "detail": detail, "languages": languages, "url": url, "custom": custom,
                "active": c.model == id,
                "downloaded": models.isDownloaded(id, custom: c.customModels),
                "size": orNull(models.sizeOnDisk(id, custom: c.customModels).map(formatBytes)),
                "progress": orNull(models.progress[id]),
                "error": orNull(models.errors[id]),
                "unavailable": orNull(unavailable),
            ]
        }
        let builtIn = Catalog.models.map { m in
            row(id: m.id, name: m.name, detail: m.detail, languages: m.languages,
                url: "https://huggingface.co/\(m.repo)", custom: false,
                unavailable: m.needsMacOS15 && !Catalog.isMacOS15 ? "Needs macOS 15" : nil)
        }
        let custom = c.customModels.map { m in
            row(id: m.id, name: m.name, detail: m.family.label, languages: "Custom", url: m.url, custom: true,
                unavailable: nil)
        }
        return builtIn + custom
    }

    func pushDictations() {
        web.push("dictations", store.list(limit: 1000).map { d -> [String: Any] in
            ["id": d.id, "ts": d.date.timeIntervalSince1970, "text": d.text, "seconds": d.seconds,
             "app": orNull(d.app), "hasAudio": d.audio != nil]
        })
    }

    private func toast(_ message: String) { web.push("toast", message) }

    // MARK: Commands from the page

    func handle(_ cmd: String, _ a: [String: Any]) {
        let id = (a["id"] as? NSNumber)?.int64Value ?? 0
        let modelID = a["model"] as? String ?? ""
        let custom = settings.config.customModels
        switch cmd {
        case "copy": Paster.setClipboard(a["text"] as? String ?? "")
        case "deleteDictation": if let d = store.find(id) { store.delete(d) }
        case "deleteAll": store.deleteAll()
        case "revealData": NSWorkspace.shared.open(Config.dir)
        case "playAudio":
            if let name = store.find(id)?.audio {
                player?.stop()
                player = try? AVAudioPlayer(contentsOf: store.audioDir.appendingPathComponent(name))
                player?.play()
            }
        case "setSetting": setSetting(a["key"] as? String ?? "", a["value"])
        case "openPrivacy":
            NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy")!)
        case "openURL":
            // Only links the UI is meant to open (model pages, the project site).
            if let s = a["url"] as? String, let url = URL(string: s), url.scheme == "https",
               ["huggingface.co", "github.com"].contains(url.host ?? "") {
                NSWorkspace.shared.open(url)
            }
        case "modelUse": settings.config.model = modelID
        case "modelDownload": models.download(modelID, custom: custom)
        case "modelCancel": models.cancel(modelID)
        case "modelDelete":
            do { try models.delete(modelID, custom: custom, active: settings.config.model) }
            catch { toast(error.localizedDescription) }
        case "modelRemove":
            guard modelID != settings.config.model else { toast(ModelError.inUse.localizedDescription); return }
            try? models.delete(modelID, custom: custom, active: settings.config.model)
            settings.config.customModels.removeAll { $0.id == modelID }
        case "modelAdd": addModel(a["ref"] as? String ?? "", family: a["family"] as? String ?? "v3")
        default: break
        }
    }

    private func addModel(_ ref: String, family: String) {
        guard let p = HFReference.parse(ref) else {
            toast("Paste a Hugging Face repo like owner/model or its URL.")
            return
        }
        let m = CustomModel(repo: p.repo, subfolder: p.subfolder, revision: p.revision,
                            family: ModelFamily(rawValue: family) ?? .v3)
        if !settings.config.customModels.contains(where: { $0.id == m.id }) {
            settings.config.customModels.append(m)
        }
        models.download(m.id, custom: settings.config.customModels)
    }

    private func setSetting(_ key: String, _ value: Any?) {
        var c = settings.config
        switch key {
        case "hotkey": c.hotkey = value as? String ?? c.hotkey
        case "doubleTapToLock": c.doubleTapToLock = value as? Bool ?? c.doubleTapToLock
        case "restoreClipboard": c.restoreClipboard = value as? Bool ?? c.restoreClipboard
        case "sounds": c.sounds = value as? Bool ?? c.sounds
        case "saveAudio": c.saveAudio = value as? Bool ?? c.saveAudio
        case "trailingSpace": c.trailingSpace = value as? Bool ?? c.trailingSpace
        default: return
        }
        settings.config = c
    }
}

/// JSON null for missing values.
func orNull(_ v: Any?) -> Any { v ?? NSNull() }
