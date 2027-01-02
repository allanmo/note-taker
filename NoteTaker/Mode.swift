import Foundation

/// Para que o app está sendo usado. Muda como a IA organiza o mapa, os rótulos
/// e onde os arquivos são salvos.
enum UsageMode: String, CaseIterable, Identifiable {
    case aula
    case estudo
    case reflexao

    var id: String { rawValue }

    var label: String {
        switch self {
        case .aula: return "Aula"
        case .estudo: return "Estudo"
        case .reflexao: return "Reflexão"
        }
    }

    var icon: String {
        switch self {
        case .aula: return "graduationcap"
        case .estudo: return "book"
        case .reflexao: return "brain.head.profile"
        }
    }

    /// Intervalo padrão entre leituras da IA, em segundos.
    var defaultInterval: Double {
        switch self {
        case .aula: return 180
        case .estudo: return 120
        case .reflexao: return 60
        }
    }

    var chooseFolderTitle: String {
        self == .aula ? "Escolher sessão…" : "Escolher pasta…"
    }

    var chooseFolderMessage: String {
        switch self {
        case .aula: return "Escolha a pasta Session N da aula"
        case .estudo: return "Escolha a pasta do assunto que vai estudar (PDFs e notas dela viram contexto)"
        case .reflexao: return "Escolha a pasta onde a reflexão vai ser salva"
        }
    }

    var readyMessage: String {
        switch self {
        case .aula: return "Sessão pronta. Aperte Começar quando a aula iniciar."
        case .estudo: return "Pronto. Aperte Começar e vá explicando o assunto em voz alta."
        case .reflexao: return "Pronto. Aperte Começar e vá pensando em voz alta."
        }
    }

    var emptyMapHint: String {
        switch self {
        case .aula: return "Ele é montado com a fala da aula, suas anotações e o material da sessão."
        case .estudo: return "Explique o assunto em voz alta: o mapa organiza os conceitos e aponta lacunas."
        case .reflexao: return "Pense em voz alta: o mapa organiza temas, tensões, insights e próximos passos."
        }
    }

    // Rótulos das seções de resumo
    var summaryTabTitle: String {
        switch self {
        case .aula: return "Takeaways e preparação"
        case .estudo: return "Resumo e lacunas"
        case .reflexao: return "Insights e perguntas"
        }
    }

    var takeawaysTitle: String {
        switch self {
        case .aula: return "Takeaways"
        case .estudo: return "O que já está claro"
        case .reflexao: return "Insights"
        }
    }

    var openQuestionsTitle: String {
        switch self {
        case .aula: return "Dúvidas para revisar"
        case .estudo: return "Lacunas para estudar"
        case .reflexao: return "Perguntas para continuar"
        }
    }

    /// Instruções específicas do modo para o Claude.
    var promptInstructions: String {
        switch self {
        case .aula:
            return """
            CONTEXTO: aula de MBA no IESE (em inglês, método do caso), com professor e turma.
            - Branches = temas de discussão da aula (ex.: "Vantagem competitiva da SHEIN", "Push vs. pull").
            - Tipos mais usados: ideia, pergunta (do professor), resposta (da turma/professor), dado, framework, exemplo.
            - "prep_vs_class": se houver resumo pré-aula com afirmações ou assertion trees, \
            o que a aula confirmou, derrubou ou deixou em aberto. Senão, lista vazia.
            - "takeaways": principais lições; "open_questions": dúvidas para revisar depois.
            """
        case .estudo:
            return """
            CONTEXTO: o aluno está estudando sozinho e explicando o assunto em voz alta (técnica Feynman). \
            Não há professor: a fala é toda dele.
            - Branches = conceitos ou tópicos do assunto, na estrutura que facilita entender \
            (definição, como funciona, exemplos, conexões entre conceitos).
            - Tipos: ideia, framework, exemplo, dado, pergunta (que ele se fez), insight (quando ele conecta coisas), \
            tensao (quando a explicação dele tem um erro ou contradiz o material: coloque a correção em "sub").
            - "takeaways": o que ele já explicou bem. "open_questions": lacunas que ele demonstrou ou deveria investigar.
            - "prep_vs_class": sempre lista vazia.
            """
        case .reflexao:
            return """
            CONTEXTO: o usuário está refletindo sozinho em voz alta sobre algo pessoal ou profissional. \
            Seu papel é organizar o pensamento DELE, sem julgar, sem diagnosticar e sem aconselhar além do que ele disse.
            - "central_question": a questão que ele parece estar tentando resolver; reformule conforme ficar mais clara.
            - Branches = dimensões do pensamento dele (ex.: motivações, medos, opções, critérios, restrições, pessoas envolvidas).
            - Tipos: ideia, insight (algo que ele percebeu), tensao (conflito ou contradição entre coisas que ele disse), \
            pergunta (que ele se fez), acao (próximo passo que ELE mencionou).
            - Use as palavras dele sempre que possível.
            - "takeaways": os insights mais fortes até agora. "open_questions": até 3 perguntas curtas e abertas \
            que ajudariam a continuar a reflexão.
            - "prep_vs_class": sempre lista vazia.
            """
        }
    }
}
