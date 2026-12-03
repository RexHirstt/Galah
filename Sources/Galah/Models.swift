import CoreML
import FluidAudio
import Foundation

// MARK: - Catalog

/// A speech model FluidAudio knows how to fetch from Hugging Face by name.
struct CatalogModel {
    let id: String
    let name: String
    let detail: String
    let languages: String
    let repo: String  // for the "View on Hugging Face" link
    let version: AsrModelVersion
    let needsMacOS15: Bool
}

enum Catalog {
    static let models: [CatalogModel] = [
        .init(id: "v3", name: "Parakeet TDT 0.6B v3", detail: "The default. Fast and accurate.",
              languages: "25 European languages", repo: "FluidInference/parakeet-tdt-0.6b-v3-coreml",
              version: .v3, needsMacOS15: false),
        .init(id: "v2", name: "Parakeet TDT 0.6B v2", detail: "Slightly more accurate on English.",
              languages: "English", repo: "FluidInference/parakeet-tdt-0.6b-v2-coreml",
              version: .v2, needsMacOS15: false),
        .init(id: "tdtCtc110m", name: "Parakeet TDT-CTC 110M", detail: "Small and quick. Good for older Macs.",
              languages: "English", repo: "FluidInference/parakeet-tdt-ctc-110m-coreml",
              version: .tdtCtc110m, needsMacOS15: false),
        .init(id: "ultra", name: "Parakeet Ultra", detail: "Higher-precision post-training of v3.",
              languages: "25 European languages", repo: "FluidInference/parakeet-ultra-coreml",
              version: .ultra, needsMacOS15: false),
        .init(id: "bark3Clean", name: "Bark 3.0 Clean", detail: "Drops “um”s, false starts and repeated words.",
              languages: "English", repo: "FluidInference/bark-3.0-coreml",
              version: .bark3Clean, needsMacOS15: true),
        .init(id: "bark3", name: "Bark 3.0", detail: "Verbatim English transcription.",
              languages: "English", repo: "FluidInference/bark-3.0-coreml",
              version: .bark3, needsMacOS15: true),
        .init(id: "phonon2", name: "Phonon-2", detail: "Quantization-aware retraining of v3.",
              languages: "English", repo: "FluidInference/phonon-2-coreml",
              version: .phonon2, needsMacOS15: true),
        .init(id: "tdtJa", name: "Parakeet 0.6B Japanese", detail: "Japanese-only Parakeet.",
              languages: "Japanese", repo: "FluidInference/parakeet-0.6b-ja-coreml",
              version: .tdtJa, needsMacOS15: false),
    ]

    static func find(_ id: String) -> CatalogModel? { models.first { $0.id == id } }

    static var isMacOS15: Bool {
        if #available(macOS 15, *) { return true }
        return false
    }
}

// MARK: - Custom Hugging Face models

/// Architectures a custom repo can declare. The weights must follow the same Core ML
/// layout FluidAudio uses for that family (Preprocessor/Encoder/Decoder/Joint + vocab).
enum ModelFamily: String, CaseIterable, Codable {
    case v3, v2, tdtCtc110m, tdtJa

    var version: AsrModelVersion {
        switch self {
        case .v3: return .v3
        case .v2: return .v2
        case .tdtCtc110m: return .tdtCtc110m
        case .tdtJa: return .tdtJa
        }
    }

    var label: String {
        switch self {
        case .v3: return "Parakeet v3 layout"
        case .v2: return "Parakeet v2 layout"
        case .tdtCtc110m: return "Parakeet 110M (fused) layout"
        case .tdtJa: return "Parakeet Japanese layout"
        }
    }
}

struct CustomModel: Codable, Equatable {
    var repo: String       // "owner/name"
    var subfolder: String  // "" for the repo root
    var revision: String
    var family: ModelFamily

    var id: String { "hf:" + repo + (subfolder.isEmpty ? "" : "/" + subfolder) }
    var name: String { subfolder.isEmpty ? repo : "\(repo) · \(subfolder)" }
    var url: String { "https://huggingface.co/\(repo)" + (subfolder.isEmpty ? "" : "/tree/\(revision)/\(subfolder)") }

    /// Where the files live on disk.
    var directory: URL {
        var d = ModelManager.customRoot.appendingPathComponent(repo.replacingOccurrences(of: "/", with: "--"))
        if !subfolder.isEmpty { d.appendPathComponent(subfolder) }
        return d
    }
}

/// Parses what people paste: "owner/repo", "owner/repo/sub/dir",
/// "https://huggingface.co/owner/repo" or ".../owner/repo/tree/main/sub/dir".
enum HFReference {
    struct Parsed: Equatable { let repo: String; let subfolder: String; let revision: String }

    static func parse(_ input: String) -> Parsed? {
        var s = input.trimmingCharacters(in: .whitespacesAndNewlines)
        for prefix in ["https://", "http://"] where s.lowercased().hasPrefix(prefix) { s.removeFirst(prefix.count) }
        for host in ["huggingface.co/", "www.huggingface.co/", "hf.co/"] where s.lowercased().hasPrefix(host) {
            s.removeFirst(host.count)
        }
        if let q = s.firstIndex(where: { $0 == "?" || $0 == "#" }) { s = String(s[..<q]) }
        var parts = s.split(separator: "/").map(String.init)
        guard parts.count >= 2, parts.allSatisfy(isSafeComponent) else { return nil }
        let repo = parts[0] + "/" + parts[1]
        parts.removeFirst(2)
        var revision = "main"
        if parts.count >= 2, parts[0] == "tree" || parts[0] == "blob" {
            revision = parts[1]
            parts.removeFirst(2)
        }
        return Parsed(repo: repo, subfolder: parts.joined(separator: "/"), revision: revision)
    }

    /// Letters, digits, "-", "_", "." — and never "." or "..", so paths can't escape the models folder.
    static func isSafeComponent(_ c: String) -> Bool {
        guard !c.isEmpty, c != ".", c != ".." else { return false }
        return c.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || "-_.".contains($0)) }
    }
}

enum ModelError: LocalizedError {
    case unknown(String)
    case needsMacOS15(String)
    case badResponse(String)
    case notParakeet(String)
    case inUse

    var errorDescription: String? {
        switch self {
        case .unknown(let id): return "Unknown model “\(id)”."
        case .needsMacOS15(let n): return "\(n) needs macOS 15 or later."
        case .badResponse(let m): return m
        case .notParakeet(let m): return m
        case .inUse: return "That model is in use. Switch to another model first."
        }
    }
}

// MARK: - Manager

/// Downloads, deletes and loads models, and publishes download progress for the UI.
@MainActor
final class ModelManager: ObservableObject {
    @Published private(set) var progress: [String: Double] = [:]
    @Published private(set) var errors: [String: String] = [:]
    @Published private(set) var revision = 0 { didSet { sizes.removeAll() } }
    private var sizes: [String: Int64] = [:]
    private var tasks: [String: Task<Void, Never>] = [:]

    nonisolated static let customRoot: URL = {
        let d = Config.dir.appendingPathComponent("Models", isDirectory: true)
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }()

    func isDownloading(_ id: String) -> Bool { progress[id] != nil }

    func isDownloaded(_ id: String, custom: [CustomModel]) -> Bool {
        if let m = Catalog.find(id) {
            return AsrModels.modelsExist(at: AsrModels.defaultCacheDirectory(for: m.version), version: m.version)
        }
        if let c = custom.first(where: { $0.id == id }) { return Self.looksComplete(c.directory) }
        return false
    }

    func sizeOnDisk(_ id: String, custom: [CustomModel]) -> Int64? {
        if let cached = sizes[id] { return cached }
        guard isDownloaded(id, custom: custom), let dir = directory(id, custom: custom) else { return nil }
        let size = Self.folderSize(dir)
        sizes[id] = size
        return size
    }

    private func directory(_ id: String, custom: [CustomModel]) -> URL? {
        if let m = Catalog.find(id) { return AsrModels.defaultCacheDirectory(for: m.version) }
        return custom.first(where: { $0.id == id })?.directory
    }

    /// Starts a background download; progress and errors show up in the published maps.
    func download(_ id: String, custom: [CustomModel]) {
        guard tasks[id] == nil else { return }
        errors[id] = nil
        progress[id] = 0
        tasks[id] = Task {
            do {
                try await self.fetch(id, custom: custom)
                log("Downloaded model \(id)")
            } catch is CancellationError {
                log("Download of \(id) cancelled")
            } catch {
                log("Download of \(id) failed: \(error.localizedDescription)")
                self.errors[id] = error.localizedDescription
            }
            self.tasks[id] = nil
            self.progress[id] = nil
            self.revision += 1
        }
    }

    func cancel(_ id: String) {
        tasks[id]?.cancel()
    }

    func delete(_ id: String, custom: [CustomModel], active: String) throws {
        guard id != active else { throw ModelError.inUse }
        guard let dir = directory(id, custom: custom) else { return }
        try? FileManager.default.removeItem(at: dir)
        if id.hasPrefix("hf:") {
            // Remove the now-empty owner--repo folder too.
            let repoDir = ModelManager.customRoot.appendingPathComponent(
                (custom.first { $0.id == id }?.repo ?? "").replacingOccurrences(of: "/", with: "--"))
            if (try? FileManager.default.contentsOfDirectory(atPath: repoDir.path))?.isEmpty == true {
                try? FileManager.default.removeItem(at: repoDir)
            }
        }
        errors[id] = nil
        revision += 1
    }

    /// Downloads if needed, then loads. Used when switching models.
    func load(_ id: String, custom: [CustomModel]) async throws -> AsrModels {
        if !isDownloaded(id, custom: custom) {
            progress[id] = 0
            defer { progress[id] = nil; revision += 1 }
            try await fetch(id, custom: custom)
        }
        if let m = Catalog.find(id) {
            return try await AsrModels.load(from: AsrModels.defaultCacheDirectory(for: m.version), version: m.version)
        }
        guard let c = custom.first(where: { $0.id == id }) else { throw ModelError.unknown(id) }
        let dir = c.directory
        let version = c.family.version
        return try await Task.detached { try AsrModels.loadLocal(from: dir, version: version) }.value
    }

    private func fetch(_ id: String, custom: [CustomModel]) async throws {
        let report: @Sendable (Double) -> Void = { [weak self] f in
            Task { @MainActor in if self?.progress[id] != nil { self?.progress[id] = min(1, max(0, f)) } }
        }
        if let m = Catalog.find(id) {
            if m.needsMacOS15 && !Catalog.isMacOS15 { throw ModelError.needsMacOS15(m.name) }
            _ = try await AsrModels.download(version: m.version) { p in report(p.fractionCompleted) }
            return
        }
        guard let c = custom.first(where: { $0.id == id }) else { throw ModelError.unknown(id) }
        try await HuggingFace.download(c, to: c.directory, progress: report)
    }

    // MARK: Helpers

    /// A Parakeet Core ML folder needs at least the preprocessor and the vocabulary.
    nonisolated static func looksComplete(_ dir: URL) -> Bool {
        let fm = FileManager.default
        return fm.fileExists(atPath: dir.appendingPathComponent("Preprocessor.mlmodelc").path)
            && fm.fileExists(atPath: dir.appendingPathComponent("parakeet_vocab.json").path)
    }

    nonisolated static func folderSize(_ url: URL) -> Int64 {
        guard let e = FileManager.default.enumerator(at: url, includingPropertiesForKeys: [.totalFileAllocatedSizeKey]) else { return 0 }
        var total: Int64 = 0
        for case let f as URL in e {
            total += Int64((try? f.resourceValues(forKeys: [.totalFileAllocatedSizeKey]).totalFileAllocatedSize) ?? 0)
        }
        return total
    }
}

// MARK: - Hugging Face

/// Minimal Hugging Face Hub client: lists a repo folder and downloads its files.
/// Only public repos are supported (no token handling).
enum HuggingFace {
    struct Entry: Decodable {
        let type: String
        let path: String
        let size: Int64?
    }

    static func download(_ model: CustomModel, to final: URL,
                         progress: @escaping @Sendable (Double) -> Void) async throws {
        let entries = try await list(repo: model.repo, revision: model.revision, folder: model.subfolder)
        let prefix = model.subfolder.isEmpty ? "" : model.subfolder + "/"
        let all = entries.filter { $0.type == "file" && $0.path.hasPrefix(prefix) }
        let top = Set(all.map { topLevel($0.path, prefix: prefix) })
        let files = all.filter { wanted(topLevel($0.path, prefix: prefix), available: top) }

        // Fail early with a clear message if this isn't a Parakeet Core ML export.
        guard top.contains("parakeet_vocab.json"),
              top.contains("Preprocessor.mlmodelc") || top.contains("Preprocessor.mlpackage") else {
            throw ModelError.notParakeet(
                "\(model.repo) doesn’t look like a Parakeet Core ML model: it needs Preprocessor.mlmodelc "
                + "(or .mlpackage) and parakeet_vocab.json\(model.subfolder.isEmpty ? "" : " in \(model.subfolder)").")
        }

        let fm = FileManager.default
        let staging = final.deletingLastPathComponent().appendingPathComponent(".\(final.lastPathComponent).partial")
        try? fm.removeItem(at: staging)
        try fm.createDirectory(at: staging, withIntermediateDirectories: true)

        let total = max(1, files.reduce(Int64(0)) { $0 + ($1.size ?? 0) })
        var done: Int64 = 0
        for file in files {
            try Task.checkCancellation()
            let relative = String(file.path.dropFirst(prefix.count))
            let parts = relative.split(separator: "/").map(String.init)
            guard parts.allSatisfy(HFReference.isSafeComponent) else { continue }
            let dest = parts.reduce(staging) { $0.appendingPathComponent($1) }
            try fm.createDirectory(at: dest.deletingLastPathComponent(), withIntermediateDirectories: true)
            let base = done
            try await FileDownload(to: dest) { written in
                progress(Double(base + written) / Double(total) * 0.95)
            }.run(resolveURL(repo: model.repo, revision: model.revision, path: file.path))
            done += file.size ?? 0
        }

        // Some repos ship portable .mlpackage files; compile them for this Mac.
        for item in (try? fm.contentsOfDirectory(at: staging, includingPropertiesForKeys: nil)) ?? []
        where item.pathExtension == "mlpackage" {
            try Task.checkCancellation()
            let target = staging.appendingPathComponent(item.deletingPathExtension().lastPathComponent + ".mlmodelc")
            guard !fm.fileExists(atPath: target.path) else { continue }
            let compiled = try await MLModel.compileModel(at: item)
            try fm.moveItem(at: compiled, to: target)
        }
        progress(1)

        try? fm.removeItem(at: final)
        try fm.createDirectory(at: final.deletingLastPathComponent(), withIntermediateDirectories: true)
        try fm.moveItem(at: staging, to: final)
    }

    private static func topLevel(_ path: String, prefix: String) -> String {
        String(path.dropFirst(prefix.count)).split(separator: "/").first.map(String.init) ?? ""
    }

    /// Core ML models and small JSON/text files. A `.mlpackage` is skipped when the repo
    /// also ships the compiled `.mlmodelc`, which avoids downloading the weights twice.
    static func wanted(_ top: String, available: Set<String>) -> Bool {
        let ext = (top as NSString).pathExtension
        switch ext {
        case "mlmodelc", "json", "txt": return true
        case "mlpackage": return !available.contains((top as NSString).deletingPathExtension + ".mlmodelc")
        default: return false
        }
    }

    static func list(repo: String, revision: String, folder: String) async throws -> [Entry] {
        var path = "https://huggingface.co/api/models/\(repo)/tree/\(revision)"
        if !folder.isEmpty { path += "/" + folder }
        var next = URL(string: path + "?recursive=true")
        var all: [Entry] = []
        while let url = next {
            let (data, response) = try await URLSession.shared.data(from: url)
            let http = response as? HTTPURLResponse
            switch http?.statusCode ?? 0 {
            case 200: break
            case 401, 403, 404:
                throw ModelError.badResponse("Couldn’t find \(repo)\(folder.isEmpty ? "" : "/\(folder)") on Hugging Face. "
                                             + "Check the name. Private and gated repos aren’t supported.")
            default:
                throw ModelError.badResponse("Hugging Face returned HTTP \(http?.statusCode ?? 0) for \(repo).")
            }
            all += try JSONDecoder().decode([Entry].self, from: data)
            next = nextPage(http?.value(forHTTPHeaderField: "Link"))
        }
        return all
    }

    /// Follows `Link: <…>; rel="next"` pagination.
    static func nextPage(_ link: String?) -> URL? {
        guard let link else { return nil }
        for part in link.split(separator: ",") where part.contains("rel=\"next\"") {
            if let open = part.firstIndex(of: "<"), let close = part.firstIndex(of: ">"), open < close {
                return URL(string: String(part[part.index(after: open)..<close]))
            }
        }
        return nil
    }

    static func resolveURL(repo: String, revision: String, path: String) -> URL {
        let encoded = path.split(separator: "/")
            .map { $0.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? String($0) }
            .joined(separator: "/")
        return URL(string: "https://huggingface.co/\(repo)/resolve/\(revision)/\(encoded)")!
    }
}

/// One file download with byte-level progress, cancellable through Swift concurrency.
private final class FileDownload: NSObject, URLSessionDownloadDelegate {
    private let dest: URL
    private let onBytes: (Int64) -> Void
    private var continuation: CheckedContinuation<Void, Error>?
    private var failure: Error?

    init(to dest: URL, onBytes: @escaping (Int64) -> Void) {
        self.dest = dest
        self.onBytes = onBytes
    }

    func run(_ url: URL) async throws {
        let session = URLSession(configuration: .default, delegate: self, delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }
        let task = session.downloadTask(with: url)
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (c: CheckedContinuation<Void, Error>) in
                continuation = c
                task.resume()
            }
        } onCancel: {
            task.cancel()
        }
    }

    func urlSession(_ s: URLSession, downloadTask: URLSessionDownloadTask, didWriteData _: Int64,
                    totalBytesWritten: Int64, totalBytesExpectedToWrite _: Int64) {
        onBytes(totalBytesWritten)
    }

    func urlSession(_ s: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        let status = (downloadTask.response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status) else {
            failure = ModelError.badResponse("Download failed with HTTP \(status): \(dest.lastPathComponent)")
            return
        }
        do {
            try? FileManager.default.removeItem(at: dest)
            try FileManager.default.moveItem(at: location, to: dest)
        } catch {
            failure = error
        }
    }

    func urlSession(_ s: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        let c = continuation
        continuation = nil
        if let error = error ?? failure {
            c?.resume(throwing: (error as? URLError)?.code == .cancelled ? CancellationError() : error)
        } else {
            c?.resume()
        }
    }
}

/// "461 MB"
func formatBytes(_ n: Int64) -> String {
    ByteCountFormatter.string(fromByteCount: n, countStyle: .file)
}
