import Foundation

struct BrainConfig {
    var model: String
    var think: JSONValue = .bool(false)
    var contextSize = 8192
    var keepAlive: KeepAlive = .minutes(5)
    var maxSteps = 10
    var includeDelegate = true

    static let fastContext = 8192
}

/// A small model sometimes writes a tool call into its spoken text instead of sending it properly,
/// usually after saying a few words first. Left alone, that text is read aloud, stays in the history
/// and teaches the model to do it again. This finds such calls so they can be run and removed.
enum TextToolCalls {
    static func extract(from text: String, toolNames: Set<String>) -> (clean: String, calls: [ToolCall]) {
        guard text.contains("{") || text.contains("tool_call") else { return (text, []) }
        var clean = text
        var calls: [ToolCall] = []
        let pattern = #"(?:<\|?tool_call\|?>)?\s*(?:call:)?\s*([A-Za-z_]+)\s*\{(.*?)\}\s*(?:<\|?/?tool_call\|?>)?"#
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.dotMatchesLineSeparators]) else { return (text, []) }
        let matches = regex.matches(in: text, range: NSRange(text.startIndex..., in: text))
        for match in matches.reversed() {
            guard let whole = Range(match.range, in: text), let nameRange = Range(match.range(at: 1), in: text),
                  let bodyRange = Range(match.range(at: 2), in: text) else { continue }
            let written = String(text[nameRange])
            guard let name = toolNames.first(where: { $0 == written || $0.replacingOccurrences(of: "_", with: "") == written.lowercased() }) else { continue }
            calls.insert(ToolCall(function: .init(name: name, arguments: arguments(in: String(text[bodyRange])))), at: 0)
            if let cleanRange = clean.range(of: String(text[whole])) { clean.removeSubrange(cleanRange) }
        }
        if !calls.isEmpty {
            clean = clean.replacingOccurrences(of: #"<\|?/?tool_call\|?>"#, with: "", options: .regularExpression)
        }
        return (clean.trimmingCharacters(in: .whitespacesAndNewlines), calls)
    }

    /// Reads `key: value` pairs where a string is wrapped in quotes or in the model's own quote token.
    private static func arguments(in body: String) -> [String: JSONValue] {
        let normalized = body.replacingOccurrences(of: "<|\"|>", with: "\"")
        var result: [String: JSONValue] = [:]
        var index = normalized.startIndex
        func skipSpace() {
            while index < normalized.endIndex, normalized[index].isWhitespace || normalized[index] == "," { index = normalized.index(after: index) }
        }
        while index < normalized.endIndex {
            skipSpace()
            var key = ""
            while index < normalized.endIndex, normalized[index] != ":" {
                key.append(normalized[index])
                index = normalized.index(after: index)
            }
            guard index < normalized.endIndex else { break }
            index = normalized.index(after: index)
            skipSpace()
            guard index < normalized.endIndex else { break }
            var value = ""
            if normalized[index] == "\"" {
                index = normalized.index(after: index)
                while index < normalized.endIndex, normalized[index] != "\"" {
                    value.append(normalized[index])
                    index = normalized.index(after: index)
                }
                if index < normalized.endIndex { index = normalized.index(after: index) }
                result[clean(key)] = .string(value)
            } else {
                while index < normalized.endIndex, normalized[index] != "," {
                    value.append(normalized[index])
                    index = normalized.index(after: index)
                }
                let trimmed = value.trimmingCharacters(in: .whitespaces)
                result[clean(key)] = Double(trimmed).map(JSONValue.number) ?? .string(trimmed)
            }
        }
        return result
    }

    private static func clean(_ key: String) -> String {
        key.trimmingCharacters(in: CharacterSet(charactersIn: " \"'"))
    }
}

enum AgentStop: Error {
    /// The user said no to a confirmation, so the turn ended without the model's comment.
    case declined
    case unverified
}

/// One conversation with a tool-calling model served by Ollama. The fast brain and the local
/// on-demand brain are the same loop with a different `BrainConfig`.
@MainActor
final class Agent {
    private let ollama: OllamaClient
    private let toolbox: Toolbox
    private(set) var history: [ChatMessage] = []
    private var historyGeneration = 0

    var onSentence: (String) -> Void = { _ in }
    var onToolCall: (String, [String: JSONValue]) -> Void = { _, _ in }
    var onToolResult: (String, String) -> Void = { _, _ in }
    /// The reply so far, as it is written, for showing before it is spoken.
    var onPartial: (String) -> Void = { _ in }

    init(ollama: OllamaClient, toolbox: Toolbox) {
        self.ollama = ollama
        self.toolbox = toolbox
    }

    func reset() {
        historyGeneration += 1
        history = []
    }

    /// Restores the tail of an earlier conversation, so a restart does not wipe the thread.
    func restore(_ messages: [ChatMessage]) {
        history = messages
    }

    /// The last few exchanges, whole: what was said, the tool calls and their results. Saving only the
    /// spoken lines would show the model a past where it claimed actions without calling tools, and it
    /// would copy that. Screenshots are left out.
    var savedTail: [ChatMessage] {
        var tail = Array(history.suffix(16))
        while let first = tail.first, first.role != "user" { tail.removeFirst() }
        return tail.map { message in
            var copy = message
            copy.images = nil
            return copy
        }
    }

    /// Runs one user turn to completion and returns everything the model said. `context` holds notes for this message
    /// only; they leave the history afterwards, so later prompts start the same way and are read from cache.
    func respond(to userText: String, context: String = "", system: String, config: BrainConfig) async throws -> String {
        let checkpoint = history
        let generation = historyGeneration
        history.append(.user(context.isEmpty ? userText : "[\(context)]\n\n\(userText)"))
        trimHistory()
        let mine = history.lastIndex { $0.role == "user" }
        defer {
            if let mine, history.indices.contains(mine), history[mine].role == "user", history[mine].content.contains(userText) {
                history[mine].content = userText
            }
        }
        do {
            let response = try await converse(userText, system: system, config: config)
            try Task.checkCancellation()
            guard historyGeneration == generation else { throw CancellationError() }
            return response
        } catch {
            if historyGeneration == generation { history = checkpoint }
            throw error
        }
    }

    /// What was handled without this brain, so "e pra ela?" still makes sense to it.
    func note(_ said: String, _ reply: String) {
        history.append(.user(said))
        history.append(.assistant(reply))
        trimHistory()
    }

    /// Has Ollama read the instructions and the conversation so far, so the next question is answered without that wait.
    func prime(system: String, config: BrainConfig) async {
        let tools = Toolbox.schemas(includeDelegate: config.includeDelegate)
        let messages = [ChatMessage.system(system)] + history + [.user(".")]
        let stream = ollama.chat(model: config.model, messages: messages, tools: tools, think: config.think,
                                 keepAlive: config.keepAlive, contextSize: config.contextSize, maxTokens: 1)
        do { for try await _ in stream {} } catch {}
    }

    private func converse(_ userText: String, system: String, config: BrainConfig) async throws -> String {
        // For an order, nothing is spoken until a tool has actually been called: a small model will
        // otherwise say "raising the volume" and stop there.
        let expectAction = Self.looksLikeAnOrder(userText)
        var insisted = false

        var said: [String] = []
        var sawFirstToken = false
        var usedTools = false
        var nudged = false
        let tools = Toolbox.schemas(includeDelegate: config.includeDelegate)
        let toolNames = Set(tools.compactMap { ($0["function"] as? [String: Any])?["name"] as? String })

        for step in 0..<config.maxSteps {
            try Task.checkCancellation()
            var content = ""
            var calls: [ToolCall] = []
            var chunker = SentenceChunker()
            // Buffer action replies until the final tool outcome is known. A model can
            // otherwise announce success before requesting a click in the same stream.
            let holding = expectAction || usedTools
            var held: [String] = []
            func speak(_ raw: String) {
                let sentence = raw.trimmingCharacters(in: .whitespaces)
                guard !sentence.isEmpty else { return }
                if holding { held.append(sentence) } else { said.append(sentence); onSentence(sentence) }
            }

            let stream = ollama.chat(
                model: config.model, messages: [.system(system)] + history, tools: tools,
                think: config.think, keepAlive: config.keepAlive, contextSize: config.contextSize)
            for try await event in stream {
                // A stopped turn must go quiet at once, even with text still arriving from the model.
                try Task.checkCancellation()
                switch event {
                case .content(let text):
                    if !sawFirstToken { sawFirstToken = true; Trace.mark("first token") }
                    content += text
                    if !holding, !content.contains("{") { onPartial(content) }
                    for sentence in chunker.feed(text) { speak(sentence) }
                case .toolCalls(let batch):
                    if !sawFirstToken { sawFirstToken = true; Trace.mark("first token") }
                    calls += batch
                case .done:
                    break
                }
            }
            // Anything still unspoken may hold a tool call written as text: run it, and never say it.
            let written = TextToolCalls.extract(from: content, toolNames: toolNames)
            if written.calls.isEmpty {
                if let rest = chunker.flush() { speak(rest) }
            } else {
                calls += written.calls
                content = written.clean
                if let rest = chunker.flush() {
                    let speakable = TextToolCalls.extract(from: rest, toolNames: toolNames).clean
                    if !speakable.isEmpty, !speakable.contains("{") { speak(speakable) }
                }
            }
            if expectAction && !usedTools && !insisted, calls.isEmpty {
                // An order answered with words only. Ask once more, plainly, and say nothing yet.
                insisted = true
                if let last = history.indices.last, history[last].role == "user" {
                    history[last].content += "\n(If this needs something done on the Mac, call the tool now instead of describing it. If it is only a question, answer it.)"
                }
                continue
            }
            history.append(.assistant(content, calls: calls))

            if calls.isEmpty {
                // Small models sometimes go quiet halfway through a job. Ask once before giving up.
                let text = content.trimmingCharacters(in: .whitespacesAndNewlines)
                if text.isEmpty, usedTools, !nudged {
                    nudged = true
                    history.removeLast()
                    history.append(.user("Continue the job. If it is already finished, say what you did in one short sentence."))
                    continue
                }
                // Or they promise an action and stop without taking it.
                if !usedTools, !nudged, Self.soundsLikeAPromise(text) {
                    nudged = true
                    history.removeLast()
                    if let last = history.indices.last, history[last].role == "user" {
                        history[last].content += "\n(Act now by calling a tool. Do not announce it first.)"
                    }
                    continue
                }
                guard !toolbox.unconfirmedAction, !text.isEmpty,
                      !toolbox.unsupportedClaim(text, for: userText) else { throw AgentStop.unverified }
                if holding {
                    for sentence in held { said.append(sentence); onSentence(sentence) }
                }
                return said.joined(separator: " ")
            }
            usedTools = true

            var screenshots: [String] = [], added: [String] = []
            for call in calls {
                try Task.checkCancellation()
                onToolCall(call.function.name, call.function.arguments)
                // A small model may make up a tool it was never given.
                let given = Toolbox.specs.contains { $0.name == call.function.name } || call.function.name == Toolbox.delegateSpec.name
                let outcome = given ? await toolbox.execute(call.function.name, call.function.arguments) : ToolOutcome(text: "There is no tool called \(call.function.name).")
                onToolResult(call.function.name, outcome.text)
                history.append(.tool(call.function.name, outcome.text))
                if outcome.declined {
                    if let addition = outcome.addition { added.append(addition) }
                    added.reversed().forEach(toolbox.putBack)
                    history.append(.assistant("Cancelled. Nothing was done."))
                    throw AgentStop.declined
                }
                if let image = outcome.imageBase64 { screenshots.append(image) }
                if let addition = outcome.addition { added.append(addition) }
            }
            if !screenshots.isEmpty {
                history.append(.user("This is the screenshot you asked for.", images: screenshots))
            }
            // After the last step nobody would read it.
            if step == config.maxSteps - 1 { added.reversed().forEach(toolbox.putBack) }
            else if !added.isEmpty { history.append(.user("Add this to what I asked, and keep going: \(added.joined(separator: " "))")) }
        }
        throw AgentStop.unverified
    }

    nonisolated private static let orderVerbs: Set<String> = [
        "abre", "abra", "abrir", "fecha", "feche", "fechar", "encerra", "encerre", "clica", "clique", "clicar", "aperta", "aperte",
        "apertar", "pressiona", "pressione", "digita", "digite", "digitar", "escreve", "escreva", "pesquisa", "pesquise", "pesquisar",
        "procura", "procure", "busca", "busque", "aumenta", "aumente", "aumentar", "baixa", "baixe", "abaixa", "abaixe", "diminui",
        "diminua", "muta", "silencia", "silencie", "sobe", "suba", "desce", "volume", "coloca", "coloque", "bota", "salva", "salve",
        "cria", "crie", "manda", "mande", "envia", "envie", "inicia", "inicie", "troca", "troque", "seleciona", "selecione", "rola",
        "vai", "va", "volta", "volte", "avanca", "joga", "jogue", "apaga", "apague", "anexa", "anexe", "entra", "entre", "copia", "copie",
        "cola", "cole", "desfaz", "desfaca", "refaz", "responde", "responda", "marca", "marque", "desmarca", "liga", "ligue", "desliga",
        "desligue", "toca", "toque", "pausa", "pause", "poe", "role", "arrasta", "arraste", "move", "mova", "renomeia", "exclui", "exclua", "ordena", "ordene", "filtra", "filtre", "organiza", "organize", "ativa", "ative", "desativa", "desative",
        "muda", "mude", "mudar", "gira", "gire", "vira", "vire", "duplica", "duplique", "exporta", "exporte", "compartilha", "compartilhe", "ejeta", "ejete", "esvazia", "esvazie",
        "bloqueia", "bloqueie", "favorita", "favorite", "curte", "curta", "tira", "tire", "esconde", "esconda", "oculta", "oculte", "exibe", "exiba", "pula", "pule", "acende", "acenda",
        "deixa", "deixe", "ajusta", "ajuste", "roda", "rode", "executa", "execute", "instala", "instale", "compra", "compre", "paga", "pague",
        "remove", "remova", "limpa", "limpe", "clear", "download", "print", "refresh", "reload", "adiciona", "adicione", "minimiza", "maximiza", "atualiza", "atualize", "imprime", "imprima", "encaminha", "encaminhe", "arquiva", "arquive",
        "open", "close", "quit", "click", "press", "tap", "type", "search", "google", "turn", "raise", "lower", "mute", "unmute",
        "set", "launch", "start", "switch", "save", "create", "send", "scroll", "select", "go", "navigate",
        "undo", "redo", "copy", "paste", "attach", "write", "reply", "delete", "play", "drag", "rename",
    ]

    nonisolated static func isOrderVerb(_ word: String) -> Bool {
        // "Enviar" is how a recognizer often writes "envia".
        orderVerbs.contains(word) || word.count > 4 && word.hasSuffix("r") && orderVerbs.contains(String(word.dropLast()))
    }

    /// True when the request opens with a verb that asks for something to be done on the Mac.
    nonisolated static func looksLikeAnOrder(_ text: String) -> Bool {
        let firstLine = text.split(whereSeparator: \.isNewline).first.map(String.init) ?? text
        guard !firstLine.contains("?") else { return false }
        let folded = firstLine.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil)
        let words = folded.split(whereSeparator: { !$0.isLetter }).map(String.init)
        let polite: Set<String> = ["por", "favor", "please", "pode", "voce", "can", "could", "you", "flux", "ei", "hey", "agora", "now", "e", "and"]
        guard let verb = words.first(where: { !polite.contains($0) }) else { return false }
        return isOrderVerb(verb)
    }

    /// A direct action claim needs more evidence than a model's own sentence or a screen read.
    nonisolated static func claimsAction(_ text: String) -> Bool {
        let line = text.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return line.contains(/^(?:(?:ok|claro|certo|sure)[,!. ]+)?(?:(?:eu |ja |i |i've )*(?:pronto|feito|lancei|iniciei|comecei|started|launched|marquei|agendei|anotei|criei|adicionei|risquei|rascunhei|rodei|ativei|cliquei|apertei|pressionei|enviei|mandei|escrevi|digitei|abri|fechei|apaguei|salvei|rolei|concluido|done|added|created|scheduled|clicked|pressed|sent|typed|opened|closed|deleted|saved|scrolled)|(?:a )?mensagem (?:foi )?enviada|(?:(?:o|a|um|uma) )?(?:lembrete|evento|nota|rascunho|threads?|reminder|event|note)\b.{0,60}\b(?:criad|marcad|agendad|adicionad|salv|lancad|iniciad|abert|started|launched|created|added)[a-z]*|message (?:was )?sent)\b/)
    }

    /// Says anywhere that something was done: “A thread está aberta. Quer mais alguma coisa?” is not a question about what is missing.
    nonisolated static func saysDone(_ text: String) -> Bool {
        // "Nada foi enviado" and "não cliquei" say the opposite.
        let claims = AppIndex.fold(text).replacingOccurrences(of: #"\b(?:nao|nada|nem|nenhum\w*|sem|not|nothing|never)\b(?:\s+\w+){0,4}"#, with: "", options: .regularExpression)
        return claims.contains(/\b(?:pronto|feito|cliquei|apertei|pressionei|enviei|mandei|fechei|apaguei|exclui|copiei|salvei|escrevi|digitei|arrastei|rolei|comprei|publiquei|removi|(?:enviad|mandad|fechad|apagad|excluid|copiad|salv|clicad|publicad|comprad|removid|escrit)[oa]s?|clicked|pressed|sent|closed|deleted|copied|saved|typed|dragged|removed|lancei|iniciei|comecei|abri|criei|marquei|agendei|anotei|adicionei|risquei|(?:lancad|iniciad|abert|criad|marcad|agendad|anotad|adicionad)[oa]s?|na agenda|started|launched|created|added|opened|scheduled|done)\b/)
    }

    /// Says that something was not done, or asks what is needed for it.
    nonisolated static func admitsFailure(_ text: String) -> Bool {
        text.contains("?") && !saysDone(text) || AppIndex.fold(text).contains(/\b(?:nao (?:\w+ )?(?:consegui|deu|da|achei|encontrei|existe|ha|tem|tenho|esta|foi|pude|posso|abri|iniciei|lancei|marquei|criei|anotei)|nenhum|nenhuma|couldn.?t|could not|can.?t|cannot|there(?: i|.)s no|was not|is not|isn.?t|did not|didn.?t)\b/)
    }

    /// "Anota", "me lembra de", "agenda": orders that may come anywhere in the sentence and are not about a window.
    nonisolated static func asksToRecord(_ text: String) -> Bool {
        guard !text.contains("?") else { return false }
        return AppIndex.fold(text).contains(/\b(?:anot(?:a|e|ar)|agend(?:a|e|ar)|marc(?:a|ar)|marque|lembr(?:a|e|ar)|rascunh(?:a|e|ar)|risc(?:a|ar)|risque|(?:lanc|inici)(?:a|e|ar)\b.*\bthreads?|remind|schedule|draft|note down)\b/)
    }

    nonisolated static func soundsLikeAPromise(_ text: String) -> Bool {
        let opening = text.lowercased().prefix(40)
        let starts = ["vou ", "irei ", "deixa eu ", "deixe-me ", "estou abrindo", "abrindo ", "um momento", "só um",
                      "i'll ", "i will ", "let me ", "i'm going to ", "i am going to ", "opening ", "one moment", "sure, i'll", "claro, vou"]
        return starts.contains { opening.hasPrefix($0) }
    }

    /// Keeps the prompt small for a small model: recent turns only, and no screenshots from earlier turns.
    private func trimHistory() {
        let limit = 24
        if history.count > limit {
            var tail = Array(history.suffix(limit))
            while let first = tail.first, first.role != "user" { tail.removeFirst() }
            history = tail
        }
        for index in history.indices { history[index].images = nil }
    }
}
