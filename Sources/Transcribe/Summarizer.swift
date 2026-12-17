import Foundation

/// Guarda as frases finalizadas da transcrição (com horário) para o resumidor.
actor TranscriptStore {
    private(set) var lines: [String] = []
    func append(_ line: String) { lines.append(line) }
    func lines(from index: Int) -> [String] { index < lines.count ? Array(lines[index...]) : [] }
    var count: Int { lines.count }
}

/// Atualiza o resumo estruturado chamando o Claude (API de Messages, HTTP direto:
/// não há SDK oficial da Anthropic para Swift).
final class Summarizer {
    static let model = "claude-haiku-5-5"

    private let apiKey: String
    private let context: SessionContext
    private let material: String
    private let store: TranscriptStore
    private let log: (String) -> Void

    private var summary = ""
    private var sentLines = 0
    private var lastNotes = ""
    private(set) var inputTokens = 0
    private(set) var cachedTokens = 0
    private(set) var outputTokens = 0

    init(apiKey: String, context: SessionContext, material: String, store: TranscriptStore, log: @escaping (String) -> Void) {
        self.apiKey = apiKey
        self.context = context
        self.material = material
        self.store = store
        self.log = log
    }

    /// Custo estimado em US$ (Haiku 5.5: US$0,10 entrada, US$0,01 cache, US$0,50 saída por milhão).
    var estimatedCost: Double {
        Double(inputTokens) * 0.10 / 1e6 + Double(cachedTokens) * 0.01 / 1e6 + Double(outputTokens) * 0.50 / 1e6
    }

    /// Faz uma atualização se houver fala nova ou mudança nas anotações.
    func update(final: Bool = false) async {
        let newLines = await store.lines(from: sentLines)
        let notes = context.readNotes()
        if newLines.isEmpty && notes == lastNotes && !final { return }
        if newLines.isEmpty && summary.isEmpty && notes.isEmpty { return }

        let total = sentLines + newLines.count
        do {
            let updated = try await callClaude(newTranscript: newLines.joined(separator: "\n"), notes: notes, final: final)
            summary = updated
            sentLines = total
            lastNotes = notes
            try writeSummary()
            log("   🧠 Resumo atualizado (\(newLines.count) frases novas · custo até agora ~US$\(String(format: "%.3f", estimatedCost)))")
        } catch {
            log("   ⚠️  Falha ao atualizar o resumo: \(error.localizedDescription). Tento de novo na próxima rodada.")
        }
    }

    private func writeSummary() throws {
        let header = """
        ---
        tipo: resumo-ao-vivo
        modelo: \(Self.model)
        atualizado: \(Date().formatted(date: .abbreviated, time: .standard))
        transcricao: "[[\(context.transcriptURL.deletingPathExtension().lastPathComponent)]]"
        ---

        """
        try (header + summary + "\n").write(to: context.summaryURL, atomically: true, encoding: .utf8)
    }

    // MARK: - Prompt

    private static let system = """
    Você é o "note taker" de um aluno de MBA no IESE (aulas em inglês, método do caso). \
    Durante a aula você mantém um resumo estruturado e vivo, em português, que ele lê no Obsidian.

    Você recebe: (1) o material ou o resumo pré-aula da sessão, (2) o resumo atual, \
    (3) o trecho NOVO da transcrição automática desde a última atualização, com horários [hh:mm:ss], \
    e (4) as anotações do aluno até agora.

    Devolva o resumo COMPLETO atualizado, em Markdown, e nada mais (sem comentários antes ou depois). Regras:
    - Mantenha o que já estava certo; integre o novo; corrija o que a aula mostrou estar errado.
    - A transcrição é automática e tem erros: interprete pelo contexto do case e não invente falas.
    - Termos técnicos, nomes de frameworks e citações curtas podem ficar em inglês.
    - Cite horários [hh:mm] nos macro pontos para ele achar o trecho na transcrição.
    - O que vier das anotações do aluno é prioridade: marque com ✍️ o que só ele anotou.
    - Seja conciso: bullets curtos, sem repetir a mesma ideia em seções diferentes.
    - Nos diagramas Mermaid, nunca use \\n dentro de labels.

    Estrutura (omita seções ainda vazias):
    # Resumo ao vivo — {título}
    ## Pergunta central da aula
    ## Macro pontos (em ordem cronológica, com horário)
    ## Perguntas do professor e respostas da turma
    (formato: **P:** pergunta → **R:** posições/respostas, quem defendeu o quê se ficar claro)
    ## Frameworks, conceitos e números citados
    ## Preparação × aula
    (se houver resumo pré-aula com assertion trees: o que a aula ✅ confirmou, ❌ derrubou ou ❓ deixou em aberto)
    ## Takeaways
    ## Dúvidas para revisar depois
    """

    private func callClaude(newTranscript: String, notes: String, final: Bool) async throws -> String {
        let materialBlock = material.isEmpty
            ? "Sessão: \(context.title)\n\n(Sem material nem resumo pré-aula.)"
            : "Sessão: \(context.title)\n\n<material_da_sessao>\n\(material)\n</material_da_sessao>"

        var update = """
        <resumo_atual>
        \(summary.isEmpty ? "(ainda vazio: primeira atualização)" : summary)
        </resumo_atual>

        <transcricao_nova>
        \(newTranscript.isEmpty ? "(sem fala nova)" : newTranscript)
        </transcricao_nova>

        <anotacoes_do_aluno>
        \(notes.isEmpty ? "(nenhuma ainda)" : notes)
        </anotacoes_do_aluno>
        """
        if final {
            update += "\n\nA aula TERMINOU. Faça a versão final: revise a estrutura, feche os takeaways e a seção Preparação × aula."
        }

        let body: [String: Any] = [
            "model": Self.model,
            "max_tokens": 16000,
            "output_config": ["effort": "low"],
            "system": Self.system.replacingOccurrences(of: "{título}", with: context.title),
            "messages": [[
                "role": "user",
                "content": [
                    // Material fica igual a aula toda: vai em cache e custa ~10% nas próximas chamadas.
                    ["type": "text", "text": materialBlock, "cache_control": ["type": "ephemeral"]],
                    ["type": "text", "text": update],
                ],
            ]],
        ]

        var request = URLRequest(url: URL(string: "https://api.anthropic.com/v1/messages")!)
        request.httpMethod = "POST"
        request.timeoutInterval = 180
        request.setValue("application/json", forHTTPHeaderField: "content-type")
        request.setValue(apiKey, forHTTPHeaderField: "x-api-key")
        request.setValue("2026-10-21", forHTTPHeaderField: "anthropic-version")
        request.httpBody = try JSONSerialization.data(withJSONObject: body)

        let (data, response) = try await URLSession.shared.data(for: request)
        let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard status == 200 else {
            let message = ((json["error"] as? [String: Any])?["message"] as? String) ?? String(data: data, encoding: .utf8) ?? ""
            throw NSError(domain: "Claude", code: status, userInfo: [NSLocalizedDescriptionKey: "HTTP \(status): \(message)"])
        }

        if let usage = json["usage"] as? [String: Any] {
            inputTokens += (usage["input_tokens"] as? Int ?? 0) + (usage["cache_creation_input_tokens"] as? Int ?? 0)
            cachedTokens += usage["cache_read_input_tokens"] as? Int ?? 0
            outputTokens += usage["output_tokens"] as? Int ?? 0
        }

        let stop = json["stop_reason"] as? String ?? ""
        if stop == "refusal" {
            throw NSError(domain: "Claude", code: 0, userInfo: [NSLocalizedDescriptionKey: "o modelo recusou esta atualização"])
        }
        let blocks = json["content"] as? [[String: Any]] ?? []
        let text = blocks.filter { $0["type"] as? String == "text" }
            .compactMap { $0["text"] as? String }
            .joined()
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else {
            throw NSError(domain: "Claude", code: 0, userInfo: [NSLocalizedDescriptionKey: "resposta vazia (stop_reason: \(stop))"])
        }
        if stop == "max_tokens" { log("   ⚠️  Resumo cortado por tamanho (max_tokens).") }
        return text
    }
}
