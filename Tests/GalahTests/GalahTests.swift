import FluidAudio
import XCTest
@testable import Galah

final class HFReferenceTests: XCTestCase {
    func testPlainRepo() {
        XCTAssertEqual(HFReference.parse("owner/model"), .init(repo: "owner/model", subfolder: "", revision: "main"))
    }

    func testURLWithTreeAndSubfolder() {
        let p = HFReference.parse("https://huggingface.co/owner/model/tree/v1.0/coreml/int8?foo=bar")
        XCTAssertEqual(p, .init(repo: "owner/model", subfolder: "coreml/int8", revision: "v1.0"))
    }

    func testShortHostAndWhitespace() {
        XCTAssertEqual(HFReference.parse("  hf.co/owner/model  ")?.repo, "owner/model")
    }

    func testRejectsTraversalAndJunk() {
        XCTAssertNil(HFReference.parse("owner/../etc"))
        XCTAssertNil(HFReference.parse("justone"))
        XCTAssertNil(HFReference.parse("owner/model name"))
        XCTAssertNil(HFReference.parse(""))
    }

    func testCustomModelID() {
        let m = CustomModel(repo: "a/b", subfolder: "x", revision: "main", family: .v3)
        XCTAssertEqual(m.id, "hf:a/b/x")
        XCTAssertTrue(m.directory.path.hasSuffix("Models/a--b/x"))
    }

    func testNextPageLink() {
        let link = #"<https://huggingface.co/api/models/a/b/tree/main?cursor=abc>; rel="next""#
        XCTAssertEqual(HuggingFace.nextPage(link)?.absoluteString, "https://huggingface.co/api/models/a/b/tree/main?cursor=abc")
        XCTAssertNil(HuggingFace.nextPage(nil))
    }
}

final class TextCleanupTests: XCTestCase {
    let replacements = ["new line": "\n", "new paragraph": "\n\n"]

    func testNewLineAndCapitalisation() {
        let out = TextCleanup.apply("hello new line world", replacements: replacements, trailingSpace: false)
        XCTAssertEqual(out, "hello\nWorld")
    }

    func testNewParagraphWithPunctuation() {
        let out = TextCleanup.apply("First point. New paragraph, second point.", replacements: replacements, trailingSpace: false)
        XCTAssertEqual(out, "First point.\n\nSecond point.")
    }

    func testTrailingSpace() {
        XCTAssertEqual(TextCleanup.apply("Hi.", replacements: [:], trailingSpace: true), "Hi. ")
        XCTAssertEqual(TextCleanup.apply("Hi new line", replacements: replacements, trailingSpace: true), "Hi\n")
    }
}

final class StoreTests: XCTestCase {
    func testAddListDelete() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = Store(directory: dir)
        store.add(text: "one", raw: "one", samples: [Float](repeating: 0, count: 16_000), latency: 0.1, app: "Notes", saveAudio: true)
        store.add(text: "two", raw: "two", samples: [], latency: 0.1, app: nil, saveAudio: false)
        let rows = store.list()
        XCTAssertEqual(rows.map(\.text), ["two", "one"])
        XCTAssertNil(rows[0].audio)
        XCTAssertEqual(rows[1].audio, "\(rows[1].id).wav")
        store.delete(rows[1])
        XCTAssertEqual(store.list().map(\.text), ["two"])
    }
}

final class WavTests: XCTestCase {
    func testHeader() {
        let d = Recorder.wav([0, 0.5, -0.5])
        XCTAssertEqual(d.count, 44 + 6)
        XCTAssertEqual(String(data: d.prefix(4), encoding: .ascii), "RIFF")
    }
}

final class HFFilterTests: XCTestCase {
    func testSkipsPackageWhenCompiledExists() {
        let top: Set = ["Decoder.mlmodelc", "Decoder.mlpackage", "Joint.mlpackage", "parakeet_vocab.json", ".gitattributes", "README.md"]
        XCTAssertTrue(HuggingFace.wanted("Decoder.mlmodelc", available: top))
        XCTAssertFalse(HuggingFace.wanted("Decoder.mlpackage", available: top))
        XCTAssertTrue(HuggingFace.wanted("Joint.mlpackage", available: top))
        XCTAssertTrue(HuggingFace.wanted("parakeet_vocab.json", available: top))
        XCTAssertFalse(HuggingFace.wanted(".gitattributes", available: top))
        XCTAssertFalse(HuggingFace.wanted("README.md", available: top))
    }
}

/// Downloads a real model from Hugging Face and transcribes with it.
/// Skipped unless GALAH_NETWORK_TESTS=1 (it fetches ~100 MB).
final class HuggingFaceIntegrationTests: XCTestCase {
    func testDownloadLoadTranscribe() async throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["GALAH_NETWORK_TESTS"] == "1")
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("pf-hf-\(UUID().uuidString)/model")
        defer { try? FileManager.default.removeItem(at: dir.deletingLastPathComponent()) }
        let model = CustomModel(repo: "FluidInference/parakeet-tdt-ctc-110m-coreml", subfolder: "", revision: "main", family: .tdtCtc110m)
        try await HuggingFace.download(model, to: dir) { _ in }
        XCTAssertTrue(ModelManager.looksComplete(dir))
        let models = try AsrModels.loadLocal(from: dir, version: model.family.version)
        let t = Transcriber()
        try await t.load(models)
        let text = try await t.transcribe([Float](repeating: 0, count: 32_000))
        XCTAssertEqual(text, "")  // silence in, nothing out
    }

    func testRejectsNonParakeetRepo() async {
        guard ProcessInfo.processInfo.environment["GALAH_NETWORK_TESTS"] == "1" else { return }
        let model = CustomModel(repo: "FluidInference/silero-vad-coreml", subfolder: "", revision: "main", family: .v3)
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("pf-hf-\(UUID().uuidString)")
        do {
            try await HuggingFace.download(model, to: dir) { _ in }
            XCTFail("expected an error")
        } catch {
            XCTAssertTrue(error.localizedDescription.contains("doesn’t look like a Parakeet"), "\(error)")
        }
    }
}
