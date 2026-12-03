import FluidAudio
import Foundation

/// Runs Parakeet through FluidAudio (Core ML on the Apple Neural Engine).
actor Transcriber {
    private var asr: AsrManager?

    func load(_ models: AsrModels) async throws {
        let manager = AsrManager(config: .default)
        try await manager.loadModels(models)
        asr = manager
        _ = try? await transcribe(Array(repeating: 0, count: 16_000))  // warm up
    }

    func transcribe(_ samples: [Float]) async throws -> String {
        guard let asr else {
            throw NSError(domain: "Galah", code: 1, userInfo: [NSLocalizedDescriptionKey: "Model not loaded"])
        }
        // Parakeet needs about a second of context, so short clips are padded with silence.
        var audio = samples
        if audio.count < 16_000 { audio += Array(repeating: 0, count: 16_000 - audio.count) }
        var state = TdtDecoderState.make(decoderLayers: await asr.decoderLayerCount)
        let result = try await asr.transcribe(audio, decoderState: &state)
        return result.text.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
