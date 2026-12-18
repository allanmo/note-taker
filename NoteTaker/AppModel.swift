import AppKit
import Foundation
import Observation

struct LocaleOption: Identifiable, Hashable {
    let id: String
    let name: String
}

struct TranscriptLine: Identifiable, Equatable {
    let id = UUID()
    let stamp: String
    let text: String
}

@MainActor
@Observable
final class AppModel {
    // Estado mostrado na tela
    var session: SessionContext?
    var notes = ""
    var lines: [TranscriptLine] = []
    var volatileText = ""
    var mindMap: MindMap?
    var isRecording = false
    var isBusy = false
    var isUpdatingMap = false
    var status = "Escolha a pasta da sessão (Session N) para começar."
    var costText = ""
    var lastMapUpdate: Date?
    var everyMinutes: Double = 3
    var localeID = UserDefaults.standard.string(forKey: "localeID") ?? "en-US"
    /// Idiomas que a transcrição da Apple suporta neste Mac (carregados ao abrir o app).
    var availableLocales: [LocaleOption] = []
    /// Textos dos pontos que eram novos na atualização anterior (destaque mais fraco).
    var previouslyNew: Set<String> = []

    @ObservationIgnored let notesProxy = NotesEditorProxy()

    @ObservationIgnored private let engine = TranscriptionEngine()
    @ObservationIgnored private var summarizer: Summarizer?
    @ObservationIgnored private var writer: TranscriptWriter?
    @ObservationIgnored private var ticker: Task<Void, Never>?
    @ObservationIgnored private var saveNotesTask: Task<Void, Never>?
    @ObservationIgnored private var startDate = Date()
    @ObservationIgnored private var sentLines = 0
    @ObservationIgnored private var lastSentNotes = ""

    private static let vaultMBA = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Mobile Documents/iCloud~md~obsidian/Documents/vida/01 Carreira/MBA IESE", isDirectory: true)

    // MARK: - Idiomas

    func loadLocales() async {
        let locales = await TranscriptionEngine.supportedLocales()
        let pt = Locale(identifier: "pt-BR")
        availableLocales = locales
            .map { LocaleOption(id: $0.identifier(.bcp47), name: pt.localizedString(forIdentifier: $0.identifier) ?? $0.identifier) }
            .sorted { $0.name < $1.name }
        if !availableLocales.contains(where: { $0.id == localeID }),
           let en = availableLocales.first(where: { $0.id.hasPrefix("en") }) {
            localeID = en.id
        }
    }

    func localeChanged() {
        UserDefaults.standard.set(localeID, forKey: "localeID")
    }

    // MARK: - Sessão

    func chooseSession() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.prompt = "Usar esta sessão"
        panel.message = "Escolha a pasta Session N da aula"
        if let last = UserDefaults.standard.url(forKey: "lastSessionParent") {
            panel.directoryURL = last
        } else {
            panel.directoryURL = Self.vaultMBA
        }
        guard panel.runModal() == .OK, let url = panel.url else { return }
        UserDefaults.standard.set(url.deletingLastPathComponent(), forKey: "lastSessionParent")
        select(sessionDir: url)
    }

    func select(sessionDir: URL) {
        guard !isRecording else { return }
        let ctx = SessionContext(sessionDir: sessionDir)
        session = ctx
        notes = ctx.readNotes()
        lastSentNotes = ""
        lines = []
        volatileText = ""
        sentLines = 0
        mindMap = ctx.loadSavedMindMap()
        previouslyNew = []
        costText = ""
        status = mindMap == nil
            ? "Sessão pronta. Aperte Começar quando a aula iniciar."
            : "Retomando o mind map salvo hoje. Aperte Começar para continuar."
    }

    /// Chamado a cada mudança no painel de anotações: salva no Anotações.md (com 1 s de folga).
    func notesChanged() {
        guard let session else { return }
        saveNotesTask?.cancel()
        let text = notes
        saveNotesTask = Task {
            try? await Task.sleep(for: .seconds(1))
            if Task.isCancelled { return }
            session.saveNotes(text)
        }
    }

    // MARK: - Gravação

    func start() async {
        guard let session, !isRecording, !isBusy else { return }
        isBusy = true
        defer { isBusy = false }
        do {
            try session.prepare()
            writer = try TranscriptWriter(url: session.transcriptURL)

            if let key = Keychain.anthropicKey() {
                var log: [String] = []
                let material = session.loadMaterial { log.append($0) }
                summarizer = Summarizer(apiKey: key, title: session.title, material: material)
                status = material.isEmpty ? "Sem material da aula; o mind map sai só da fala e das suas notas." : log.joined(separator: " · ")
            } else {
                summarizer = nil
                status = "Chave da API não encontrada no Keychain: só a transcrição vai funcionar."
            }

            status = "Preparando o microfone…"
            startDate = Date()
            try await engine.start(
                localeID: localeID,
                onVolatile: { [weak self] text in self?.volatileText = text },
                onFinal: { [weak self] text in self?.addFinal(text) },
                onError: { [weak self] error in self?.status = "Erro na transcrição: \(error.localizedDescription)" }
            )
            isRecording = true
            status = summarizer == nil
                ? "Gravando (sem IA: chave da API não encontrada)."
                : "Gravando. O mind map atualiza a cada \(Int(everyMinutes)) min."
            startTicker()
        } catch {
            status = "Não consegui começar: \(error.localizedDescription)"
            writer?.close()
            writer = nil
        }
    }

    func stop() async {
        guard isRecording else { return }
        isRecording = false
        isBusy = true
        defer { isBusy = false }
        status = "Encerrando a transcrição…"
        ticker?.cancel()
        await ticker?.value
        ticker = nil
        await engine.stop()
        volatileText = ""
        writer?.close()
        writer = nil
        session?.saveNotes(notes)
        if summarizer != nil {
            status = "Fazendo a versão final do mind map…"
            await updateMindMap(final: true)
        }
        status = "Aula encerrada. Tudo salvo na pasta da sessão." + (costText.isEmpty ? "" : " Custo: \(costText).")
    }

    private func addFinal(_ text: String) {
        let t = Int(Date().timeIntervalSince(startDate))
        let stamp = String(format: "%02d:%02d:%02d", t / 3600, (t % 3600) / 60, t % 60)
        lines.append(TranscriptLine(stamp: stamp, text: text))
        volatileText = ""
        writer?.append(stamp: stamp, text: text)
    }

    private func startTicker() {
        guard summarizer != nil else { return }
        ticker = Task { [weak self] in
            while !Task.isCancelled {
                let minutes = self?.everyMinutes ?? 3
                try? await Task.sleep(for: .seconds(minutes * 60))
                if Task.isCancelled { break }
                await self?.updateMindMap(final: false)
            }
        }
    }

    // MARK: - Mind map

    func updateNow() async {
        await updateMindMap(final: false, force: true)
    }

    private func updateMindMap(final: Bool, force: Bool = false) async {
        guard let summarizer, let session, !isUpdatingMap else { return }
        let newLines = Array(lines.dropFirst(sentLines))
        let currentNotes = notes
        let nothingNew = newLines.isEmpty && currentNotes == lastSentNotes
        if nothingNew && !final && !force { return }
        if newLines.isEmpty && mindMap == nil && currentNotes.isEmpty { return }

        isUpdatingMap = true
        defer { isUpdatingMap = false }
        let transcript = newLines.map { "[\($0.stamp)] \($0.text)" }.joined(separator: "\n")
        do {
            let updated = try await summarizer.update(current: mindMap, newTranscript: transcript, notes: currentNotes, final: final)
            previouslyNew = Set((mindMap?.branches ?? []).flatMap(\.points).filter(\.isNew).map(\.text))
            mindMap = updated
            sentLines += newLines.count
            lastSentNotes = currentNotes
            lastMapUpdate = Date()
            session.save(mindMap: updated)
            costText = String(format: "US$ %.3f", summarizer.estimatedCost)
        } catch {
            status = "Falha ao atualizar o mind map (\(error.localizedDescription)). Tento de novo na próxima rodada."
        }
    }
}
