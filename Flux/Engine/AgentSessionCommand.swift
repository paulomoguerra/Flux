import Foundation

/// The short phrases that manage Flux's tasks, in Portuguese and English. Each one is matched as a whole request, so a
/// sentence that merely contains the word ("pausa a música", "não cancela nada") is left to the brain.
/// Anything that is not one of these returns nil and goes on to the rest of Flux as before.
enum AgentCommand: Equatable {
    enum Target: Equatable {
        /// The topic in focus.
        case current
        /// The topic with this number in "status".
        case number(Int)
    }

    /// What the user has open, and what is running in the background.
    case status
    case pause(Target)
    case cancel(Target)
    case cancelAll
    case resume(Target)
    /// Ends the conversation: open topics close, background research stops, and what is waiting is dropped.
    case newConversation
    /// Erases the task record, as the Settings button does.
    case clearTasks
    /// A research question that runs in the background while Flux keeps working. Only when asked for explicitly.
    case research(String)
    case stopResearch
    /// Marked finished by the person. Kept for recall, never open and never resumed by itself.
    case complete(Target)

    static let statusPhrases: Set<String> = [
        "status", "status das tarefas", "status da tarefa", "status da pesquisa", "status das pesquisas", "task status",
        "status of the tasks", "status of the task", "status report", "tarefas", "tarefas abertas", "minhas tarefas", "tasks",
        "open tasks", "pending tasks", "pendencias", "o que esta pendente", "o que esta pendente agora", "o que falta",
        "o que falta fazer", "o que esta faltando", "whats pending", "what is pending", "what is still open", "como estao as tarefas",
        "como esta a tarefa", "como esta a tarefa agora", "como esta o trabalho", "o que voce esta fazendo",
        "o que voce esta fazendo agora", "o que voce ta fazendo", "o que voce ta fazendo agora", "o que esta rolando",
        "o que voce esta fazendo neste momento", "what are you doing", "what are you doing now", "what are you doing right now",
        "what are you working on", "what are you working on now", "what are you working on right now",
    ]

    static let newConversationPhrases: Set<String> = [
        "nova conversa", "nova conversa agora", "comeca nova conversa", "comeca uma nova conversa", "comecar nova conversa",
        "comecar uma nova conversa", "new conversation", "start a new conversation", "start new conversation", "new chat", "novo chat",
    ]

    static let clearPhrases: Set<String> = [
        "limpa as tarefas", "limpar as tarefas", "apaga as tarefas", "apagar as tarefas", "limpa todas as tarefas",
        "apaga todas as tarefas", "clear the tasks", "clear all tasks", "clear tasks", "reset tasks", "reset the tasks",
        "erase the tasks", "erase tasks",
    ]

    static let cancelAllPhrases: Set<String> = [
        "cancela tudo", "cancelar tudo", "cancel everything", "cancela todas", "cancela todas as tarefas", "cancelar todas as tarefas",
        "cancel all", "cancel all tasks",
    ]

    /// Words that start a research request. It only counts with a cue that says it runs alongside the rest of the work.
    static let researchVerbs = ["pesquisa", "pesquise", "pesquisar", "pergunta", "pergunte", "research", "look up", "ask"]
    static let parallelCues = ["em segundo plano", "segundo plano", "em paralelo", "paralelo", "in the background", "background",
                               "in parallel", "parallel", "enquanto isso", "meanwhile"]

    // Whole-phrase patterns, ICU syntax. Matched against the folded text, so accents and capitals do not matter.
    private static let stopResearchPattern = #"(?:para|parar|para de|cancela|cancelar|stop|cancel)(?: de)? (?:a |as |o |os |the |all )?(?:pesquisa|pesquisas|pesquisando|pesquisar|research|researching|searches)(?: em segundo plano)?"#
    private static let pausePattern = #"(?:pausa|pausar|pause) (?:a |essa |esta |o |the |this )?(?:tarefa|task)(?: (\d{1,2}))?"#
    private static let cancelPattern = #"(?:cancela|cancelar|cancel) (?:a |essa |esta |o |the |this )?(?:tarefa|task)(?: (\d{1,2}))?"#
    private static let donePattern = #"(?:conclui|concluir|termina|terminei|terminar|finaliza|finalizei|finalizar|done with|finish|finished|complete|completed|done) (?:a |essa |esta |o |the |this )?(?:tarefa|task)(?: (\d{1,2}))?"#
    private static let doneStatePattern = #"(?:tarefa|task) (?:concluida|concluido|done|finished|completed|completa|terminada)(?: (\d{1,2}))?"#
    private static let resumePattern = #"(?:continua|continue|segue|retoma|retomar|resume)(?: (?:a|o|the))?(?: (?:tarefa|task))?(?: (?:a|o|the|#))?(?: (\d{1,2}))?"#

    static func parse(_ text: String) -> AgentCommand? {
        let said = AgentText.normal(text)
        guard !said.isEmpty, said.count <= 160 else { return nil }
        if statusPhrases.contains(said) { return .status }
        if newConversationPhrases.contains(said) { return .newConversation }
        if clearPhrases.contains(said) { return .clearTasks }
        if cancelAllPhrases.contains(said) { return .cancelAll }
        if whole(stopResearchPattern, said) != nil { return .stopResearch }
        if let match = whole(donePattern, said) ?? whole(doneStatePattern, said) { return .complete(target(match[1])) }
        if let research = researchRequest(text, folded: said) { return .research(research) }
        if said.hasPrefix("continue where") || said.hasPrefix("continua de onde") || said.hasPrefix("continue from where") {
            return .resume(.current)
        }
        if let match = whole(pausePattern, said) { return .pause(target(match[1])) }
        if let match = whole(cancelPattern, said) { return .cancel(target(match[1])) }
        if let match = whole(resumePattern, said) { return .resume(target(match[1])) }
        return nil
    }

    /// The captures of a match of the whole text, index 0 being the whole text. Nil when the text is not that pattern.
    static func whole(_ pattern: String, _ text: String) -> [String?]? {
        guard let regex = try? NSRegularExpression(pattern: "^(?:\(pattern))$"),
              let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) else { return nil }
        return (0..<match.numberOfRanges).map { index in
            guard let range = Range(match.range(at: index), in: text) else { return nil }
            return String(text[range])
        }
    }

    private static func target(_ number: String?) -> Target {
        guard let number, let value = Int(number) else { return .current }
        return .number(value)
    }

    /// "Pesquisa em segundo plano: qual a capital da Austrália" → the question, with its original spelling.
    /// Nil without the verb and a cue, or when the question is too short to search for.
    private static func researchRequest(_ raw: String, folded said: String) -> String? {
        guard let verb = researchVerbs.first(where: { said == $0 || said.hasPrefix($0 + " ") }),
              parallelCues.contains(where: { said.contains($0) }) else { return nil }
        var rest = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        rest = rest.replacingOccurrences(of: #"(?i)^\s*(?:flux[\s,:]+)?"# + verb.replacingOccurrences(of: " ", with: #"\s+"#) + #"\b"#,
                                         with: "", options: .regularExpression)
        for cue in parallelCues {
            rest = rest.replacingOccurrences(of: #"(?i)\b"# + NSRegularExpression.escapedPattern(for: cue) + #"\b"#, with: " ", options: .regularExpression)
        }
        rest = rest.replacingOccurrences(of: #"(?i)^\s*(?:sobre|about|que)\s+"#, with: "", options: .regularExpression)
        let question = rest.split(whereSeparator: \.isWhitespace).joined(separator: " ")
            .trimmingCharacters(in: CharacterSet(charactersIn: " :,.;!?-—"))
        guard AgentText.contentWords(question).count >= 2 else { return nil }
        return question
    }
}
