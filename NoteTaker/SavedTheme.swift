import Foundation

/// Um mapa já salvo, que pode ser retomado em outro dia pelo botão "Continuar tema…".
struct SavedTheme: Identifiable {
    let session: SessionContext
    let centralQuestion: String
    let topics: [String]
    let modified: Date

    var id: String { session.mindMapJSONURL.path }

    func matches(_ query: String) -> Bool {
        let words = query.split(separator: " ")
        let text = ([session.title, session.mode.label, centralQuestion] + topics).joined(separator: " ")
        return words.allSatisfy { text.localizedStandardContains($0) }
    }

    /// Procura os mapas salvos (arquivos ".mindmap ….json") nas pastas dadas, do mais recente para o mais antigo.
    /// - maxDepth: quantos níveis descer; nil = todos.
    static func find(in folders: [(url: URL, maxDepth: Int?)]) -> [SavedTheme] {
        let keys: Set<URLResourceKey> = [.isDirectoryKey, .contentModificationDateKey]
        var found: [String: SavedTheme] = [:]
        for folder in folders {
            guard let files = FileManager.default.enumerator(
                at: folder.url, includingPropertiesForKeys: Array(keys), options: [.skipsPackageDescendants]
            ) else { continue }
            for case let url as URL in files {
                let name = url.lastPathComponent
                let values = try? url.resourceValues(forKeys: keys)
                if values?.isDirectory == true {
                    // .obsidian, .git, .trash etc. não têm mapas do app.
                    let tooDeep = folder.maxDepth.map { files.level >= $0 } ?? false
                    if name.hasPrefix(".") || name == "node_modules" || tooDeep { files.skipDescendants() }
                    continue
                }
                guard let session = SessionContext(savedMap: url), let map = session.loadSavedMindMap(),
                      !map.branches.isEmpty || !map.centralQuestion.isEmpty else { continue }
                let theme = SavedTheme(session: session, centralQuestion: map.centralQuestion,
                                       topics: map.branches.map(\.topic),
                                       modified: values?.contentModificationDate ?? session.startDate)
                found[url.standardizedFileURL.path] = theme
            }
        }
        return found.values.sorted { $0.modified > $1.modified }
    }
}
