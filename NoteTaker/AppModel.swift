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
    var status = "Escolha o modo e a pasta para começar."
    var costText = ""
    var lastMapUpdate: Date?
    /// Aula, Estudo ou Reflexão.
    var mode: UsageMode = UsageMode(rawValue: UserDefaults.standard.string(forKey: "mode") ?? "") ?? .aula
    /// De quanto em quanto tempo a IA lê a fala nova (segundos). Guardado por modo.
    var intervalSeconds: Double = AppModel.savedInterval(for: UsageMode(rawValue: UserDefaults.standard.string(forKey: "mode") ?? "") ?? .aula)
    /// Custo médio medido de uma leitura (US$); antes da primeira, usa a estimativa padrão.
    var costPerUpdate: Double = AppModel.defaultCostPerUpdate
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
    @ObservationIgnored private var updateCount = 0

    private static let vaultRoot = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Mobile Documents/iCloud~md~obsidian/Documents/vida", isDirectory: true)
    private static let vaultMBA = vaultRoot.appendingPathComponent("01 Carreira/MBA IESE", isDirectory: true)

    /// Estimativa de uma leitura com Haiku 5.5 (~4 mil tokens de entrada e ~2,5 mil de saída).
    static let defaultCostPerUpdate = 0.0017
    static let intervalOptions: [Double] = [30, 60, 120, 180, 300, 600]

    static func savedInterval(for mode: UsageMode) -> Double {
        let v = UserDefaults.standard.double(forKey: "interval.\(mode.rawValue)")
        return v > 0 ? v : mode.defaultInterval
    }

    static func intervalLabel(_ seconds: Double) -> String {
        seconds < 60 ? "\(Int(seconds)) s" : "\(Int(seconds / 60)) min"
    }

    /// Custo estimado por hora no intervalo escolhido (se houver fala o tempo todo).
    var costPerHour: Double { 3600 / intervalSeconds * costPerUpdate }

    func intervalChanged() {
        UserDefaults.standard.set(intervalSeconds, forKey: "interval.\(mode.rawValue)")
        if isRecording { status = "A IA agora lê a cada \(Self.intervalLabel(intervalSeconds))." }
    }

    func modeChanged() {
        guard !isRecording else { return }
        UserDefaults.standard.set(mode.rawValue, forKey: "mode")
        intervalSeconds = Self.savedInterval(for: mode)
        session = nil
        notes = ""
        lines = []
        volatileText = ""
        mindMap = nil
        previouslyNew = []
        costText = ""
        lastMapUpdate = nil
        status = mode == .aula ? "Escolha a pasta da sessão (Session N) para começar." : "Escolha a pasta onde salvar para começar."
    }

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
        panel.canCreateDirectories = true
        panel.prompt = mode == .aula ? "Usar esta sessão" : "Usar esta pasta"
        panel.message = mode.chooseFolderMessage
        let key = "lastFolder.\(mode.rawValue)"
        if let last = UserDefaults.standard.url(forKey: key) {
            panel.directoryURL = last
        } else {
            panel.directoryURL = mode == .aula ? Self.vaultMBA : Self.vaultRoot
        }
        guard panel.runModal() == .OK, let url = panel.url else { return }
        UserDefaults.standard.set(mode == .aula ? url.deletingLastPathComponent() : url, forKey: key)
        select(sessionDir: url)
    }

    func select(sessionDir: URL) {
        guard !isRecording else { return }
        let ctx = SessionContext(sessionDir: sessionDir, mode: mode)
        session = ctx
        notes = ctx.readNotes()
        lastSentNotes = ""
        lines = []
        volatileText = ""
        sentLines = 0
        updateCount = 0
        mindMap = ctx.loadSavedMindMap()
        previouslyNew = []
        costText = ""
        lastMapUpdate = nil
        costPerUpdate = Self.defaultCostPerUpdate
        status = mindMap == nil
            ? mode.readyMessage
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
                summarizer = Summarizer(apiKey: key, title: session.title, material: material, mode: mode)
                status = log.joined(separator: " · ")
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
                : "Gravando. A IA lê a cada \(Self.intervalLabel(intervalSeconds)) (≈ \(String(format: "US$ %.2f", costPerHour))/hora)."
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
        status = "Encerrado. Tudo salvo na pasta escolhida." + (costText.isEmpty ? "" : " Custo: \(costText).")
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
        // Confere a cada 5 s se já passou o intervalo: assim mudar o intervalo vale na hora.
        ticker = Task { [weak self] in
            var lastRun = Date()
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(5))
                if Task.isCancelled { break }
                guard let self else { break }
                if Date().timeIntervalSince(lastRun) >= self.intervalSeconds {
                    lastRun = Date()
                    await self.updateMindMap(final: false)
                }
            }
        }
    }

    // MARK: - Mind map

    func updateNow() async {
        await updateMindMap(final: false, force: true)
    }

    /// Botão "Organizar mapa": revisão de limpeza (funde duplicados, reagrupa).
    func consolidateNow() async {
        await updateMindMap(final: false, force: true, consolidate: true)
    }

    /// A cada quantas leituras a IA faz sozinha uma revisão de limpeza.
    static let consolidateEvery = 5

    private func updateMindMap(final: Bool, force: Bool = false, consolidate: Bool = false) async {
        guard let summarizer, let session, !isUpdatingMap else { return }
        let newLines = Array(lines.dropFirst(sentLines))
        let currentNotes = notes
        let nothingNew = newLines.isEmpty && currentNotes == lastSentNotes
        if nothingNew && !final && !force { return }
        if newLines.isEmpty && mindMap == nil && currentNotes.isEmpty { return }
        // Revisão de limpeza automática a cada N leituras (o mapa cresce e tende a repetir pontos).
        updateCount += 1
        let cleanUp = consolidate || (mindMap != nil && updateCount % Self.consolidateEvery == 0)

        isUpdatingMap = true
        defer { isUpdatingMap = false }
        let transcript = newLines.map { "[\($0.stamp)] \($0.text)" }.joined(separator: "\n")
        do {
            if cleanUp && !final { status = "Organizando o mapa (juntando pontos repetidos)…" }
            let updated = try await summarizer.update(current: mindMap, newTranscript: transcript, notes: currentNotes,
                                                      final: final, consolidate: cleanUp)
            if cleanUp && !final { status = "Mapa organizado." }
            previouslyNew = Set((mindMap?.branches ?? []).flatMap(\.points).filter(\.isNew).map(\.text))
            mindMap = updated
            sentLines += newLines.count
            lastSentNotes = currentNotes
            lastMapUpdate = Date()
            session.save(mindMap: updated)
            costText = String(format: "US$ %.3f", summarizer.estimatedCost)
            if let measured = summarizer.costPerUpdate { costPerUpdate = measured }
        } catch {
            status = "Falha ao atualizar o mind map (\(error.localizedDescription)). Tento de novo na próxima rodada."
        }
    }
}
