// Fase 0 do note taker: transcreve o microfone ao vivo, 100% no Mac,
// e grava as frases finalizadas num arquivo .md (que o Obsidian mostra ao vivo).
//
// Fase 1: com --session, também mantém um resumo estruturado ao vivo com Claude.
//
// Uso:
//   Transcribe "<arquivo.md>" [--locale en-US]
//   Transcribe --session "<pasta Session N>" [--notes <arquivo.md>] [--every 4] [--no-ai]

import AVFoundation
import Foundation
import Speech

// MARK: - Argumentos

var args = Array(CommandLine.arguments.dropFirst())
func option(_ name: String) -> String? {
    guard let i = args.firstIndex(of: name), i + 1 < args.count else { return nil }
    let value = args[i + 1]
    args.removeSubrange(i...(i + 1))
    return value
}
func flag(_ name: String) -> Bool {
    guard let i = args.firstIndex(of: name) else { return false }
    args.remove(at: i)
    return true
}
let localeID = option("--locale") ?? "en-US"
let sessionPath = option("--session")
let notesPath = option("--notes")
let everyMinutes = Double(option("--every") ?? "4") ?? 4
let noAI = flag("--no-ai")

func log(_ s: String) { FileHandle.standardError.write((s + "\n").data(using: .utf8)!) }

// Modo sessão (--session): transcrição + resumo ao vivo dentro de "Session N/Claude generated".
// Modo simples (Fase 0): só a transcrição, no arquivo passado como argumento.
let session: SessionContext? = sessionPath.map {
    SessionContext(sessionDir: URL(fileURLWithPath: ($0 as NSString).expandingTildeInPath, isDirectory: true), notesPath: notesPath)
}
let outputURL: URL = {
    if let session { return session.transcriptURL }
    let df = DateFormatter()
    df.dateFormat = "yyyy-MM-dd HH'h'mm"
    let path = args.first ?? "Transcricao \(df.string(from: Date())).md"
    return URL(fileURLWithPath: (path as NSString).expandingTildeInPath)
}()
let store = TranscriptStore()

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

    /// Grava a frase e devolve "[hh:mm:ss] texto" para o resumidor.
    @discardableResult
    func append(_ text: String) -> String {
        let t = Int(Date().timeIntervalSince(start))
        let stamp = String(format: "%02d:%02d:%02d", t / 3600, (t % 3600) / 60, t % 60)
        let line = "**[\(stamp)]** \(text)\n\n"
        handle.write(line.data(using: .utf8)!)
        try? handle.synchronize()
        return "[\(stamp)] \(text)"
    }

    func close() { try? handle.close() }
}

// MARK: - Principal

@MainActor
func run() async throws {
    // 0. Sessão e resumidor (antes do microfone, para falhar cedo se faltar a chave)
    var summarizer: Summarizer?
    if let session {
        try session.prepare()
        log("📚 Sessão: \(session.title)")
        if noAI {
            log("   Resumo com IA desligado (--no-ai).")
        } else if let key = Keychain.anthropicKey() {
            let material = session.loadMaterial(log: log)
            summarizer = Summarizer(apiKey: key, context: session, material: material, store: store, log: log)
            log("   ✍️  Anotações: \(session.notesURL.lastPathComponent) · resumo a cada \(Int(everyMinutes)) min")
            log("   🧠 Resumo: \(session.summaryURL.lastPathComponent)")
        } else {
            log("   ⚠️  Chave da API não encontrada no Keychain (serviço \(Keychain.service)). Seguindo só com a transcrição.")
        }
    }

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

    // 6. Atualização periódica do resumo (uma de cada vez, nunca sobrepostas)
    let ticker: Task<Void, Never>? = summarizer.map { summarizer in
        Task {
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(everyMinutes * 60))
                if Task.isCancelled { break }
                await summarizer.update()
            }
        }
    }

    // 7. Resultados: provisórios no terminal, finais no .md
    for try await result in transcriber.results {
        let text = String(result.text.characters).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { continue }
        if result.isFinal {
            FileHandle.standardError.write("\r\u{1B}[K".data(using: .utf8)!)
            print(text)
            await store.append(writer.append(text))
        } else {
            let preview = text.count > 110 ? "…" + String(text.suffix(110)) : text
            FileHandle.standardError.write("\r\u{1B}[K\u{1B}[2m\(preview)\u{1B}[0m".data(using: .utf8)!)
        }
    }

    writer.close()
    log("✅ Transcrição salva em \(outputURL.path)")

    if let summarizer, let session {
        ticker?.cancel()
        await ticker?.value
        log("🧠 Fazendo a versão final do resumo…")
        await summarizer.update(final: true)
        log("✅ Resumo salvo em \(session.summaryURL.path)")
        log(String(format: "   Tokens: %d entrada, %d do cache, %d saída · custo estimado US$%.3f",
                   summarizer.inputTokens, summarizer.cachedTokens, summarizer.outputTokens, summarizer.estimatedCost))
    }
}

do {
    try await run()
} catch {
    log("Erro: \(error)")
    exit(1)
}
