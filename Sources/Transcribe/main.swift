// Fase 0 do note taker: transcreve o microfone ao vivo, 100% no Mac,
// e grava as frases finalizadas num arquivo .md (que o Obsidian mostra ao vivo).
//
// Uso: swift run Transcribe "<caminho/arquivo.md>" [--locale en-US]

import AVFoundation
import Foundation
import Speech

// MARK: - Argumentos

var args = Array(CommandLine.arguments.dropFirst())
var localeID = "en-US"
if let i = args.firstIndex(of: "--locale"), i + 1 < args.count {
    localeID = args[i + 1]
    args.removeSubrange(i...(i + 1))
}
let df = DateFormatter()
df.dateFormat = "yyyy-MM-dd HH'h'mm"
let outputPath = args.first ?? "Transcricao \(df.string(from: Date())).md"
let outputURL = URL(fileURLWithPath: (outputPath as NSString).expandingTildeInPath)

func log(_ s: String) { FileHandle.standardError.write((s + "\n").data(using: .utf8)!) }

// MARK: - Arquivo de saída (append + flush a cada frase final)

final class MarkdownWriter {
    private let handle: FileHandle
    let start = Date()

    init(url: URL) throws {
        let fm = FileManager.default
        if !fm.fileExists(atPath: url.path) {
            let header = "# Transcrição da aula\n\nInício: \(Date().formatted(date: .abbreviated, time: .shortened))\n\n"
            try header.write(to: url, atomically: true, encoding: .utf8)
        }
        handle = try FileHandle(forWritingTo: url)
        handle.seekToEndOfFile()
    }

    func append(_ text: String) {
        let t = Int(Date().timeIntervalSince(start))
        let stamp = String(format: "%02d:%02d:%02d", t / 3600, (t % 3600) / 60, t % 60)
        let line = "**[\(stamp)]** \(text)\n\n"
        handle.write(line.data(using: .utf8)!)
        try? handle.synchronize()
    }

    func close() { try? handle.close() }
}

// MARK: - Principal

@MainActor
func run() async throws {
    // 1. Idioma suportado?
    let wanted = Locale(identifier: localeID)
    guard let locale = await SpeechTranscriber.supportedLocale(equivalentTo: wanted) else {
        let list = await SpeechTranscriber.supportedLocales.map(\.identifier).sorted().joined(separator: ", ")
        log("Idioma \(localeID) não suportado. Suportados: \(list)")
        exit(1)
    }

    // 2. Transcritor on-device com resultados provisórios (volatile) para o terminal
    let transcriber = SpeechTranscriber(
        locale: locale,
        transcriptionOptions: [],
        reportingOptions: [.volatileResults],
        attributeOptions: []
    )

    // 3. Baixa o modelo de fala da Apple se ainda não estiver no Mac
    if let request = try await AssetInventory.assetInstallationRequest(supporting: [transcriber]) {
        log("Baixando o modelo de fala da Apple (só na primeira vez)…")
        try await request.downloadAndInstall()
    }

    let analyzer = SpeechAnalyzer(modules: [transcriber])
    guard let targetFormat = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [transcriber]) else {
        log("Não consegui obter o formato de áudio do analisador.")
        exit(1)
    }

    let (inputSequence, inputBuilder) = AsyncStream<AnalyzerInput>.makeStream()
    try await analyzer.start(inputSequence: inputSequence)

    // 4. Microfone → conversão de formato → analisador
    let engine = AVAudioEngine()
    let inputNode = engine.inputNode
    let inFormat = inputNode.outputFormat(forBus: 0)
    guard let converter = AVAudioConverter(from: inFormat, to: targetFormat) else {
        log("Não consegui criar o conversor de áudio (\(inFormat) → \(targetFormat)).")
        exit(1)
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
            inputBuilder.yield(AnalyzerInput(buffer: out))
        }
    }
    engine.prepare()
    try engine.start()

    let writer = try MarkdownWriter(url: outputURL)
    log("🎙️  Gravando em: \(outputURL.path)")
    log("   Idioma: \(locale.identifier). Ctrl+C para encerrar.\n")

    // 5. Ctrl+C encerra com calma: finaliza o que ainda está no buffer
    signal(SIGINT, SIG_IGN)
    let sigint = DispatchSource.makeSignalSource(signal: SIGINT, queue: .main)
    sigint.setEventHandler {
        log("\n⏹  Encerrando…")
        engine.stop()
        inputNode.removeTap(onBus: 0)
        inputBuilder.finish()
        Task {
            try? await analyzer.finalizeAndFinishThroughEndOfInput()
        }
    }
    sigint.resume()

    // 6. Resultados: provisórios no terminal, finais no .md
    for try await result in transcriber.results {
        let text = String(result.text.characters).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { continue }
        if result.isFinal {
            FileHandle.standardError.write("\r\u{1B}[K".data(using: .utf8)!)
            print(text)
            writer.append(text)
        } else {
            let preview = text.count > 110 ? "…" + String(text.suffix(110)) : text
            FileHandle.standardError.write("\r\u{1B}[K\u{1B}[2m\(preview)\u{1B}[0m".data(using: .utf8)!)
        }
    }

    writer.close()
    log("✅ Transcrição salva em \(outputURL.path)")
}

do {
    try await run()
} catch {
    log("Erro: \(error)")
    exit(1)
}
