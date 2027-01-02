import Foundation

/// Mind map dos pontos de discussão da aula. Profundidade fixa (tema → ponto → sub-bullets)
/// porque os structured outputs da API não aceitam schemas recursivos.
struct MindMap: Codable, Equatable {
    var centralQuestion: String
    var branches: [Branch]
    var prepVsClass: [PrepCheck]
    var takeaways: [String]
    var openQuestions: [String]

    struct Branch: Codable, Equatable {
        var topic: String
        var inFocus: Bool
        var points: [Point]

        enum CodingKeys: String, CodingKey {
            case topic, points
            case inFocus = "in_focus"
        }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            topic = try c.decode(String.self, forKey: .topic)
            inFocus = try c.decodeIfPresent(Bool.self, forKey: .inFocus) ?? false
            points = try c.decodeIfPresent([Point].self, forKey: .points) ?? []
        }
    }

    struct Point: Codable, Equatable {
        var text: String
        var type: String // ideia | pergunta | resposta | dado | framework | exemplo | insight | tensao | acao
        var fromNotes: Bool
        var isNew: Bool
        var time: String
        var sub: [String]

        enum CodingKeys: String, CodingKey {
            case text, type, time, sub
            case fromNotes = "from_notes"
            case isNew = "is_new"
        }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            text = try c.decode(String.self, forKey: .text)
            type = try c.decodeIfPresent(String.self, forKey: .type) ?? "ideia"
            fromNotes = try c.decodeIfPresent(Bool.self, forKey: .fromNotes) ?? false
            isNew = try c.decodeIfPresent(Bool.self, forKey: .isNew) ?? false
            time = try c.decodeIfPresent(String.self, forKey: .time) ?? ""
            sub = try c.decodeIfPresent([String].self, forKey: .sub) ?? []
        }
    }

    struct PrepCheck: Codable, Equatable {
        var claim: String
        var verdict: String // confirmado | derrubado | aberto
        var comment: String
    }

    enum CodingKeys: String, CodingKey {
        case centralQuestion = "central_question"
        case branches
        case prepVsClass = "prep_vs_class"
        case takeaways
        case openQuestions = "open_questions"
    }
}

// MARK: - Continuação em outro dia

extension MindMap {
    /// Põe o dia nos horários que ainda não têm ("[00:12]" → "[18/12 00:12]"), porque os
    /// horários das falas recomeçam do zero a cada gravação.
    func datingTimes(_ day: String) -> MindMap {
        var map = self
        for b in map.branches.indices {
            for p in map.branches[b].points.indices {
                let time = map.branches[b].points[p].time
                guard !time.isEmpty, !time.contains("/") else { continue }
                map.branches[b].points[p].time = time.hasPrefix("[") ? "[\(day) \(time.dropFirst())" : "\(day) \(time)"
            }
        }
        return map
    }

    /// Sem os destaques de "novo" e "em foco" da última leitura.
    func withoutHighlights() -> MindMap {
        var map = self
        for b in map.branches.indices {
            map.branches[b].inFocus = false
            for p in map.branches[b].points.indices { map.branches[b].points[p].isNew = false }
        }
        return map
    }
}

// MARK: - JSON Schema para output_config.format

extension MindMap {
    static let jsonSchema: [String: Any] = {
        func obj(_ props: [String: Any]) -> [String: Any] {
            ["type": "object", "properties": props, "required": Array(props.keys), "additionalProperties": false]
        }
        func arr(_ items: [String: Any]) -> [String: Any] { ["type": "array", "items": items] }
        let str: [String: Any] = ["type": "string"]

        let point = obj([
            "text": str,
            "type": ["type": "string", "enum": ["ideia", "pergunta", "resposta", "dado", "framework", "exemplo", "insight", "tensao", "acao"]],
            "from_notes": ["type": "boolean"],
            "is_new": ["type": "boolean"],
            "time": str,
            "sub": arr(str),
        ])
        let branch = obj(["topic": str, "in_focus": ["type": "boolean"], "points": arr(point)])
        let check = obj([
            "claim": str,
            "verdict": ["type": "string", "enum": ["confirmado", "derrubado", "aberto"]],
            "comment": str,
        ])
        return obj([
            "central_question": str,
            "branches": arr(branch),
            "prep_vs_class": arr(check),
            "takeaways": arr(str),
            "open_questions": arr(str),
        ])
    }()
}

// MARK: - Markdown para o Obsidian (mermaid mindmap + bullets)

extension MindMap {
    func markdown(title: String, mode: UsageMode) -> String {
        var md = "# Mind map — \(title)\n\n"
        if !centralQuestion.isEmpty {
            md += "> [!question] Pergunta central\n> \(centralQuestion)\n\n"
        }

        if !branches.isEmpty {
            md += "```mermaid\nmindmap\n  root((\(Self.mermaidSafe(centralQuestion.isEmpty ? title : centralQuestion, max: 60))))\n"
            for b in branches {
                md += "    \(Self.mermaidSafe(b.topic, max: 50))\n"
                for p in b.points {
                    md += "      \(Self.mermaidSafe(p.text, max: 60))\n"
                }
            }
            md += "```\n\n## Pontos de discussão\n\n"
            for b in branches {
                md += "- **\(b.topic)**" + (b.inFocus ? " 🔥" : "") + "\n"
                for p in b.points {
                    let time = p.time.isEmpty ? "" : " `\(p.time)`"
                    let mine = p.fromNotes ? " ✍️" : ""
                    md += "\t- \(Self.icon(p.type)) \(p.text)\(mine)\(time)\n"
                    for s in p.sub { md += "\t\t- \(s)\n" }
                }
            }
            md += "\n"
        }

        if !prepVsClass.isEmpty {
            md += "## Preparação × aula\n\n"
            for c in prepVsClass {
                let v = c.verdict == "confirmado" ? "✅" : c.verdict == "derrubado" ? "❌" : "❓"
                md += "- \(v) **\(c.claim)**" + (c.comment.isEmpty ? "" : ": \(c.comment)") + "\n"
            }
            md += "\n"
        }
        if !takeaways.isEmpty {
            md += "## \(mode.takeawaysTitle)\n\n" + takeaways.map { "- \($0)" }.joined(separator: "\n") + "\n\n"
        }
        if !openQuestions.isEmpty {
            md += "## \(mode.openQuestionsTitle)\n\n" + openQuestions.map { "- [ ] \($0)" }.joined(separator: "\n") + "\n"
        }
        return md
    }

    static func icon(_ type: String) -> String {
        switch type {
        case "pergunta": return "❔"
        case "resposta": return "💬"
        case "dado": return "📊"
        case "framework": return "🧩"
        case "exemplo": return "📌"
        case "insight": return "✨"
        case "tensao": return "⚡️"
        case "acao": return "➡️"
        default: return "💡"
        }
    }

    /// Mermaid mindmap quebra com parênteses, colchetes, chaves e aspas nos rótulos.
    static func mermaidSafe(_ s: String, max: Int) -> String {
        let banned = CharacterSet(charactersIn: "()[]{}\"'`:;#<>|\\\n\r")
        var clean = String(String.UnicodeScalarView(s.unicodeScalars.filter { !banned.contains($0) }))
            .trimmingCharacters(in: .whitespaces)
        if clean.count > max { clean = String(clean.prefix(max - 1)) + "…" }
        return clean.isEmpty ? "…" : clean
    }
}
