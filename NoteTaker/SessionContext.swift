import Foundation
import PDFKit

/// Onde ficam os arquivos de uma sessão de uso do app.
///
/// Aula:   <Session N>/Anotações.md e <Session N>/Claude generated/ (Case Resume, transcrição, mind map)
/// Estudo e Reflexão: na pasta escolhida, com data e hora no nome
///   ("Reflexão 21-12-26 14h23 - Mind map.md", "- Transcrição.md", "- Anotações.md")
struct SessionContext {
    let mode: UsageMode
    let sessionDir: URL
    let outputDir: URL
    let transcriptURL: URL
    let mindMapURL: URL
    let mindMapJSONURL: URL
    let notesURL: URL
    let title: String
    /// Quando o tema começou (o dia que está no nome dos arquivos).
    let startDate: Date

    /// Limite de material enviado à IA (~60 mil tokens). Se passar, avisa.
    static let maxMaterialChars = 240_000

    /// Nomes dos arquivos que o próprio app escreve (não entram como material).
    static let ownFileMarkers = ["Transcrição da aula", "Resumo ao vivo", "Mind map da aula", "Resumo final",
                                 " - Transcrição", " - Mind map", " - Anotações", "Anotações.md"]

    /// Sessão nova, começando agora.
    init(sessionDir: URL, mode: UsageMode) {
        let now = Date()
        self.init(sessionDir: sessionDir, mode: mode, sessionName: sessionDir.lastPathComponent,
                  stamp: Self.stampFormatter(mode).string(from: now), startDate: now)
    }

    /// Sessão já existente, a partir do arquivo oculto do mapa. Os nomes dos arquivos continuam os originais.
    /// Devolve nil se o nome não for de um mapa do app.
    init?(savedMap url: URL) {
        let prefix = ".mindmap "
        let name = url.lastPathComponent
        guard name.hasPrefix(prefix), url.pathExtension == "json" else { return nil }
        let stem = String(name.dropFirst(prefix.count).dropLast(".json".count))
        let folder = url.deletingLastPathComponent()

        // Aula: "(Session N) - dd-MM-yy", dentro de <Session N>/Claude generated
        if stem.hasPrefix("(") {
            let stamp = String(stem.suffix(8))
            let rest = stem.dropLast(8)
            guard rest.hasSuffix(") - "), let date = Self.stampFormatter(.aula).date(from: stamp) else { return nil }
            self.init(sessionDir: folder.deletingLastPathComponent(), mode: .aula,
                      sessionName: String(rest.dropFirst().dropLast(4)), stamp: stamp, startDate: date)
            return
        }
        // Estudo e Reflexão: "<modo> dd-MM-yy HHhmm", na própria pasta
        for mode in UsageMode.allCases where mode != .aula && stem.hasPrefix(mode.label + " ") {
            let stamp = String(stem.dropFirst(mode.label.count + 1))
            guard let date = Self.stampFormatter(mode).date(from: stamp) else { return nil }
            self.init(sessionDir: folder, mode: mode, sessionName: folder.lastPathComponent, stamp: stamp, startDate: date)
            return
        }
        return nil
    }

    private init(sessionDir: URL, mode: UsageMode, sessionName session: String, stamp: String, startDate: Date) {
        self.mode = mode
        self.sessionDir = sessionDir
        self.startDate = startDate

        if mode == .aula {
            outputDir = sessionDir.appendingPathComponent("Claude generated", isDirectory: true)
            let course = sessionDir.deletingLastPathComponent().lastPathComponent
                .replacingOccurrences(of: " - TF", with: "")
                .replacingOccurrences(of: " - NRB", with: "")
            title = "\(course) — \(session)"
            transcriptURL = outputDir.appendingPathComponent("Transcrição da aula (\(session)) - \(stamp).md")
            mindMapURL = outputDir.appendingPathComponent("Mind map da aula (\(session)) - \(stamp).md")
            // Arquivo oculto (o Obsidian ignora) para retomar o mind map se o app for reaberto.
            mindMapJSONURL = outputDir.appendingPathComponent(".mindmap (\(session)) - \(stamp).json")
            notesURL = sessionDir.appendingPathComponent("Anotações.md")
        } else {
            outputDir = sessionDir
            let base = "\(mode.label) \(stamp)"
            title = mode == .estudo ? "\(session) (\(base))" : base
            transcriptURL = sessionDir.appendingPathComponent("\(base) - Transcrição.md")
            mindMapURL = sessionDir.appendingPathComponent("\(base) - Mind map.md")
            mindMapJSONURL = sessionDir.appendingPathComponent(".mindmap \(base).json")
            notesURL = sessionDir.appendingPathComponent("\(base) - Anotações.md")
        }
    }

    private static func stampFormatter(_ mode: UsageMode) -> DateFormatter {
        let df = DateFormatter()
        df.locale = Locale(identifier: "en_US_POSIX")
        df.dateFormat = mode == .aula ? "dd-MM-yy" : "dd-MM-yy HH'h'mm"
        return df
    }

    /// O tema começou em um dia anterior a hoje.
    var startedOnEarlierDay: Bool { !Calendar.current.isDateInToday(startDate) }

    func prepare() throws {
        try FileManager.default.createDirectory(at: outputDir, withIntermediateDirectories: true)
    }

    func readNotes() -> String {
        (try? String(contentsOf: notesURL, encoding: .utf8)) ?? ""
    }

    func saveNotes(_ text: String) {
        try? text.write(to: notesURL, atomically: true, encoding: .utf8)
    }

    func loadSavedMindMap() -> MindMap? {
        guard let data = try? Data(contentsOf: mindMapJSONURL) else { return nil }
        return try? JSONDecoder().decode(MindMap.self, from: data)
    }

    func save(mindMap: MindMap) {
        try? mindMap.markdown(title: title, mode: mode).write(to: mindMapURL, atomically: true, encoding: .utf8)
        if let data = try? JSONEncoder().encode(mindMap) {
            try? data.write(to: mindMapJSONURL, options: .atomic)
        }
    }

    /// O mapa .md é reescrito a cada leitura. Se ele foi editado à mão no Obsidian desde a última
    /// gravação do app, guarda uma cópia antes de continuar. Devolve o nome da cópia, se fez uma.
    func backUpEditedMarkdown() throws -> String? {
        guard let map = loadSavedMindMap(),
              let current = try? String(contentsOf: mindMapURL, encoding: .utf8),
              current != map.markdown(title: title, mode: mode) else { return nil }
        let df = DateFormatter()
        df.locale = Locale(identifier: "en_US_POSIX")
        df.dateFormat = "dd-MM-yy HH'h'mm'm'ss"
        let stem = mindMapURL.deletingPathExtension().lastPathComponent
        let copy = outputDir.appendingPathComponent("\(stem) (cópia de \(df.string(from: Date()))).md")
        try current.write(to: copy, atomically: true, encoding: .utf8)
        return copy.lastPathComponent
    }

    /// Material de contexto:
    /// - Aula: os resumos pré-aula (.md em Claude generated); sem eles, o texto dos PDFs da sessão.
    /// - Estudo: as notas .md e os PDFs da pasta escolhida.
    /// - Reflexão: nenhum.
    func loadMaterial(log: @escaping (String) -> Void) -> String {
        let fm = FileManager.default
        var parts: [String] = []

        func isOwn(_ url: URL) -> Bool {
            let name = url.lastPathComponent
            return name.hasPrefix(".") || name.hasPrefix("_") || Self.ownFileMarkers.contains { name.contains($0) }
        }
        func markdownFiles(in dir: URL, label: String) {
            guard let files = try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil) else { return }
            for f in files.sorted(by: { $0.lastPathComponent < $1.lastPathComponent })
            where f.pathExtension == "md" && !isOwn(f) {
                if let text = try? String(contentsOf: f, encoding: .utf8) {
                    parts.append("### \(label): \(f.lastPathComponent)\n\n\(text)")
                    log("Contexto: \(f.lastPathComponent)")
                }
            }
        }
        func pdfFiles(in dir: URL) {
            guard let files = try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil) else { return }
            for f in files.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) where f.pathExtension.lowercased() == "pdf" {
                if let doc = PDFDocument(url: f), let text = doc.string, !text.isEmpty {
                    parts.append("### Material: \(f.lastPathComponent)\n\n\(text)")
                    log("Material (PDF): \(f.lastPathComponent)")
                } else {
                    log("Não consegui ler \(f.lastPathComponent) (pode estar só no iCloud).")
                }
            }
        }

        switch mode {
        case .aula:
            markdownFiles(in: outputDir, label: "Resumo pré-aula")
            if parts.isEmpty { pdfFiles(in: sessionDir) }
        case .estudo:
            markdownFiles(in: sessionDir, label: "Nota")
            pdfFiles(in: sessionDir)
        case .reflexao:
            break
        }

        var material = parts.joined(separator: "\n\n---\n\n")
        if material.count > Self.maxMaterialChars {
            log("Material grande: usando só os primeiros \(Self.maxMaterialChars) caracteres.")
            material = String(material.prefix(Self.maxMaterialChars))
        }
        return material
    }
}

/// Grava a transcrição (frases finalizadas, com horário) no .md da sessão.
final class TranscriptWriter {
    private let handle: FileHandle

    init(url: URL) throws {
        let isContinuation = FileManager.default.fileExists(atPath: url.path)
        if !isContinuation {
            let header = "# Transcrição da aula\n\nInício: \(Date().formatted(date: .abbreviated, time: .shortened))\n\n"
            try header.write(to: url, atomically: true, encoding: .utf8)
        }
        handle = try FileHandle(forWritingTo: url)
        handle.seekToEndOfFile()
        // Os horários das falas recomeçam do zero a cada gravação: cada uma ganha a sua seção, com a data.
        if isContinuation {
            let when = Date().formatted(date: .abbreviated, time: .shortened)
            handle.write("\n## Continuação: \(when)\n\n".data(using: .utf8)!)
        }
    }

    func append(stamp: String, text: String) {
        handle.write("**[\(stamp)]** \(text)\n\n".data(using: .utf8)!)
        try? handle.synchronize()
    }

    func close() { try? handle.close() }
}
