import AVFoundation
import Foundation
import Speech

/// Microfone → SpeechAnalyzer/SpeechTranscriber (100% no Mac, sem custo).
@MainActor
final class TranscriptionEngine {
    enum EngineError: LocalizedError {
        case unsupportedLocale(String)
        case noAudioFormat
        case noConverter

        var errorDescription: String? {
            switch self {
            case .unsupportedLocale(let id): return "Idioma \(id) não suportado pela transcrição da Apple."
            case .noAudioFormat: return "Não consegui obter o formato de áudio do transcritor."
            case .noConverter: return "Não consegui converter o áudio do microfone."
            }
        }
    }

    static func supportedLocales() async -> [Locale] {
        await SpeechTranscriber.supportedLocales
    }

    private var audioEngine: AVAudioEngine?
    private var analyzer: SpeechAnalyzer?
    private var inputBuilder: AsyncStream<AnalyzerInput>.Continuation?
    private var resultsTask: Task<Void, Never>?

    func start(
        localeID: String,
        onVolatile: @escaping (String) -> Void,
        onFinal: @escaping (String) -> Void,
        onError: @escaping (Error) -> Void
    ) async throws {
        guard let locale = await SpeechTranscriber.supportedLocale(equivalentTo: Locale(identifier: localeID)) else {
            throw EngineError.unsupportedLocale(localeID)
        }
        let transcriber = SpeechTranscriber(
            locale: locale,
            transcriptionOptions: [],
            reportingOptions: [.volatileResults],
            attributeOptions: []
        )
        if let request = try await AssetInventory.assetInstallationRequest(supporting: [transcriber]) {
            try await request.downloadAndInstall()
        }

        let analyzer = SpeechAnalyzer(modules: [transcriber])
        guard let targetFormat = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [transcriber]) else {
            throw EngineError.noAudioFormat
        }
        let (inputSequence, builder) = AsyncStream<AnalyzerInput>.makeStream()
        try await analyzer.start(inputSequence: inputSequence)

        let audioEngine = AVAudioEngine()
        try Self.installTap(on: audioEngine.inputNode, targetFormat: targetFormat, builder: builder)
        audioEngine.prepare()
        try audioEngine.start()

        self.audioEngine = audioEngine
        self.analyzer = analyzer
        self.inputBuilder = builder

        resultsTask = Task {
            do {
                for try await result in transcriber.results {
                    let text = String(result.text.characters).trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !text.isEmpty else { continue }
                    if result.isFinal { onFinal(text) } else { onVolatile(text) }
                }
            } catch {
                onError(error)
            }
        }
    }

    /// Para o microfone e espera o transcritor entregar o último trecho.
    func stop() async {
        audioEngine?.stop()
        audioEngine?.inputNode.removeTap(onBus: 0)
        inputBuilder?.finish()
        try? await analyzer?.finalizeAndFinishThroughEndOfInput()
        await resultsTask?.value
        audioEngine = nil
        analyzer = nil
        inputBuilder = nil
        resultsTask = nil
    }

    /// O tap roda na thread de áudio, por isso fica fora do MainActor.
    nonisolated private static func installTap(
        on inputNode: AVAudioInputNode,
        targetFormat: AVAudioFormat,
        builder: AsyncStream<AnalyzerInput>.Continuation
    ) throws {
        let inFormat = inputNode.outputFormat(forBus: 0)
        guard let converter = AVAudioConverter(from: inFormat, to: targetFormat) else {
            throw EngineError.noConverter
        }
        inputNode.installTap(onBus: 0, bufferSize: 4096, format: inFormat) { buffer, _ in
            let ratio = targetFormat.sampleRate / inFormat.sampleRate
            let capacity = AVAudioFrameCount(Double(buffer.frameLength) * ratio) + 1024
            guard let out = AVAudioPCMBuffer(pcmFormat: targetFormat, frameCapacity: capacity) else { return }
            var consumed = false
            var error: NSError?
            converter.convert(to: out, error: &error) { _, status in
                if consumed {
                    status.pointee = .noDataNow
                    return nil
                }
                consumed = true
                status.pointee = .haveData
                return buffer
            }
            if error == nil, out.frameLength > 0 {
                builder.yield(AnalyzerInput(buffer: out))
            }
        }
    }
}
