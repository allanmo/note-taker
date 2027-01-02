import Foundation

/// Atualiza o mind map chamando o Claude (API de Messages por HTTP direto:
/// não há SDK oficial da Anthropic para Swift).
@MainActor
final class Summarizer {
    static let model = "claude-haiku-5-5"

    private let apiKey: String
    private let title: String
    private let material: String
    private let mode: UsageMode
    /// O mapa vem de um dia anterior: a fala nova continua o mesmo tema.
    private let isContinuation: Bool
    private(set) var updates = 0

    private(set) var inputTokens = 0
    private(set) var cachedTokens = 0
    private(set) var outputTokens = 0

    init(apiKey: String, title: String, material: String, mode: UsageMode, isContinuation: Bool) {
        self.apiKey = apiKey
        self.title = title
        self.material = material
        self.mode = mode
        self.isContinuation = isContinuation
    }

    /// Custo médio de uma leitura da IA (US$), medido nesta sessão.
    var costPerUpdate: Double? { updates > 0 ? estimatedCost / Double(updates) : nil }

    /// Custo estimado em US$ (Haiku 5.5: US$0,10 entrada, US$0,01 cache, US$0,50 saída por milhão).
    var estimatedCost: Double {
        Double(inputTokens) * 0.10 / 1e6 + Double(cachedTokens) * 0.01 / 1e6 + Double(outputTokens) * 0.50 / 1e6
    }

    private static let commonRules = """
    Você é o "note taker" do Allan, aluno de MBA. Enquanto ele usa o app, você mantém um MIND MAP vivo, \
    em português, que ele vê num painel do app e depois no Obsidian.

    Você recebe: (1) o material de contexto, se houver, (2) o mind map atual em JSON, \
    (3) o trecho NOVO da transcrição automática desde a última atualização, com horários [hh:mm:ss], \
    e (4) as anotações digitadas por ele até agora.

    Devolva o mind map COMPLETO atualizado no schema pedido. Regras gerais:
    - Organize por TEMAS, não por ordem cronológica; mantenha de 3 a 7 branches e funda temas parecidos.
    - Encaixe cada informação nova no branch certo. Reorganize se a conversa mudar de rumo, \
    mas não perca pontos que já estavam certos.
    - SEM DUPLICADOS: antes de criar um ponto, veja se algum ponto existente (em qualquer branch) já fala \
    do mesmo fato, evento, pessoa ou ideia, mesmo com outras palavras. Se falar, NÃO crie outro: \
    enriqueça o existente (ajuste o texto se precisar e acrescente os detalhes novos em "sub"). \
    Se já houver duplicados no mapa atual, funda-os nesta atualização.
    - Cada branch tem no máximo ~6 pontos; se passar, agrupe pontos relacionados num só e leve o resto para "sub".
    - "sub" também não repete o texto do ponto nem outros sub. Não escreva comentários sobre a qualidade \
    da transcrição (ex.: "transcrição incerta"): se um trecho é ininteligível, simplesmente ignore.
    - Cada ponto é curto (até ~15 palavras). Detalhes, números, exemplos, nomes e argumentos de apoio \
    vão em "sub" (bullets curtos).
    - "from_notes": true quando o ponto veio das anotações digitadas (elas têm prioridade).
    - "is_new": true SÓ nos pontos criados ou mudados de verdade nesta atualização; false nos que já existiam.
    - "in_focus": true no branch (ou nos até 2 branches) em que a fala está AGORA, \
    pelo trecho mais recente da transcrição; false nos demais.
    - Não reescreva pontos antigos sem motivo (para ele reconhecer o mapa); fundir duplicados é um bom motivo.
    - "time": "[hh:mm]" da primeira menção na transcrição, ou "" se veio só das anotações.
    - "central_question": a pergunta central, em uma frase.
    - "takeaways" e "open_questions": curtos; podem ficar vazios no começo.
    - A transcrição é automática e tem erros: interprete pelo contexto e não invente falas.
    - Termos técnicos e nomes de frameworks podem ficar no idioma original.
    """

    private static let continuationRules = """
    CONTINUAÇÃO: este tema começou em um dia anterior e está sendo retomado. O mind map atual traz o que já foi \
    discutido; a transcrição nova é só de agora, com horários que recomeçam do zero.
    - Trate o mapa atual como base: encaixe a fala nova nos branches existentes e crie outros só para assuntos novos.
    - Não remova pontos dos dias anteriores por não aparecerem na fala de agora. Se ele mudou de ideia ou resolveu \
    uma dúvida antiga, atualize o ponto e registre a mudança em "sub".
    - Copie sem mudar o "time" dos pontos que já existem (os que têm data, como "[18/12 00:12]", são de outros dias).
    """

    private var system: String {
        Self.commonRules + "\n" + mode.promptInstructions + (isContinuation ? "\n" + Self.continuationRules : "")
    }

    /// - consolidate: revisão de limpeza do mapa (funde duplicados e reagrupa), sem esperar fala nova.
    func update(current: MindMap?, newTranscript: String, notes: String, final: Bool, consolidate: Bool = false) async throws -> MindMap {
        let materialBlock = material.isEmpty
            ? "\(mode.label): \(title)\n\n(Sem material de contexto.)"
            : "\(mode.label): \(title)\n\n<material_de_contexto>\n\(material)\n</material_de_contexto>"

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
        if consolidate && !final {
            update += """


            REVISÃO DE LIMPEZA: desta vez a tarefa principal é arrumar o mapa. Procure pontos que dizem \
            a mesma coisa com palavras diferentes (inclusive em branches diferentes) e funda-os, juntando os detalhes \
            em "sub". Funda branches parecidos, mova pontos para o branch mais adequado e corte repetições. \
            Não invente conteúdo nem perca informação. Marque is_new = true só se houver fala nova acima.
            """
        }
        if final {
            update += "\n\nA sessão TERMINOU. Faça a versão final (is_new e in_focus todos false): consolide os branches, feche os takeaways, a seção preparação × aula e as dúvidas para revisar."
        }

        let body: [String: Any] = [
            "model": Self.model,
            "max_tokens": 16000,
            "output_config": [
                "effort": (consolidate || final) ? "medium" : "low",
                "format": ["type": "json_schema", "schema": MindMap.jsonSchema],
            ],
            "system": system,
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

        updates += 1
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
