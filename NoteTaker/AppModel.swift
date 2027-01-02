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

    /// Mapas salvos, para a janela "Continuar tema…".
    var savedThemes: [SavedTheme] = []
    var isLoadingThemes = false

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
    /// Anotações como foram abertas; enquanto nada for digitado, o arquivo não é tocado.
    @ObservationIgnored private var loadedNotes = ""
    @ObservationIgnored private var notesDirty = false
    /// Dia desta gravação ("02/01") quando ela continua um tema de outro dia; senão, nil.
    @ObservationIgnored private var continuationDay: String?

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

    /// Trocar de sessão no meio de uma gravação ou leitura misturaria os mapas.
    var canSwitchSession: Bool { !isRecording && !isBusy && !isUpdatingMap }

    func modeChanged() {
        // Ao continuar um tema, o modo muda junto com a sessão: não há o que limpar.
        guard canSwitchSession, mode != session?.mode else { return }
        flushNotes()
        UserDefaults.standard.set(mode.rawValue, forKey: "mode")
        intervalSeconds = Self.savedInterval(for: mode)
        session = nil
        summarizer = nil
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
        guard canSwitchSession else { return }
        let ctx = SessionContext(sessionDir: sessionDir, mode: mode)
        load(ctx, map: ctx.loadSavedMindMap())
        status = mindMap == nil
            ? mode.readyMessage
            : "Retomando o mind map salvo hoje. Aperte Começar para continuar."
    }

    private func load(_ ctx: SessionContext, map: MindMap?) {
        flushNotes()
        session = ctx
        summarizer = nil
        continuationDay = nil
        notes = ctx.readNotes()
        loadedNotes = notes
        notesDirty = false
        lastSentNotes = ""
        lines = []
        volatileText = ""
        sentLines = 0
        updateCount = 0
        mindMap = map
        previouslyNew = []
        costText = ""
        lastMapUpdate = nil
        costPerUpdate = Self.defaultCostPerUpdate
    }

    // MARK: - Continuar um tema salvo

    func loadSavedThemes() async {
        isLoadingThemes = true
        defer { isLoadingThemes = false }
        // O vault inteiro, mais as pastas usadas fora dele (só 3 níveis, para não varrer o disco).
        let defaults = UserDefaults.standard
        let used = (defaults.stringArray(forKey: "foldersOutsideVault") ?? []).map { URL(fileURLWithPath: $0) }
            + UsageMode.allCases.compactMap { defaults.url(forKey: "lastFolder.\($0.rawValue)") }
        var folders: [(url: URL, maxDepth: Int?)] = [(Self.vaultRoot, nil)]
        for url in used where !Self.isInVault(url) { folders.append((url, 3)) }
        let search = folders
        savedThemes = await Task.detached { SavedTheme.find(in: search) }.value
    }

    private static func isInVault(_ url: URL) -> Bool {
        (url.standardizedFileURL.path + "/").hasPrefix(vaultRoot.standardizedFileURL.path + "/")
    }

    /// Reabre um mapa salvo, com as anotações dele. A próxima gravação continua nos mesmos arquivos.
    func continueTheme(_ theme: SavedTheme) {
        guard canSwitchSession else { return }
        let ctx = theme.session
        guard let map = ctx.loadSavedMindMap() else {
            status = "Não consegui abrir o mapa salvo de \(ctx.title)."
            return
        }
        if mode != ctx.mode {
            mode = ctx.mode
            UserDefaults.standard.set(mode.rawValue, forKey: "mode")
            intervalSeconds = Self.savedInterval(for: mode)
        }
        load(ctx, map: map.withoutHighlights())
        lastSentNotes = notes // o mapa salvo já leva em conta as anotações antigas
        if ctx.startedOnEarlierDay { addNotesDateHeading() }
        status = "Tema retomado: \(ctx.title). Aperte Começar para continuar."
    }

    /// Separa as anotações de hoje das anteriores com um título com a data.
    private func addNotesDateHeading() {
        let heading = "## " + Self.dayString("dd/MM/yyyy", Date())
        guard !notes.components(separatedBy: "\n").contains(heading) else { return }
        let alreadySent = notes == lastSentNotes
        let previous = notes.trimmingCharacters(in: .whitespacesAndNewlines)
        notes = (previous.isEmpty ? "" : previous + "\n\n") + heading + "\n\n"
        if !notesDirty { loadedNotes = notes }
        if alreadySent { lastSentNotes = notes }
    }

    private static func dayString(_ format: String, _ date: Date) -> String {
        let df = DateFormatter()
        df.locale = Locale(identifier: "en_US_POSIX")
        df.dateFormat = format
        return df.string(from: date)
    }

    /// Salva já o que foi digitado e ainda esperava a folga de 1 s.
    private func flushNotes() {
        saveNotesTask?.cancel()
        if notesDirty { session?.saveNotes(notes) }
    }

    /// Chamado a cada mudança no painel de anotações: salva no Anotações.md (com 1 s de folga).
    func notesChanged() {
        guard let session, notesDirty || notes != loadedNotes else { return }
        notesDirty = true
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
            let editedCopy = try session.backUpEditedMarkdown()
            prepareContinuation(of: session)
            writer = try TranscriptWriter(url: session.transcriptURL)
            rememberFolder(of: session)
            summarizer = makeSummarizer(for: session)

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
            if let editedCopy { status += " Você tinha editado o mapa no Obsidian; guardei como “\(editedCopy)”." }
            startTicker()
        } catch {
            status = "Não consegui começar: \(error.localizedDescription)"
            writer?.close()
            writer = nil
        }
    }

    /// Se o tema começou em outro dia, data os horários antigos do mapa e abre a seção de hoje nas anotações.
    private func prepareContinuation(of session: SessionContext) {
        guard session.startedOnEarlierDay else {
            continuationDay = nil
            return
        }
        // Se a gravação anterior, com o app ainda aberto, foi em outro dia, as falas dela já estão datadas.
        mindMap = mindMap?.datingTimes(Self.dayString("dd/MM", session.startDate))
        continuationDay = Self.dayString("dd/MM", Date())
        addNotesDateHeading()
    }

    private func makeSummarizer(for session: SessionContext) -> Summarizer? {
        guard let key = Keychain.anthropicKey() else { return nil }
        return Summarizer(apiKey: key, title: session.title, material: session.loadMaterial { _ in },
                          mode: session.mode, isContinuation: session.startedOnEarlierDay)
    }

    /// Guarda as pastas usadas fora do vault, para "Continuar tema…" achar os mapas delas.
    private func rememberFolder(of session: SessionContext) {
        let key = "foldersOutsideVault"
        let path = session.sessionDir.path
        var folders = UserDefaults.standard.stringArray(forKey: key) ?? []
        guard !Self.isInVault(session.sessionDir), !folders.contains(path) else { return }
        folders.append(path)
        UserDefaults.standard.set(folders, forKey: key)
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
        flushNotes()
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
        // Mapa reaberto e ainda sem gravação: a IA não foi preparada.
        if summarizer == nil, let session {
            // Organizar também reescreve o .md; sem a cópia, edições feitas no Obsidian se perderiam.
            do { _ = try session.backUpEditedMarkdown() } catch {
                status = "Não consegui guardar uma cópia do mapa editado: \(error.localizedDescription)"
                return
            }
            summarizer = makeSummarizer(for: session)
            if summarizer == nil { status = "Chave da API não encontrada no Keychain: não dá para organizar o mapa." }
        }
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
            var updated = try await summarizer.update(current: mindMap, newTranscript: transcript, notes: currentNotes,
                                                      final: final, consolidate: cleanUp)
            if let continuationDay { updated = updated.datingTimes(continuationDay) }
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
