import Foundation
import PDFKit

/// Arquivos de uma sessão de aula no vault:
///   <Session N>/                   material (PDFs) e Anotações.md
///   <Session N>/Claude generated/  Case Resume pré-aula + saídas do note taker
struct SessionContext {
    let sessionDir: URL
    let outputDir: URL
    let transcriptURL: URL
    let summaryURL: URL
    let notesURL: URL
    let title: String

    /// Limite de material enviado à IA (~60 mil tokens). Se passar, avisa no terminal.
    static let maxMaterialChars = 240_000

    init(sessionDir: URL, notesPath: String?) {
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
        summaryURL = outputDir.appendingPathComponent("Resumo ao vivo (\(session)) - \(date).md")
        if let notesPath {
            notesURL = URL(fileURLWithPath: (notesPath as NSString).expandingTildeInPath)
        } else {
            notesURL = sessionDir.appendingPathComponent("Anotações.md")
        }
    }

    func prepare() throws {
        try FileManager.default.createDirectory(at: outputDir, withIntermediateDirectories: true)
    }

    /// Suas anotações ao vivo (relidas a cada atualização).
    func readNotes() -> String {
        (try? String(contentsOf: notesURL, encoding: .utf8)) ?? ""
    }

    /// Material da aula: prefere os resumos pré-aula (.md em Claude generated);
    /// se não houver, extrai o texto dos PDFs da sessão.
    func loadMaterial(log: (String) -> Void) -> String {
        let fm = FileManager.default
        var parts: [String] = []

        let ownPrefixes = ["Transcrição da aula", "Resumo ao vivo", "Resumo final", "_"]
        if let files = try? fm.contentsOfDirectory(at: outputDir, includingPropertiesForKeys: nil) {
            for f in files.sorted(by: { $0.lastPathComponent < $1.lastPathComponent })
            where f.pathExtension == "md" && !ownPrefixes.contains(where: { f.lastPathComponent.hasPrefix($0) }) {
                if let text = try? String(contentsOf: f, encoding: .utf8) {
                    parts.append("### Resumo pré-aula: \(f.lastPathComponent)\n\n\(text)")
                    log("   📄 Contexto: \(f.lastPathComponent)")
                }
            }
        }

        if parts.isEmpty, let files = try? fm.contentsOfDirectory(at: sessionDir, includingPropertiesForKeys: nil) {
            for f in files.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) where f.pathExtension.lowercased() == "pdf" {
                if let doc = PDFDocument(url: f), let text = doc.string, !text.isEmpty {
                    parts.append("### Material: \(f.lastPathComponent)\n\n\(text)")
                    log("   📄 Material (PDF): \(f.lastPathComponent)")
                } else {
                    log("   ⚠️  Não consegui ler \(f.lastPathComponent) (pode estar só no iCloud; abra no Finder para baixar).")
                }
            }
        }

        var material = parts.joined(separator: "\n\n---\n\n")
        if material.count > Self.maxMaterialChars {
            log("   ⚠️  Material grande (\(material.count) caracteres); usando só os primeiros \(Self.maxMaterialChars).")
            material = String(material.prefix(Self.maxMaterialChars))
        }
        if material.isEmpty { log("   (Sem material nem resumo pré-aula nesta sessão.)") }
        return material
    }
}
