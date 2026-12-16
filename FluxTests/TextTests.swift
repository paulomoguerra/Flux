import Testing
@testable import Flux

@Suite struct SentenceChunkerTests {
    @Test func cutsAtSentenceEndsAndKeepsTheRest() {
        var chunker = SentenceChunker()
        var out = chunker.feed("Abri a calculadora para você. O resultado")
        #expect(out == ["Abri a calculadora para você."])
        out = chunker.feed(" é oitenta e quatro.")
        #expect(out.isEmpty)
        #expect(chunker.flush() == "O resultado é oitenta e quatro.")
        #expect(chunker.flush() == nil)
    }

    @Test func doesNotCutInsideNumbersOrAfterShortAbbreviations() {
        var chunker = SentenceChunker()
        #expect(chunker.feed("Pi is 3.14 and e.g. this stays").isEmpty)
        #expect(chunker.flush() == "Pi is 3.14 and e.g. this stays")
    }

    @Test func firstClauseOfALongOpeningSentenceComesEarly() {
        var chunker = SentenceChunker()
        let out = chunker.feed("A capital da França é Paris, uma cidade muito bonita às margens do rio Sena, conhecida")
        #expect(out == ["A capital da França é Paris,"])
    }

    @Test func questionAndExclamationCutEvenWhenShort() {
        var chunker = SentenceChunker()
        #expect(chunker.feed("Sério? Pronto! Tudo certo") == ["Sério?", "Pronto!"])
    }
}

@Suite struct LanguageTests {
    @Test(arguments: [("Abre a calculadora", Lang.pt), ("Que horas são?", .pt), ("Sim.", .pt), ("Pronto.", .pt),
                      ("Fecha o Safari", .pt), ("Clica em Novo Documento", .pt), ("Pesquisa a previsão do tempo", .pt),
                      ("Open Safari", .en), ("What's on my screen?", .en), ("Yes.", .en), ("Done.", .en),
                      ("Click the send button", .en), ("Tell me the time", .en)])
    func shortCommands(text: String, expected: Lang) {
        #expect(Speechify.language(of: text, fallback: expected == .pt ? .en : .pt) == expected)
    }

    @Test func unknownWordsKeepThePreviousLanguage() {
        #expect(Speechify.language(of: "Spotify", fallback: .pt) == .pt)
        #expect(Speechify.language(of: "Spotify", fallback: .en) == .en)
    }

    @Test func speechTextLosesMarkupAndEmoji() {
        #expect(Speechify.clean("**Pronto!** Abri o [site](https://apple.com) 🎉") == "Pronto! Abri o site")
        #expect(Speechify.clean("- item `code`") == "item code")
    }
}

@Suite struct TreeParserTests {
    private let tree = """
    - [0] AXWindow "Calculadora" [id=main actions=[raise]]
        - AXStaticText = "48" (Editar campo)
        - [1] AXButton (Apagar) [id=Delete help="Apagar o último dígito ou operação inserida" actions=[press]]
        - [2] AXButton (Limpar Tudo) [id=AllClear actions=[press]]
        - [5] AXButton (7) [id=Seven actions=[press]]
      - [21] AXToolbar
        - [24] AXButton [actions=[press]]
        - [30] AXTextField = "apple.com" (Endereço) [actions=[confirm]]
        - [31] AXTextField [actions=[confirm]]
    - [27] AXMenuBar [actions=[cancel]] (menus collapsed: closed menus are not read)
      - [28] AXMenuBarItem "Apple" [actions=[cancel,press,pick]]
    """

    @Test func listsNamedControlsAndText() {
        let parsed = TreeParser.parse(tree)
        #expect(parsed.lines.contains("[1] Button \"Apagar\""))
        #expect(parsed.lines.contains("[2] Button \"Limpar Tudo\""))
        #expect(parsed.lines.contains("[5] Button \"7\""))
        #expect(parsed.lines.contains("text \"48 – Editar campo\""))
        #expect(parsed.lines.contains("[30] TextField \"Endereço\" = \"apple.com\""))
        #expect(parsed.lines.contains("[31] TextField"))
    }

    @Test func hidesStructureAndNamelessButtonsButRemembersThem() {
        let parsed = TreeParser.parse(tree)
        #expect(!parsed.lines.contains { $0.hasPrefix("[0]") || $0.hasPrefix("[21]") || $0.hasPrefix("[24]") || $0.hasPrefix("[28]") })
        #expect(parsed.rows[24] == Toolbox.Row(role: "Button", label: ""))
        #expect(parsed.rows[1]?.label == "Apagar")
    }
}

@Suite struct AgentTests {
    @Test(arguments: ["Vou aumentar o volume para o máximo.", "I'll open Safari for you.", "Let me check that.", "Claro, vou abrir agora."])
    func promisesAreRecognised(text: String) {
        #expect(Agent.soundsLikeAPromise(text))
    }

    @Test(arguments: ["A capital da França é Paris.", "The answer is 12.", "Abri a calculadora para você.", "Você quer que eu abra o Safari?"])
    func plainAnswersAreNot(text: String) {
        #expect(!Agent.soundsLikeAPromise(text))
    }
}

@Suite struct TextToolCallTests {
    private let tools: Set<String> = ["open_app", "find", "press", "set_volume", "look"]

    @Test func aCallInTheModelsOwnMarkupIsRecovered() {
        let found = TextToolCalls.extract(from: "open_app{name:<|\"|>Calculadora<|\"|>}<tool_call|>", toolNames: tools)
        #expect(found.clean.isEmpty)
        #expect(found.calls == [ToolCall(function: .init(name: "open_app", arguments: ["name": .string("Calculadora")]))])
    }

    @Test func wordsBeforeTheCallAreKeptAndTheCallIsNot() {
        let found = TextToolCalls.extract(from: "Vou aumentar o volume. set_volume{level: \"up\"}", toolNames: tools)
        #expect(found.clean == "Vou aumentar o volume.")
        #expect(found.calls.first?.function.name == "set_volume")
        #expect(found.calls.first?.function.arguments["level"] == .string("up"))
    }

    @Test func numbersAndSquashedNamesAreUnderstood() {
        let found = TextToolCalls.extract(from: "<|tool_call>call:press{row:5}<tool_call|> then openapp{name:<|\"|>Notas<|\"|>}", toolNames: tools)
        #expect(found.calls.map(\.function.name) == ["press", "open_app"])
        #expect(found.calls.first?.function.arguments["row"]?.intValue == 5)
        let empty = TextToolCalls.extract(from: "look{}<tool_call|>", toolNames: tools)
        #expect(empty.calls.map(\.function.name) == ["look"])
    }

    @Test func ordinaryTextIsLeftAlone() {
        for text in ["A capital da França é Paris.", "Use {braces} carefully.", "delete_everything{now: true}"] {
            let found = TextToolCalls.extract(from: text, toolNames: tools)
            #expect(found.calls.isEmpty)
            #expect(found.clean == text)
        }
    }
}

@Suite struct OrderTests {
    @Test(arguments: ["Aumenta o volume", "Abre a calculadora", "Por favor, fecha o Safari", "Clica em Salvar", "Volume up",
                      "Turn the volume down a bit", "Can you open Notes", "Pesquisa receitas de bolo\n(Responda em português do Brasil.)"])
    func ordersAreRecognised(text: String) {
        #expect(Agent.looksLikeAnOrder(text))
    }

    @Test(arguments: ["Quanto é 7 vezes 8?", "What is the capital of Japan?", "Me conta uma curiosidade sobre gatos", "Que horas são?",
                      "Você pode abrir o Safari?", "Meu chefe se chama Carlos", "Quantos dias tem fevereiro?"])
    func questionsAndRemarksAreNot(text: String) {
        #expect(!Agent.looksLikeAnOrder(text))
    }
}
