import Foundation
import PDFKit

/// Arquivos de uma sessão de aula no vault:
///   <Session N>/Anotações.md        suas anotações (escritas no app)
///   <Session N>/Claude generated/   Case Resume pré-aula + transcrição e mind map
struct SessionContext {
    let sessionDir: URL
    let outputDir: URL
    let transcriptURL: URL
    let mindMapURL: URL
    let mindMapJSONURL: URL
    let notesURL: URL
    let title: String

    /// Limite de material enviado à IA (~60 mil tokens). Se passar, avisa.
    static let maxMaterialChars = 240_000

    init(sessionDir: URL) {
        self.sessionDir = sessionDir
        outputDir = sessionDir.appendingPathComponent("Claude generated", isDirectory: true)
        let df = DateFormatter()
        df.dateFormat = "dd-MM-yy"
        let date = df.string(from: Date())
        let session = sessionDir.lastPathComponent
        let course = sessionDir.deletingLastPathComponent().lastPathComponent
            .replacingOccurrences(of: " - TF", with: "")
            .replacingOccurrences(of: " - NRB", with: "")
        title = "\(course) — \(session)"
        transcriptURL = outputDir.appendingPathComponent("Transcrição da aula (\(session)) - \(date).md")
        mindMapURL = outputDir.appendingPathComponent("Mind map da aula (\(session)) - \(date).md")
        // Arquivo oculto (o Obsidian ignora) para retomar o mind map se o app for reaberto.
        mindMapJSONURL = outputDir.appendingPathComponent(".mindmap (\(session)) - \(date).json")
        notesURL = sessionDir.appendingPathComponent("Anotações.md")
    }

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
        try? mindMap.markdown(title: title).write(to: mindMapURL, atomically: true, encoding: .utf8)
        if let data = try? JSONEncoder().encode(mindMap) {
            try? data.write(to: mindMapJSONURL, options: .atomic)
        }
    }

    /// Material da aula: prefere os resumos pré-aula (.md em Claude generated);
    /// se não houver, extrai o texto dos PDFs da sessão.
    func loadMaterial(log: (String) -> Void) -> String {
        let fm = FileManager.default
        var parts: [String] = []

        let ownPrefixes = ["Transcrição da aula", "Resumo ao vivo", "Mind map da aula", "Resumo final", "_", "."]
        if let files = try? fm.contentsOfDirectory(at: outputDir, includingPropertiesForKeys: nil) {
            for f in files.sorted(by: { $0.lastPathComponent < $1.lastPathComponent })
            where f.pathExtension == "md" && !ownPrefixes.contains(where: { f.lastPathComponent.hasPrefix($0) }) {
                if let text = try? String(contentsOf: f, encoding: .utf8) {
                    parts.append("### Resumo pré-aula: \(f.lastPathComponent)\n\n\(text)")
                    log("Contexto: \(f.lastPathComponent)")
                }
            }
        }

        if parts.isEmpty, let files = try? fm.contentsOfDirectory(at: sessionDir, includingPropertiesForKeys: nil) {
            for f in files.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) where f.pathExtension.lowercased() == "pdf" {
                if let doc = PDFDocument(url: f), let text = doc.string, !text.isEmpty {
                    parts.append("### Material: \(f.lastPathComponent)\n\n\(text)")
                    log("Material (PDF): \(f.lastPathComponent)")
                } else {
                    log("Não consegui ler \(f.lastPathComponent) (pode estar só no iCloud).")
                }
            }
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
        if !FileManager.default.fileExists(atPath: url.path) {
            let header = "# Transcrição da aula\n\nInício: \(Date().formatted(date: .abbreviated, time: .shortened))\n\n"
            try header.write(to: url, atomically: true, encoding: .utf8)
        }
        handle = try FileHandle(forWritingTo: url)
        handle.seekToEndOfFile()
    }

    func append(stamp: String, text: String) {
        handle.write("**[\(stamp)]** \(text)\n\n".data(using: .utf8)!)
        try? handle.synchronize()
    }

    func close() { try? handle.close() }
}
