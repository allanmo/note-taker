import SwiftUI

struct ContentView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        VStack(spacing: 0) {
            HeaderBar()
            Divider()
            HSplitView {
                NotesPane()
                    .frame(minWidth: 240, idealWidth: 320)
                TranscriptPane()
                    .frame(minWidth: 240, idealWidth: 340)
                MindMapPane()
                    .frame(minWidth: 380, idealWidth: 620)
            }
            Divider()
            StatusBar()
        }
        .frame(minWidth: 1180, minHeight: 600)
    }
}

// MARK: - Barra de cima

struct HeaderBar: View {
    @Environment(AppModel.self) private var model
    @State private var showingThemes = false

    var body: some View {
        @Bindable var model = model
        HStack(spacing: 12) {
            Picker("Modo", selection: $model.mode) {
                ForEach(UsageMode.allCases) { m in
                    Label(m.label, systemImage: m.icon).tag(m)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()
            .disabled(!model.canSwitchSession)
            .onChange(of: model.mode) { model.modeChanged() }

            Button {
                model.chooseSession()
            } label: {
                Label(model.session?.title ?? model.mode.chooseFolderTitle, systemImage: "folder")
                    .lineLimit(1)
            }
            .disabled(!model.canSwitchSession)

            if !model.isRecording {
                Button {
                    showingThemes = true
                } label: {
                    Label("Continuar tema…", systemImage: "clock.arrow.circlepath")
                        .lineLimit(1)
                }
                .help("Reabre um mapa salvo, de qualquer dia, para continuar de onde parou")
                .disabled(!model.canSwitchSession)
                .sheet(isPresented: $showingThemes) {
                    ThemePicker().environment(model)
                }
            }

            LanguagePicker()

            Spacer()

            IntervalPicker()

            if model.isUpdatingMap {
                ProgressView().controlSize(.small)
                Text("Atualizando mind map…").font(.callout).foregroundStyle(.secondary)
            } else if let last = model.lastMapUpdate {
                Text("Mind map: \(last.formatted(date: .omitted, time: .shortened))")
                    .font(.callout).foregroundStyle(.secondary)
            }

            if model.isRecording {
                Button {
                    Task { await model.updateNow() }
                } label: {
                    Label("Atualizar agora", systemImage: "arrow.clockwise")
                }
                .disabled(model.isUpdatingMap)
            }

            Button {
                Task { await model.consolidateNow() }
            } label: {
                Label("Organizar mapa", systemImage: "wand.and.stars")
            }
            .help("Pede à IA para juntar pontos repetidos e reagrupar os ramos")
            .disabled(model.mindMap == nil || model.isUpdatingMap || model.isBusy)

            if model.isRecording {
                Button(role: .destructive) {
                    Task { await model.stop() }
                } label: {
                    Label("Encerrar", systemImage: "stop.circle.fill")
                }
                .keyboardShortcut(".", modifiers: .command)
                .disabled(model.isBusy)
            } else {
                Button {
                    Task { await model.start() }
                } label: {
                    Label("Começar", systemImage: "record.circle")
                }
                .buttonStyle(.borderedProminent)
                .disabled(model.session == nil || model.isBusy || model.isUpdatingMap)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }
}

/// Lista dos mapas salvos, para retomar um tema em outro dia.
struct ThemePicker: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @State private var selection: String?

    private var themes: [SavedTheme] { model.savedThemes.filter { $0.matches(query) } }
    private var selected: SavedTheme? { themes.first { $0.id == selection } }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Continuar tema").font(.title3.bold())
            TextField("Buscar por assunto, aula ou pasta", text: $query)
                .textFieldStyle(.roundedBorder)

            List(selection: $selection) {
                ForEach(themes) { theme in
                    ThemeRow(theme: theme)
                }
            }
            // Duplo clique (ou Enter) na linha abre o tema.
            .contextMenu(forSelectionType: String.self) { _ in EmptyView() } primaryAction: { ids in
                if let theme = themes.first(where: { ids.contains($0.id) }) { open(theme) }
            }
            .overlay {
                if model.isLoadingThemes && model.savedThemes.isEmpty {
                    ProgressView("Procurando os mapas salvos…")
                } else if themes.isEmpty {
                    Text(query.isEmpty ? "Nenhum mapa salvo ainda." : "Nenhum mapa com “\(query)”.")
                        .foregroundStyle(.secondary)
                }
            }

            HStack {
                Spacer()
                Button("Cancelar", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("Continuar") {
                    if let selected { open(selected) }
                }
                .keyboardShortcut(.defaultAction)
                .disabled(selected == nil)
            }
        }
        .padding(18)
        .frame(width: 620, height: 480)
        .task { await model.loadSavedThemes() }
    }

    private func open(_ theme: SavedTheme) {
        model.continueTheme(theme)
        dismiss()
    }
}

struct ThemeRow: View {
    let theme: SavedTheme

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: theme.session.mode.icon)
                .foregroundStyle(.secondary)
                .frame(width: 20)
            VStack(alignment: .leading, spacing: 2) {
                Text(theme.centralQuestion.isEmpty ? theme.session.title : theme.centralQuestion)
                    .fontWeight(.medium)
                    .lineLimit(2)
                Text("\(theme.session.title) · última vez em \(theme.modified.formatted(date: .abbreviated, time: .shortened))")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                if !theme.topics.isEmpty {
                    Text(theme.topics.joined(separator: " · "))
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                        .lineLimit(1)
                }
            }
        }
        .padding(.vertical, 4)
    }
}

struct IntervalPicker: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        HStack(spacing: 6) {
            Picker(selection: $model.intervalSeconds) {
                ForEach(AppModel.intervalOptions, id: \.self) { sec in
                    Text("IA lê a cada \(AppModel.intervalLabel(sec))").tag(sec)
                }
            } label: {
                Image(systemName: "timer")
            }
            .fixedSize()
            .onChange(of: model.intervalSeconds) { model.intervalChanged() }

            Text(String(format: "≈ US$ %.2f/h", model.costPerHour))
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
        }
        .help("Leituras mais frequentes deixam o mapa mais atual, mas custam mais. A estimativa vale para fala contínua e fica mais precisa depois das primeiras leituras.")
    }
}

struct LanguagePicker: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        Picker(selection: $model.localeID) {
            if model.availableLocales.isEmpty {
                Text(model.localeID).tag(model.localeID)
            }
            ForEach(model.availableLocales) { loc in
                Text(loc.name).tag(loc.id)
            }
        } label: {
            Image(systemName: "globe")
        }
        .frame(width: 210)
        .help("Idioma da aula (para a transcrição)")
        .disabled(model.isRecording)
        .onChange(of: model.localeID) { model.localeChanged() }
        .task { await model.loadLocales() }
    }
}

struct StatusBar: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        HStack {
            if model.isRecording {
                Circle().fill(.red).frame(width: 8, height: 8)
            }
            Text(model.status).lineLimit(1).truncationMode(.tail)
            Spacer()
            if !model.costText.isEmpty {
                Text("Custo da aula: \(model.costText)").monospacedDigit()
            }
        }
        .font(.caption)
        .foregroundStyle(.secondary)
        .padding(.horizontal, 14)
        .padding(.vertical, 6)
    }
}

struct PaneHeader: View {
    let title: String
    let systemImage: String

    var body: some View {
        Label(title, systemImage: systemImage)
            .font(.headline)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(.bar)
    }
}

// MARK: - Painel 1: suas anotações

struct NotesPane: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        VStack(spacing: 0) {
            PaneHeader(title: "Minhas anotações", systemImage: "square.and.pencil")
            NotesFormatBar(proxy: model.notesProxy)
            Divider()
            NotesEditor(text: $model.notes, proxy: model.notesProxy, isEditable: model.session != nil)
                .onChange(of: model.notes) { model.notesChanged() }
        }
    }
}

// MARK: - Painel 2: transcrição ao vivo

struct TranscriptPane: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        VStack(spacing: 0) {
            PaneHeader(title: "Transcrição ao vivo", systemImage: "waveform")
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 8) {
                        ForEach(model.lines) { line in
                            HStack(alignment: .firstTextBaseline, spacing: 8) {
                                Text(line.stamp)
                                    .font(.caption.monospacedDigit())
                                    .foregroundStyle(.tertiary)
                                Text(line.text)
                                    .textSelection(.enabled)
                            }
                        }
                        if !model.volatileText.isEmpty {
                            Text(model.volatileText)
                                .foregroundStyle(.secondary)
                                .italic()
                        }
                        Color.clear.frame(height: 1).id("bottom")
                    }
                    .padding(12)
                }
                .onChange(of: model.lines.count) {
                    withAnimation { proxy.scrollTo("bottom", anchor: .bottom) }
                }
                .onChange(of: model.volatileText) {
                    proxy.scrollTo("bottom", anchor: .bottom)
                }
            }
            .overlay {
                if model.lines.isEmpty && model.volatileText.isEmpty {
                    Text(model.isRecording ? "Ouvindo…" : "A transcrição aparece aqui.")
                        .foregroundStyle(.tertiary)
                }
            }
        }
    }
}

// MARK: - Painel 3: mind map

struct MindMapPane: View {
    @Environment(AppModel.self) private var model
    @State private var tab = 0

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Label("Mind map da discussão", systemImage: "point.3.connected.trianglepath.dotted")
                    .font(.headline)
                Spacer()
                Picker("", selection: $tab) {
                    Text("Mapa").tag(0)
                    Text(model.mode.summaryTabTitle).tag(1)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 280)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background(.bar)

            if let map = model.mindMap {
                if tab == 0 {
                    MindMapCanvas(map: map, previouslyNew: model.previouslyNew)
                } else {
                    SummaryList(map: map, mode: model.mode)
                }
            } else {
                ContentUnavailableView(
                    "O mind map aparece aqui",
                    systemImage: "point.3.connected.trianglepath.dotted",
                    description: Text(model.mode.emptyMapHint + " Os pontos novos aparecem em amarelo e o ramo do momento ganha 🔥.")
                )
                .frame(maxHeight: .infinity)
            }
        }
    }
}

struct SummaryList: View {
    let map: MindMap
    let mode: UsageMode

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if !map.centralQuestion.isEmpty {
                    SectionBox(title: "Pergunta central", systemImage: "questionmark.bubble") {
                        Text(map.centralQuestion)
                    }
                }
                if !map.prepVsClass.isEmpty {
                    SectionBox(title: "Preparação × aula", systemImage: "checklist") {
                        ForEach(Array(map.prepVsClass.enumerated()), id: \.offset) { _, check in
                            HStack(alignment: .firstTextBaseline) {
                                Text(check.verdict == "confirmado" ? "✅" : check.verdict == "derrubado" ? "❌" : "❓")
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(check.claim).fontWeight(.medium)
                                    if !check.comment.isEmpty {
                                        Text(check.comment).font(.callout).foregroundStyle(.secondary)
                                    }
                                }
                            }
                        }
                    }
                }
                if !map.takeaways.isEmpty {
                    SectionBox(title: mode.takeawaysTitle, systemImage: "star") {
                        ForEach(Array(map.takeaways.enumerated()), id: \.offset) { _, t in Text("• \(t)") }
                    }
                }
                if !map.openQuestions.isEmpty {
                    SectionBox(title: mode.openQuestionsTitle, systemImage: "questionmark.circle") {
                        ForEach(Array(map.openQuestions.enumerated()), id: \.offset) { _, q in Text("• \(q)") }
                    }
                }
                if map.prepVsClass.isEmpty && map.takeaways.isEmpty && map.openQuestions.isEmpty {
                    Text("Este resumo vai aparecendo conforme a sessão avança.")
                        .foregroundStyle(.secondary)
                }
            }
            .padding(14)
            .textSelection(.enabled)
        }
    }
}

struct SectionBox<Content: View>: View {
    let title: String
    let systemImage: String
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label(title, systemImage: systemImage).font(.headline)
            content
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 12).fill(Color.secondary.opacity(0.08)))
    }
}
