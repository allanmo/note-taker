import Foundation

/// Atualiza o mind map chamando o Claude (API de Messages por HTTP direto:
/// não há SDK oficial da Anthropic para Swift).
@MainActor
final class Summarizer {
    static let model = "claude-haiku-5-5"

    private let apiKey: String
    private let title: String
    private let material: String

    private(set) var inputTokens = 0
    private(set) var cachedTokens = 0
    private(set) var outputTokens = 0

    init(apiKey: String, title: String, material: String) {
        self.apiKey = apiKey
        self.title = title
        self.material = material
    }

    /// Custo estimado em US$ (Haiku 5.5: US$0,10 entrada, US$0,01 cache, US$0,50 saída por milhão).
    var estimatedCost: Double {
        Double(inputTokens) * 0.10 / 1e6 + Double(cachedTokens) * 0.01 / 1e6 + Double(outputTokens) * 0.50 / 1e6
    }

    private static let system = """
    Você é o "note taker" de um aluno de MBA no IESE (aulas em inglês, método do caso). \
    Durante a aula você mantém um MIND MAP vivo dos pontos de discussão, em português, \
    que ele vê num painel do app e depois no Obsidian.

    Você recebe: (1) o material ou o resumo pré-aula da sessão, (2) o mind map atual em JSON, \
    (3) o trecho NOVO da transcrição automática desde a última atualização, com horários [hh:mm:ss], \
    e (4) as anotações do aluno até agora.

    Devolva o mind map COMPLETO atualizado no schema pedido. Regras:
    - Organize por TEMAS DE DISCUSSÃO, não por ordem cronológica. Cada branch é um tema \
    (ex.: "Vantagem competitiva da SHEIN", "Push vs. pull"); mantenha de 3 a 7 branches e funda temas parecidos.
    - Encaixe cada informação nova no branch certo. Reorganize se a discussão mudar de rumo, \
    mas não perca pontos que já estavam certos.
    - Cada ponto é curto (até ~15 palavras). Detalhes, números, exemplos, nomes e argumentos de apoio \
    vão em "sub" (bullets curtos).
    - "type": ideia, pergunta (do professor), resposta (da turma/professor), dado (número), framework ou exemplo.
    - "from_notes": true quando o ponto veio das anotações do aluno (elas têm prioridade).
    - "is_new": true SÓ nos pontos criados ou mudados de verdade nesta atualização; false nos que já existiam.
    - "in_focus": true no branch (ou nos até 2 branches) em que a discussão está AGORA, \
    pelo trecho mais recente da transcrição; false nos demais.
    - Não reescreva o texto de pontos antigos sem motivo: mantenha a redação para o aluno reconhecer o mapa.
    - "time": "[hh:mm]" da primeira menção na transcrição, ou "" se veio só das anotações.
    - "central_question": a pergunta que a aula está tentando responder, em uma frase.
    - "prep_vs_class": só se houver resumo pré-aula com afirmações ou assertion trees: \
    o que a aula confirmou, derrubou ou deixou em aberto. Senão, lista vazia.
    - "takeaways" e "open_questions": curtos; podem ficar vazios no começo da aula.
    - A transcrição é automática e tem erros: interprete pelo contexto e não invente falas.
    - Termos técnicos e nomes de frameworks podem ficar em inglês.
    """

    func update(current: MindMap?, newTranscript: String, notes: String, final: Bool) async throws -> MindMap {
        let materialBlock = material.isEmpty
            ? "Sessão: \(title)\n\n(Sem material nem resumo pré-aula.)"
            : "Sessão: \(title)\n\n<material_da_sessao>\n\(material)\n</material_da_sessao>"

        var currentJSON = "(vazio: primeira atualização)"
        if let current, let data = try? JSONEncoder().encode(current), let s = String(data: data, encoding: .utf8) {
            currentJSON = s
        }
        var update = """
        <mind_map_atual>
        \(currentJSON)
        </mind_map_atual>

        <transcricao_nova>
        \(newTranscript.isEmpty ? "(sem fala nova)" : newTranscript)
        </transcricao_nova>

        <anotacoes_do_aluno>
        \(notes.isEmpty ? "(nenhuma ainda)" : notes)
        </anotacoes_do_aluno>
        """
        if final {
            update += "\n\nA aula TERMINOU. Faça a versão final (is_new e in_focus todos false): consolide os branches, feche os takeaways, a seção preparação × aula e as dúvidas para revisar."
        }

        let body: [String: Any] = [
            "model": Self.model,
            "max_tokens": 16000,
            "output_config": [
                "effort": "low",
                "format": ["type": "json_schema", "schema": MindMap.jsonSchema],
            ],
            "system": Self.system,
            "messages": [[
                "role": "user",
                "content": [
                    // O material fica igual a aula toda: vai em cache e custa ~10% nas chamadas seguintes.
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
            throw Self.error("HTTP \(status): \(message)")
        }

        if let usage = json["usage"] as? [String: Any] {
            inputTokens += (usage["input_tokens"] as? Int ?? 0) + (usage["cache_creation_input_tokens"] as? Int ?? 0)
            cachedTokens += usage["cache_read_input_tokens"] as? Int ?? 0
            outputTokens += usage["output_tokens"] as? Int ?? 0
        }

        let stop = json["stop_reason"] as? String ?? ""
        if stop == "refusal" { throw Self.error("o modelo recusou esta atualização") }
        if stop == "max_tokens" { throw Self.error("mind map cortado por tamanho (max_tokens)") }

        let blocks = json["content"] as? [[String: Any]] ?? []
        let text = blocks.filter { $0["type"] as? String == "text" }
            .compactMap { $0["text"] as? String }
            .joined()
        guard let textData = text.data(using: .utf8), !text.isEmpty else {
            throw Self.error("resposta vazia (stop_reason: \(stop))")
        }
        return try JSONDecoder().decode(MindMap.self, from: textData)
    }

    private static func error(_ message: String) -> NSError {
        NSError(domain: "Claude", code: 0, userInfo: [NSLocalizedDescriptionKey: message])
    }
}
