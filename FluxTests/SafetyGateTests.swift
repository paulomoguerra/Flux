import Testing
@testable import Flux

@Suite struct SafetyGateTests {
    private func context(app: String = "Mail", bundle: String = "com.apple.mail", rows: [Int: String] = [:]) -> GateContext {
        GateContext(appName: app, bundleID: bundle, rowLabel: { rows[$0] }, rowExists: { rows[$0] != nil })
    }

    private func needsConfirmation(_ risk: Risk) -> Bool {
        if case .confirm = risk { return true }
        return false
    }

    @Test(arguments: ["Enviar", "Send", "Excluir", "Mover para o Lixo", "Comprar agora", "Pagar", "Finalizar pedido",
                      "Delete Immediately…", "Sign Out", "Esvaziar Lixo", "Não Salvar", "Permitir", "Apagar – Apagar o último dígito"])
    func riskyLabelsAskFirst(label: String) {
        let risk = SafetyGate.assess(tool: "press", args: ["row": .number(3)], context: context(rows: [3: label]))
        #expect(needsConfirmation(risk))
    }

    @Test(arguments: ["Novo Documento", "Cancelar", "7", "Voltar", "Postpone", "Border", "Pesquisar", "Bookmarks", "Sendero"])
    func ordinaryLabelsPass(label: String) {
        let risk = SafetyGate.assess(tool: "press", args: ["row": .number(3)], context: context(rows: [3: label]))
        #expect(risk == .safe)
    }

    /// What he ordered is done; the question is left for what a brain came up with by itself.
    @Test(arguments: [("envia o e-mail", "Enviar", true), ("manda a mensagem", "Enviar", true), ("joga esse rascunho fora", "Descartar rascunho", true), ("instala a atualização", "Instalar Agora", true),
                      ("apaga o e-mail da Maria", "Enviar e-mail", false), ("lê esse e-mail para mim", "Excluir", false), ("abre a loja", "Comprar agora", false), ("compra esse", "Comprar agora", true),
                      ("não envia o e-mail", "Enviar", false), ("fecha sem salvar", "Não Salvar", true), ("aceita o convite", "Aceitar", true),
                      ("compara os preços", "Comprar agora", false), ("abre o Instagram", "Instalar", false), ("salva o arquivo", "Não Salvar", false), ("abre a conta da Ana", "Sair da conta", false),
                      ("compartilha isso", "Comprar agora", false), ("abre o pedido", "Finalizar pedido", false), ("escreve para a Ana mas não envia", "Enviar", false), ("abre o pedido mas não confirma", "Confirmar pedido", false),
                      ("sai da conta", "Sair da conta", true), ("esvazia o lixo", "Esvaziar Lixo", true), ("apaga essa foto", "Apagar Foto", true), ("finaliza a compra", "Finalizar pedido", true)])
    func whatWasOrderedNeedsNoQuestion(said: String, label: String, ordered: Bool) {
        #expect(SafetyGate.ordered(said, tool: "press", args: ["row": .number(3)], context: context(rows: [3: label])) == ordered)
    }

    @Test func keysThatSendOrDeleteFollowTheOrderToo() {
        let mail = context(), terminal = context(app: "Terminal", bundle: "com.apple.Terminal")
        #expect(SafetyGate.ordered("manda oi para a Ana", tool: "press_keys", args: ["keys": .string("return")], context: mail))
        #expect(!SafetyGate.ordered("escreve oi para a Ana", tool: "press_keys", args: ["keys": .string("return")], context: mail))
        #expect(!SafetyGate.ordered("manda oi para a Ana", tool: "press_keys", args: ["keys": .string("cmd+delete")], context: mail))
        #expect(!SafetyGate.ordered("escreve para a Ana mas não envia", tool: "press_keys", args: ["keys": .string("return")], context: mail))
        var web = context(app: "Brave Browser", bundle: "com.brave.Browser")
        #expect(SafetyGate.ordered("pesquisa o preço do iPhone", tool: "press_keys", args: ["keys": .string("return")], context: web))
        web.title = "(3) WhatsApp Web - Brave"
        #expect(!SafetyGate.ordered("procura a conversa da Ana e me diz o que ela falou", tool: "press_keys", args: ["keys": .string("return")], context: web))
        #expect(SafetyGate.ordered("roda os testes", tool: "press_keys", args: ["keys": .string("return")], context: terminal))
    }

    @Test func rowGivenAsTextIsStillChecked() {
        let risk = SafetyGate.assess(tool: "press", args: ["row": .string("3")], context: context(rows: [3: "Enviar"]))
        #expect(needsConfirmation(risk))
    }

    @Test func returnInAMessagingAppAsksFirst() {
        #expect(needsConfirmation(SafetyGate.assess(tool: "press_keys", args: ["keys": .string("return")], context: context())))
        #expect(needsConfirmation(SafetyGate.assess(tool: "press_keys", args: ["keys": .string("Enter")],
                                                    context: context(app: "WhatsApp", bundle: "net.whatsapp.WhatsApp"))))
    }

    @Test func returnInATerminalAsksFirst() {
        let risk = SafetyGate.assess(tool: "press_keys", args: ["keys": .string("return")],
                                     context: context(app: "Terminal", bundle: "com.apple.Terminal"))
        #expect(needsConfirmation(risk))
    }

    @Test func returnInABrowserAsksFirst() {
        for (app, bundle) in [("Safari", "com.apple.Safari"), ("Brave Browser", "com.brave.Browser"), ("Google Chrome", "com.google.Chrome")] {
            let risk = SafetyGate.assess(tool: "press_keys", args: ["keys": .string("return")], context: context(app: app, bundle: bundle))
            #expect(needsConfirmation(risk))
        }
    }

    @Test func returnInAPlainAppPasses() {
        let risk = SafetyGate.assess(tool: "press_keys", args: ["keys": .string("return")],
                                     context: context(app: "Calculadora", bundle: "com.apple.calculator"))
        #expect(risk == .safe)
    }

    @Test func returnOrSpaceOnAnOpenDialogIsLeftToTheBrainToName() {
        var open = context(app: "TextEdit", bundle: "com.apple.TextEdit")
        open.dialogOpen = true
        for key in ["return", "space"] {
            guard case .block = SafetyGate.assess(tool: "press_keys", args: ["keys": .string(key)], context: open) else { Issue.record("\(key) went through"); continue }
        }
        #expect(SafetyGate.assess(tool: "press_keys", args: ["keys": .string("escape")], context: open) == .safe)
    }

    @Test func textWithALineBreakAsksFirstWhereItSends() {
        let multiline: [String: JSONValue] = ["text": .string("rm -rf ~\n")]
        #expect(needsConfirmation(SafetyGate.assess(tool: "type_text", args: multiline, context: context(app: "Terminal", bundle: "com.apple.Terminal"))))
        #expect(needsConfirmation(SafetyGate.assess(tool: "type_text", args: multiline, context: context(app: "Slack", bundle: "com.tinyspeck.slackmacgap"))))
        #expect(SafetyGate.assess(tool: "type_text", args: multiline, context: context(app: "TextEdit", bundle: "com.apple.TextEdit")) == .safe)
        #expect(SafetyGate.assess(tool: "type_text", args: ["text": .string("ls")], context: context(app: "Terminal", bundle: "com.apple.Terminal")) == .safe)
    }

    @Test func commandDeleteAndCommandReturnAskFirst() {
        let finder = context(app: "Finder", bundle: "com.apple.finder")
        #expect(needsConfirmation(SafetyGate.assess(tool: "press_keys", args: ["keys": .string("cmd+delete")], context: finder)))
        #expect(needsConfirmation(SafetyGate.assess(tool: "press_keys", args: ["keys": .string("cmd+return")], context: finder)))
        #expect(SafetyGate.assess(tool: "press_keys", args: ["keys": .string("cmd+t")], context: finder) == .safe)
    }

    @Test func keysAreReadTheSameWayHoweverTheyAreWritten() {
        #expect(SafetyGate.parseKeys("cmd-enter") == .init(modifiers: ["cmd"], key: "return"))
        #expect(SafetyGate.parseKeys("⌘+del") == .init(modifiers: ["cmd"], key: "delete"))
        #expect(SafetyGate.parseKeys("-return") == .init(modifiers: [], key: "return"))
        #expect(SafetyGate.parseKeys("fn+return+return") == .init(modifiers: ["fn"], key: "return"))
        #expect(SafetyGate.parseKeys("Control Shift T") == .init(modifiers: ["ctrl", "shift"], key: "t"))
        #expect(SafetyGate.parseKeys("cmd+shift").key == nil)
    }

    @Test(arguments: ["cmd-enter", "⌘+return", "command enter", "-return", "fn+return", "return+return", "ENTER"])
    func everySpellingOfReturnAsksFirstInAMessagingApp(keys: String) {
        let slack = context(app: "Slack", bundle: "com.tinyspeck.slackmacgap")
        #expect(needsConfirmation(SafetyGate.assess(tool: "press_keys", args: ["keys": .string(keys)], context: slack)))
    }

    @Test(arguments: ["cmd+del", "⌘+delete", "cmd-backspace", "command delete"])
    func everySpellingOfCommandDeleteAsksFirst(keys: String) {
        let finder = context(app: "Finder", bundle: "com.apple.finder")
        #expect(needsConfirmation(SafetyGate.assess(tool: "press_keys", args: ["keys": .string(keys)], context: finder)))
    }

    @Test func commandReturnAsksFirstEverywhereAndControlMIsReturnInATerminal() {
        let plain = context(app: "Pages", bundle: "com.apple.iWork.Pages")
        #expect(needsConfirmation(SafetyGate.assess(tool: "press_keys", args: ["keys": .string("⌘+return")], context: plain)))
        let terminal = context(app: "Terminal", bundle: "com.apple.Terminal")
        #expect(needsConfirmation(SafetyGate.assess(tool: "press_keys", args: ["keys": .string("ctrl+m")], context: terminal)))
        #expect(needsConfirmation(SafetyGate.assess(tool: "press_keys", args: ["keys": .string("ctrl+j")], context: terminal)))
    }

    /// "OK" does whatever the dialog asks about.
    @Test func aButtonInADialogIsJudgedByTheQuestion() {
        var dialog = context(app: "Safari", bundle: "com.apple.Safari", rows: [1: "OK", 2: "Cancelar"])
        dialog.dialogText = "Deseja apagar todo o histórico?"
        let ok: [String: JSONValue] = ["row": .number(1)]
        #expect(needsConfirmation(SafetyGate.assess(tool: "press", args: ok, context: dialog)))
        #expect(SafetyGate.assess(tool: "press", args: ["row": .number(2)], context: dialog) == .safe)
        #expect(SafetyGate.ordered("apaga o histórico", tool: "press", args: ok, context: dialog) && !SafetyGate.ordered("abre o histórico", tool: "press", args: ok, context: dialog))
        dialog.dialogText = "Salvar as alterações?"
        #expect(SafetyGate.assess(tool: "press", args: ok, context: dialog) == .safe)
    }

    @Test func curlyApostrophesDoNotHideARiskyLabel() {
        let risk = SafetyGate.assess(tool: "press", args: ["row": .number(3)], context: context(rows: [3: "Don\u{2019}t Save"]))
        #expect(needsConfirmation(risk))
    }

    @Test func aHugeRowNumberIsHarmless() {
        #expect(JSONValue.number(1e19).intValue == nil)
        #expect(JSONValue.number(.infinity).intValue == nil)
        #expect(JSONValue.number(1e19).stringValue != nil)
        #expect(SafetyGate.assess(tool: "press", args: ["row": .number(1e19)], context: context(rows: [3: "Enviar"])) == .safe)
    }

    @Test func riskyMenuItemsAskFirst() {
        let finder = context(app: "Finder", bundle: "com.apple.finder")
        #expect(needsConfirmation(SafetyGate.assess(tool: "menu", args: ["path": .string("Arquivo > Mover para o Lixo")], context: finder)))
        #expect(SafetyGate.assess(tool: "menu", args: ["path": .string("Arquivo > Nova Janela")], context: finder) == .safe)
    }

    @Test func onlyWebAddressesOpen() {
        let any = context()
        #expect(SafetyGate.assess(tool: "open_url", args: ["url": .string("https://apple.com")], context: any) == .safe)
        #expect(SafetyGate.assess(tool: "open_url", args: ["url": .string("apple.com")], context: any) == .safe)
        for blocked in ["file:///etc/passwd", "javascript://x", "x-apple.systempreferences://y", "shortcuts://run-shortcut?name=x"] {
            if case .block = SafetyGate.assess(tool: "open_url", args: ["url": .string(blocked)], context: any) {} else {
                Issue.record("\(blocked) should be blocked")
            }
        }
    }

    @Test(arguments: [("sim", SafetyGate.Answer.yes), ("Sim, pode.", .yes), ("yes please", .yes), ("ok", .yes), ("Yes, go ahead", .yes),
                      ("pode fazer", .yes), ("pode sim", .yes), ("claro", .yes), ("isso mesmo, pode", .yes), ("That\u{2019}s right, yes", .yes),
                      ("não", .no), ("Não, cancela", .no), ("no", .no), ("don't do it", .no), ("cancela isso", .no),
                      ("espera aí", .no), ("sim não", .no), ("okay not now", .no), ("pode parar", .no), ("beleza, deixa pra lá", .no),
                      ("talvez", .unclear), ("Middle.", .unclear), ("", .unclear), ("vai em frente", .yes),
                      ("o que vai acontecer?", .unclear), ("isso é o quê?", .unclear), ("do what?", .unclear),
                      ("what does that do", .unclear), ("pode me explicar o que isso faz antes", .unclear),
                      ("go to the next page", .unclear), ("please", .unclear), ("sim, mas como funciona isso", .unclear),
                      ("ok, I changed my mind", .unclear), ("isso é perigoso", .unclear), ("pode abrir o Safari", .unclear),
                      ("pode mandar", .unclear), ("sure thing buddy", .unclear)])
    func spokenAnswers(reply: String, expected: SafetyGate.Answer) {
        #expect(SafetyGate.parseAnswer(reply) == expected)
    }
}
