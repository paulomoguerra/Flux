import Foundation
import Testing
@testable import Flux

@MainActor @Suite struct SkillTests {
    private func steps(_ said: String, app: String, title: String = "") -> [SkillStep]? {
        Skill.find(said, in: SkillLibrary.fitting(SkillLibrary.builtIn, app: app, title: title))?.steps
    }
    private let video = "Siri Can Do All of This - YouTube - Brave"

    @Test func everySkillThatShipsCanBeFollowed() throws {
        let folder = try #require(Bundle.main.url(forResource: "Skills", withExtension: nil))
        let files = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil).filter { $0.pathExtension == "md" }
        let written = try files.map { try String(contentsOf: $0, encoding: .utf8).components(separatedBy: "\n### ").count - 1 }.reduce(0, +)
        #expect(written > 80 && SkillLibrary.builtIn.count == written)
        #expect(!SkillLibrary(folder: folder).guide.isEmpty)
    }

    @Test(arguments: ["muda a resolução para 720 P", "Muda a resolução do vídeo para 720p.", "coloca a qualidade em 720", "bota em 720p", "Flux, mude a qualidade para 720"])
    func theVideoQualityIsChanged(said: String) {
        #expect(steps(said, app: "Brave Browser", title: video) == [.press(["Settings", "Configurações", "Detalhes"], .last), .press(["Quality*", "Qualidade*"], .first), .press(["720p*"], .first)])
    }

    @Test(arguments: [
        ("tela cheia", "Brave Browser", "Siri - YouTube - Brave", SkillStep.press(["Full screen*", "Tela inteira*", "Tela cheia*"], .first)),
        ("tela cheia", "Notas", "", .keys("ctrl+cmd+f")),
        ("coloca em tela cheia", "Notas", "", .keys("ctrl+cmd+f")),
        ("aumenta o brilho", "Notas", "", .system("brightness", "up")),
        ("aumenta um pouco o brilho da tela", "Notas", "", .system("brightness", "up")),
        ("coloca o brilho em 40 por cento", "Notas", "", .system("brightness", "40")),
        ("abre o brilho", "Notas", "", .system("settings", "com.apple.Displays-Settings.extension")),
        ("ativa o modo escuro", "Notas", "", .system("dark_mode", "on")),
        ("tira o modo escuro", "Notas", "", .system("dark_mode", "off")),
        ("desligue o Wi-Fi", "Notas", "", .system("wifi", "off")),
        ("próxima música", "Notas", "", .system("media", "next")),
        ("para a música", "Notas", "", .system("media", "pause")),
        ("tira um print", "Notas", "", .system("screenshot", "")),
        ("esvazia a lixeira", "Notas", "", .system("empty_trash", "")),
        ("pesquisa gatos fofos no YouTube", "Notas", "", .system("link", "https://www.youtube.com/results?search_query=gatos%20fofos")),
        ("toca Djavan no Spotify", "Notas", "", .system("link", "spotify:search:Djavan")),
        ("abre a pasta downloads", "Notas", "", .system("folder", "~/Downloads")),
        ("favorita essa foto", "Fotos", "", .menu([["Imagem", "Image"], ["Adicionar aos Favoritos", "Add to Favorites"]])),
        ("tira a legenda", "Brave Browser", "Siri - YouTube - Brave", .turn(["Subtitles/closed captions*", "Legendas*"], on: false)),
        ("quero mandar um e-mail", "Mail", "", .keys("cmd+n")), ("manda o e-mail", "Mail", "", .keys("cmd+shift+d")), ("apaga o email", "Mail", "", .keys("delete")),
        ("desliga o wifi", "Notas", "", .system("wifi", "off")), ("abre as configurações de Wi-Fi", "Notas", "", .system("settings", "com.apple.wifi-settings-extension")),
        ("abre a última aba", "Brave Browser", "x - Brave", .keys("cmd+shift+t")),
        ("cria uma pasta chamada Contas de 2026", "Finder", "Downloads", .menu([["Arquivo", "File"], ["Nova Pasta", "New Folder"]])),
    ])
    func whatIsSaidFindsItsSkill(said: String, app: String, title: String, first: SkillStep) { #expect(steps(said, app: app, title: title)?.first == first || { if case .either(let a, _)? = steps(said, app: app, title: title)?.first { a == first } else { false } }()) }

    @Test(arguments: [
        ("vai em favoritos", "Fotos", ""), ("abre os favoritos", "Fotos", ""),
        ("apaga o e-mail", "Brave Browser", "Gmail - Caixa de entrada - Brave"), ("apaga a tela de login do site", "Notas", ""),
        ("tela cheia de flores", "Notas", ""), ("muda a resolução para 720", "Notas", "Roteiro do YouTube"), ("muda a resolução da foto", "Brave Browser", "Siri - YouTube - Brave"),
        ("a música parou", "Notas", ""), ("o modo escuro cansa menos", "Notas", ""), ("desliga", "Notas", ""), ("apaga", "Notas", ""), ("bom dia", "Notas", ""),
        ("você mandou o e-mail", "Mail", ""), ("apagou o arquivo", "Finder", ""), ("desligou o Wi-Fi", "Notas", ""), ("está em tela cheia", "Notas", ""), ("a próxima música é essa", "Notas", ""),
        ("renomeia o arquivo", "Finder", ""), ("muda a legenda da foto", "Notas", ""),
        ("esvazia o carrinho", "Brave Browser", "Loja - Brave"), ("bloqueia o contato", "WhatsApp", ""),
    ])
    func whatIsNotASkillStaysOut(said: String, app: String, title: String) { #expect(steps(said, app: app, title: title) == nil) }

    @Test func wordsKeepTheirAccentsAndPlace() {
        #expect(steps("procura São João na página", app: "Safari")?.last == .type("São João"))
        #expect(Skill.find("cria uma pasta nova", in: SkillLibrary.fitting(SkillLibrary.builtIn, app: "Finder", title: ""))?.steps.count == 1)
        #expect(steps("renomeia o arquivo para Capítulo Dois", app: "Finder")?.contains(.type("Capítulo Dois")) == true)
        #expect(steps("renomeia o arquivo para Orçamento final", app: "Finder")?.contains(.type("Orçamento final")) == true)
    }

    @Test func shortcutsAreRunByTheirName() {
        let all = ["Desligar o ar-condicionado", "Ligar o ar-consicionado", "Controle do BYD", "Água"].map(SystemTurn.skill(shortcut:))
        #expect(Skill.find("liga o ar condicionado", in: all)?.steps == [.system("shortcut", "Ligar o ar-consicionado")])
        #expect(Skill.find("desliga o ar-condicionado", in: all)?.steps == [.system("shortcut", "Desligar o ar-condicionado")])
        #expect(Skill.find("roda o atalho Água", in: all)?.steps == [.system("shortcut", "Água")])
        #expect(Skill.find("água", in: all) == nil)
        #expect(Skill.find("não liga o ar", in: all) == nil)
    }

    @Test func namesOfControlsAreComparedLikeAPersonWould() {
        #expect(SkillStep.fits("Mute (m)", "Mute") && SkillStep.fits("Qualidade Automático (720p60)", "Qualidade*") && SkillStep.fits("720p60", "720p*"))
        #expect(SkillStep.fits("1,5", "1.5") && SkillStep.fits("2,0", "2") && !SkillStep.fits("1,25", "1.2"))
        #expect(!SkillStep.fits("Qualidade Automático (720p60) – 720p60", "720p*") && SkillStep.fits("Mute (m) – m", "Mute"))
        #expect(!SkillStep.fits("Override video quality: 1080p", "Quality*") && SkillStep.fits("Salvar página como…", "Salvar página como"))
    }

    @Test func theUsersOwnSkillWinsAndABrokenOneIsLeftOut() {
        let mine = SkillLibrary.parse("# Mac\n\n## Notes\n- uma nota\n\n## Recipes\n### tela cheia\n- press_keys cmd+9\n\n### quebrada\n- apertar tudo\n\n### antiga\n- press \"A\"\n- type_text with the requested text\n")
        #expect(mine.map(\.title) == ["tela cheia"])
        #expect(Skill.find("tela cheia", in: SkillLibrary.fitting(mine + SkillLibrary.builtIn, app: "Notas", title: ""))?.steps == [.keys("cmd+9")])
    }

    @Test func whatWasWrittenByHandIsNeverTouched() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("flux-skills-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let hand = "# Fotos\nApps: Fotos, Photos\n\nTexto livre meu.\n\n## Notes\n- uma nota\n\n### publicar o relatório\n- press_keys cmd+1\n"
        try hand.write(to: folder.appendingPathComponent("Fotos.md"), atomically: true, encoding: .utf8)
        let book = SkillBook(folder: folder)
        var skill = book.skill(for: "Fotos")
        #expect(skill.notes == ["uma nota"] && skill.recipes.isEmpty)
        skill.record(request: "publica o relatório da semana", steps: ["press \"A\"", "press \"B\""])
        book.save(skill)
        #expect(book.skill(for: "Fotos").recipes.count == 1 && book.counts.recipes == 1)
        _ = skill.demote(request: "publica o relatório da semana")
        book.save(skill)
        #expect(try String(contentsOf: folder.appendingPathComponent("Fotos.md"), encoding: .utf8) == hand)
        #expect(Skill.find("publica o relatório", in: SkillLibrary(folder: folder).fitting(app: "Photos", title: ""))?.steps == [.keys("cmd+1")])
    }
}

@MainActor @Suite struct ReadingTests {
    private let photos = """
    - [0] AXWindow "Fotos" [actions=[raise]]
      - [87] AXOutline
        - [88] AXRow [actions=[showdefaultui,showalternateui]]
            - AXStaticText = "Mais itens"
        - [90] AXRow [actions=[showdefaultui,showalternateui]]
            - AXStaticText = "Favoritos"
            - AXImage (gostei)
        - [91] AXRow [actions=[showdefaultui,showalternateui]]
            - AXStaticText = "Apagados"
      - [100] AXButton [actions=[press]]
      - [166] AXCheckBox (Adicionar aos Favoritos) [id=x enabled=false actions=[press]]
    - [200] AXMenuBar [actions=[cancel]]
      - [201] AXMenuBarItem "Arquivo" [actions=[cancel,press,pick]]
      - [202] AXMenuBarItem "\u{200E}Conversa" [actions=[cancel,press,pick]]
    """

    @Test func aRowIsCalledByTheTextInsideIt() {
        let seen = TreeParser.parse(photos)
        let window = Screen(app: "Fotos", controls: seen.controls)
        #expect(window.mentioned(in: "vai em favoritos")?.row == 90)
        #expect(window.mentioned(in: "abre os apagados")?.row == 91)
        #expect(seen.rows[90]?.label == "Favoritos" && seen.rows[100]?.label == "")
        #expect(seen.menus == ["Arquivo", "Conversa"])
        // A control that is turned off is not a way to do anything.
        #expect(window.control(named: "Adicionar aos Favoritos") == nil)
    }

    @Test func aTaskGoesOnOnlyWhileSomethingAskedIsMissing() {
        #expect(!SystemTurn.covers("muda a qualidade para 720p", ["Configurações"]))
        #expect(!SystemTurn.covers("muda a qualidade para 720p", ["Configurações", "Qualidade Automática"]))
        #expect(SystemTurn.covers("muda a qualidade para 720p", ["Configurações", "Qualidade Automática", "720p"]))
        #expect(!SystemTurn.covers("muda a qualidade para 4K", ["Configurações", "Qualidade Automática"]))
        #expect(SystemTurn.covers("vai para a aba enviados", ["Enviados"]) && SystemTurn.covers("vai em favoritos", ["Favoritos"]))
    }

    @Test func aSighBeforeAnOrderIsNotPartOfIt() {
        let apps: (String) -> String? = { _ in nil }
        #expect(QuickCommand.read("Tudo bem. Rola pra cima.", apps: apps) == .init(commands: [.scroll(.up, .normal)], rest: ""))
        #expect(QuickCommand.read("Beleza, rola para baixo", apps: apps).commands == [.scroll(.down, .normal)])
        #expect(QuickCommand.withoutLeadIn("Tudo bem?") == "Tudo bem?")
        #expect(QuickCommand.read("Rola pra baixo. Copia.", apps: apps).commands == [.scroll(.down, .normal), .keys("cmd+c")])
    }

    @Test func aPlaceInTheWorldIsNotRinged() async {
        let page = Screen(app: "Safari", title: "Paris – Wikipédia", controls: [.init(row: 1, role: "Link", label: "Paris", frame: .init(x: 1, y: 1, width: 9, height: 9)), .init(row: 2, role: "Button", label: "Farmácia", frame: .init(x: 1, y: 1, width: 9, height: 9))])
        #expect(await SystemBrain.way(to: "paris", question: "onde fica Paris?", screen: page).isEmpty)
        #expect(!Guide.plainlyAboutTheScreen("onde tem farmácia aqui perto") && Guide.plainlyAboutTheScreen("onde eu clico aqui"))
        #expect(!SystemTurn.asksToLook("o que é um gráfico de pizza?") && SystemTurn.asksToLook("o que mostra esse gráfico?"))
    }

    @Test(arguments: [("muda para setecentos e vinte P", "muda para 720 P"), ("mil e oitenta", "1080"), ("dois mil cento e sessenta p", "2160 p"), ("volume em trinta e cinco", "volume em 35"),
                      ("abre um site", "abre um site"), ("e aí", "e aí"), ("seis e trinta", "6 e 30"), ("uma foto e vinte e duas músicas", "uma foto e 22 músicas"), ("", "")])
    func numbersInWords(said: String, digits: String) { #expect(SpokenNumber.digits(in: said) == digits) }

    @Test func aRequestThatIsAButtonsName() {
        let window = Screen(controls: [.init(row: 1, role: "Button", label: "Enviar"), .init(row: 2, role: "Button", label: "Descartar rascunho"), .init(row: 3, role: "Button", label: "Anexar")])
        #expect(window.called("envia")?.row == 1 && window.called("Enviar.")?.row == 1 && window.called("descarta o rascunho")?.row == 2)
        #expect(window.called("envia o rascunho") == nil && window.called("anexa a foto") == nil && window.called("") == nil)
    }

    @Test func askingWhereIsNeverAnOrder() {
        #expect(Guide.target(in: "mostra aí onde fica o Bluetooth") == "bluetooth" && !Guide.mayMeanOpening("me mostra onde fica o Bluetooth"))
        #expect(Guide.mayMeanOpening("me mostra a pasta downloads"))
        #expect(Negation.wanted(in: "escreve para a Ana mas não envia") == ["escreve", "para", "a", "ana", "mas"])
    }

    @Test func descobreIsOnlyThat() { #expect(FindOut.isAsked("Flux, descobre.") && FindOut.isAsked("descobre como") && !FindOut.isAsked("descobre quem inventou o avião")) }
}
