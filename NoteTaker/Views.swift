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
        .frame(minWidth: 1000, minHeight: 600)
    }
}

// MARK: - Barra de cima

struct HeaderBar: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        HStack(spacing: 12) {
            Button {
                model.chooseSession()
            } label: {
                Label(model.session?.title ?? "Escolher sessão…", systemImage: "folder")
                    .lineLimit(1)
            }
            .disabled(model.isRecording)

            Spacer()

            if model.isUpdatingMap {
                ProgressView().controlSize(.small)
                Text("Atualizando mind map…").font(.callout).foregroundStyle(.secondary)
            } else if let last = model.lastMapUpdate {
                Text("Mind map: \(last.formatted(date: .omitted, time: .shortened))")
                    .font(.callout).foregroundStyle(.secondary)
            }

            Button {
                Task { await model.updateNow() }
            } label: {
                Label("Atualizar agora", systemImage: "arrow.clockwise")
            }
            .disabled(!model.isRecording || model.isUpdatingMap)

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
                .disabled(model.session == nil || model.isBusy)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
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
            TextEditor(text: $model.notes)
                .font(.system(size: 14))
                .scrollContentBackground(.hidden)
                .padding(8)
                .disabled(model.session == nil)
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

    static let palette: [Color] = [.blue, .orange, .green, .purple, .pink, .teal, .brown]

    var body: some View {
        VStack(spacing: 0) {
            PaneHeader(title: "Mind map da discussão", systemImage: "point.3.connected.trianglepath.dotted")
            if let map = model.mindMap {
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        if !map.centralQuestion.isEmpty {
                            Text(map.centralQuestion)
                                .font(.title3.weight(.semibold))
                                .multilineTextAlignment(.center)
                                .frame(maxWidth: .infinity)
                                .padding(14)
                                .background(RoundedRectangle(cornerRadius: 14).fill(Color.indigo.opacity(0.14)))
                                .overlay(RoundedRectangle(cornerRadius: 14).stroke(Color.indigo.opacity(0.5)))
                        }

                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 270), spacing: 12, alignment: .top)],
                                  alignment: .leading, spacing: 12) {
                            ForEach(Array(map.branches.enumerated()), id: \.offset) { index, branch in
                                BranchCard(branch: branch, color: Self.palette[index % Self.palette.count])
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
                            SectionBox(title: "Takeaways", systemImage: "star") {
                                ForEach(Array(map.takeaways.enumerated()), id: \.offset) { _, t in
                                    Text("• \(t)")
                                }
                            }
                        }
                        if !map.openQuestions.isEmpty {
                            SectionBox(title: "Dúvidas para revisar", systemImage: "questionmark.circle") {
                                ForEach(Array(map.openQuestions.enumerated()), id: \.offset) { _, q in
                                    Text("• \(q)")
                                }
                            }
                        }
                    }
                    .padding(14)
                    .textSelection(.enabled)
                }
            } else {
                ContentUnavailableView(
                    "O mind map aparece aqui",
                    systemImage: "point.3.connected.trianglepath.dotted",
                    description: Text("Ele é montado com a fala da aula, suas anotações e o material da sessão.")
                )
                .frame(maxHeight: .infinity)
            }
        }
    }
}

struct BranchCard: View {
    let branch: MindMap.Branch
    let color: Color

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(branch.topic)
                .font(.headline)
                .foregroundStyle(color)
            ForEach(Array(branch.points.enumerated()), id: \.offset) { _, point in
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(MindMap.icon(point.type)).font(.caption)
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(alignment: .firstTextBaseline, spacing: 4) {
                            Text(point.text + (point.fromNotes ? " ✍️" : ""))
                            if !point.time.isEmpty {
                                Text(point.time).font(.caption2.monospacedDigit()).foregroundStyle(.tertiary)
                            }
                        }
                        ForEach(Array(point.sub.enumerated()), id: \.offset) { _, s in
                            Text("– \(s)")
                                .font(.callout)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 12).fill(color.opacity(0.08)))
        .overlay(alignment: .leading) {
            UnevenRoundedRectangle(topLeadingRadius: 12, bottomLeadingRadius: 12)
                .fill(color)
                .frame(width: 4)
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
