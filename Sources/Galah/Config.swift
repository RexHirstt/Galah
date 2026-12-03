import AppKit

/// User settings, stored as JSON in ~/Library/Application Support/Galah/config.json.
struct Config: Codable, Equatable {
    /// A catalog id (e.g. "v3") or a custom model id ("hf:owner/repo").
    var model = "v3"
    var hotkey = "fn"
    var doubleTapToLock = true
    var sounds = true
    var restoreClipboard = true
    var trailingSpace = true
    var minSeconds = 0.3
    var saveAudio = true
    var replacements: [String: String] = ["new line": "\n", "new paragraph": "\n\n"]
    /// Hugging Face repos the user added on the Models tab.
    var customModels: [CustomModel] = []

    static let dir: URL = {
        let d = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Galah", isDirectory: true)
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }()

    static var url: URL { dir.appendingPathComponent("config.json") }

    static func load() -> Config {
        if let data = try? Data(contentsOf: url),
           let cfg = try? JSONDecoder().decode(Config.self, from: data) {
            return cfg
        }
        let cfg = Config()
        cfg.save()
        return cfg
    }

    func save() {
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        try? enc.encode(self).write(to: Config.url, options: .atomic)
    }

    // Decoding keys one by one lets older config files pick up new defaults,
    // and unknown keys are ignored.
    init() {}
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = Config()
        model = try c.decodeIfPresent(String.self, forKey: .model) ?? d.model
        hotkey = try c.decodeIfPresent(String.self, forKey: .hotkey) ?? d.hotkey
        doubleTapToLock = try c.decodeIfPresent(Bool.self, forKey: .doubleTapToLock) ?? d.doubleTapToLock
        sounds = try c.decodeIfPresent(Bool.self, forKey: .sounds) ?? d.sounds
        restoreClipboard = try c.decodeIfPresent(Bool.self, forKey: .restoreClipboard) ?? d.restoreClipboard
        trailingSpace = try c.decodeIfPresent(Bool.self, forKey: .trailingSpace) ?? d.trailingSpace
        minSeconds = try c.decodeIfPresent(Double.self, forKey: .minSeconds) ?? d.minSeconds
        saveAudio = try c.decodeIfPresent(Bool.self, forKey: .saveAudio) ?? d.saveAudio
        replacements = try c.decodeIfPresent([String: String].self, forKey: .replacements) ?? d.replacements
        customModels = try c.decodeIfPresent([CustomModel].self, forKey: .customModels) ?? d.customModels
    }
}

enum Sound {
    static func play(_ name: String, enabled: Bool) {
        guard enabled, let s = NSSound(named: NSSound.Name(name)) else { return }
        s.volume = 0.35
        s.play()
    }
}

private let logURL = FileManager.default.homeDirectoryForCurrentUser
    .appendingPathComponent("Library/Logs/Galah.log")

/// Appends to ~/Library/Logs/Galah.log (and stderr). Transcript text is only
/// logged when GALAH_DEBUG is set, so logs are safe to attach to bug reports.
func log(_ message: String) {
    let line = "[\(ISO8601DateFormatter().string(from: Date()))] \(message)\n"
    let data = Data(line.utf8)
    FileHandle.standardError.write(data)
    if let h = try? FileHandle(forWritingTo: logURL) {
        h.seekToEndOfFile(); h.write(data); try? h.close()
    } else {
        try? data.write(to: logURL)
    }
}

let debugLogging = ProcessInfo.processInfo.environment["GALAH_DEBUG"] != nil

/// Observable wrapper: every change is saved and reported to the app.
final class AppSettings: ObservableObject {
    @Published var config: Config { didSet { config.save(); onChange(oldValue, config) } }
    var onChange: (Config, Config) -> Void = { _, _ in }
    init(_ c: Config) { config = c }
}
