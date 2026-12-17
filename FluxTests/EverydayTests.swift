import Foundation
import Testing
@testable import Flux

/// What people say to the Mac on an ordinary day, as a recognizer writes it, and what has to come of it with no model in between.
/// What is expected is what the person wants, not what the code does today.
@Suite struct EverydayTests {
    enum App: String {
        case brave = "com.brave.Browser", safari = "com.apple.Safari", chrome = "com.google.Chrome", whatsApp = "net.whatsapp.WhatsApp", spotify = "com.spotify.client"
        case photos = "com.apple.Photos", finder = "com.apple.finder", settings = "com.apple.systempreferences", notes = "com.apple.Notes", calculator = "com.apple.calculator"

        var front: Front {
            switch self {
            case .brave: Front(app: "Brave Browser")
            case .safari: Front(app: "Safari")
            case .chrome: Front(app: "Google Chrome")
            case .whatsApp: Front(app: "WhatsApp")
            case .spotify: Front(app: "Spotify")
            case .photos: Front(app: "Fotos")
            case .finder: Front(app: "Finder")
            case .settings: Front(app: "Ajustes")
            case .notes: Front(app: "Notas")
            case .calculator: Front(app: "Calculadora")
            }
        }
    }

    /// The app in front and the title of its window.
    struct Front {
        var app: String
        var title = ""
        var isChat: Bool { app == "WhatsApp" }

        static let notes = Front(app: "Notas", title: "Lista de compras")
        static let news = Front(app: "Brave Browser", title: "Folha de S.Paulo - Brave")
        static let youTube = Front(app: "Brave Browser", title: "Siri Can Do All of This - YouTube - Brave")
        /// A conversation is open, with the list beside it.
        static let chat = Front(app: "WhatsApp", title: "WhatsApp")
        static let spotify = Front(app: "Spotify", title: "Spotify Premium")
        static let photos = Front(app: "Fotos", title: "Fototeca")
        static let finder = Front(app: "Finder", title: "Downloads")
    }

    enum Does: Equatable {
        case open(App), quit(App), site(String), search(String)
        /// Any other command, or a skill that only presses keys.
        case quick(QuickCommand)
        case steps([SkillStep])
        case chat(String), message(Dictated), send
        case show(String)
        /// Refused: no model gets to decide otherwise.
        case nothing
        /// Not an order Flux knows by itself, and nothing is done before a model reads it.
        case brain
    }

    struct Phrase: CustomTestStringConvertible {
        let said: String
        let front: Front
        /// The request just before, when this one puts it right.
        let after: String?
        let wanted: [Does]
        var testDescription: String { "\(said) [\(front.app)]" }

        init(_ said: String, on front: Front = .notes, after: String? = nil, _ wanted: Does...) {
            self.said = said
            self.front = front
            self.after = after
            self.wanted = wanted
        }
    }

    @Test(arguments: everydayBattery)
    func isUnderstoodWithoutAModel(phrase: Phrase) {
        #expect(resolve(phrase.said, on: phrase.front, after: phrase.after) == phrase.wanted)
    }
}

// MARK: - The way of the app

/// As `AppIndex` names them on a Mac with these installed.
private let installed: [String: EverydayTests.App] = [
    "brave browser": .brave, "brave": .brave, "whats app": .whatsApp, "safari": .safari, "google chrome": .chrome, "chrome": .chrome, "whatsapp": .whatsApp, "whats": .whatsApp, "zap": .whatsApp, "zapzap": .whatsApp,
    "spotify": .spotify, "fotos": .photos, "photos": .photos, "finder": .finder, "ajustes": .settings, "ajustes do sistema": .settings, "configuracoes": .settings,
    "preferencias": .settings, "settings": .settings, "system settings": .settings, "notas": .notes, "notes": .notes, "calculadora": .calculator, "calculator": .calculator,
]

/// The conversations in the list of the chat window.
private let people = Screen(app: "WhatsApp", controls: [
    .init(row: 1, role: "Button", label: "Murilo Campos", value: "Beleza"), .init(row: 2, role: "Button", label: "Ana Souza", value: "Chego já"),
    .init(row: 3, role: "Button", label: "Mãe", value: "Liga pra mim"), .init(row: 4, role: "Button", label: "Família Exemplo", value: "Foto"),
])

/// The order of `SystemTurn.run`: the commands a request starts with, then each clause left as a refusal, a place to show, a message
/// or a skill. What is on screen, the menus and the Shortcuts of this Mac are left out.
private func resolve(_ said: String, on start: EverydayTests.Front, after: String?) -> [EverydayTests.Does] {
    let request = after.flatMap { Correction.read(said, after: $0) } ?? said
    let apps: (String) -> String? = { (installed[$0] ?? AppIndex.closest(to: $0, in: Array(installed.keys)).flatMap { installed[$0] })?.rawValue }
    let reading = QuickCommand.read(request, apps: apps)
    var front = start
    var done: [EverydayTests.Does] = []
    func carryOut(_ command: QuickCommand) {
        switch command {
        case .openApp(_, let bundle):
            guard let app = EverydayTests.App(rawValue: bundle) else { return }
            done.append(.open(app))
            front = app.front
        case .quitApp(let name): if let app = installed[name] { done.append(.quit(app)) }
        case .searchWeb(let query): done.append(.search(query))
        case .openSite(let site): done.append(.site(site))
        case .press(let label): done.append(message("clica em \(label)", &front) ?? .quick(command))
        default: done.append(.quick(command))
        }
    }
    reading.commands.forEach(carryOut)
    for piece in Clauses.orders(reading.rest, isCommand: { QuickCommand.parse($0, apps: apps) != nil }) {
        let clause = piece.trimmingCharacters(in: .whitespaces)
        guard !clause.isEmpty else { continue }
        let again = QuickCommand.read(clause, apps: apps)
        if again.rest.isEmpty, !again.commands.isEmpty {
            again.commands.forEach(carryOut)
            continue
        }
        if Negation.refuses(clause), Dictated.read(clause) == nil {
            let isOrder = QuickCommand.normal(clause).split(separator: " ").contains { Agent.isOrderVerb(String($0)) }
            done.append(isOrder ? .nothing : .brain)
            continue
        }
        let place = Guide.target(in: clause)
        if let place, !Guide.mayMeanOpening(clause) { done.append(.show(place)) }
        else if let told = message(clause, &front) { done.append(told) }
        else if let steps = skill(clause, front) { done.append(result(of: steps)) }
        else { done.append(place.map(EverydayTests.Does.show) ?? .brain) }
    }
    // A part refused says nothing when another part was done.
    let acted = done.filter { $0 != .nothing }
    return acted.isEmpty ? [done.isEmpty ? .brain : .nothing] : acted
}

/// `SystemTurn.message`, with WhatsApp as the chat app of this Mac.
private func message(_ said: String, _ front: inout EverydayTests.Front) -> EverydayTests.Does? {
    var clause = said
    if let named = Dictated.app(in: said), Dictated.opensChat(named.rest) != nil || Dictated.opensSomeone(named.rest) != nil || Dictated.read(named.rest)?.to != nil,
       installed[AppIndex.fold(named.name).replacingOccurrences(of: " ", with: "")] == .whatsApp {
        front = .chat
        clause = named.rest
    } else if Dictated.opensChat(said) != nil || Dictated.read(said)?.to != nil { front = .chat }
    guard front.isChat else { return nil }
    if let name = Dictated.opensChat(clause) { return .chat(name) }
    if let dictated = Dictated.read(clause) { return .message(dictated) }
    if Dictated.sendsNow(clause).0 { return .send }
    if let name = Dictated.opensSomeone(clause), !people.whoIs(name).isEmpty { return .chat(name) }
    return nil
}

/// `SystemTurn.skill`, with the skills that ship with Flux.
private func skill(_ clause: String, _ front: EverydayTests.Front) -> [SkillStep]? {
    guard !clause.contains("?"), SystemBrain.obviousRoute(clause) != .question else { return nil }
    let skills = SkillLibrary.fitting(SkillLibrary.builtIn, app: front.app, title: front.title)
    return (Skill.find(clause, in: skills) ?? Skill.find(SpokenNumber.digits(in: clause), in: skills))?.steps
}

/// The same thing done by a command or by a skill is one result, so either may be the way it is put right.
private func result(of steps: [SkillStep]) -> EverydayTests.Does {
    guard steps.count == 1 else { return .steps(steps) }
    if case .keys(let keys) = steps[0] { return .quick(.keys(keys)) }
    if case .system("volume", let level) = steps[0] { return .quick(.volume(level)) }
    if case .system("link", let link) = steps[0], let url = URLComponents(string: link), let host = url.host?.replacingOccurrences(of: "www.", with: "") {
        if host == "google.com", let query = url.queryItems?.first(where: { $0.name == "q" })?.value { return .search(query) }
        if ["", "/"].contains(url.path), url.queryItems == nil { return .site(host) }
    }
    return .steps(steps)
}

// MARK: - Short names for what is wanted

private extension EverydayTests.Does {
    static func keys(_ keys: String) -> Self { .quick(.keys(keys)) }
    static func volume(_ level: String) -> Self { .quick(.volume(level)) }
    static func scroll(_ way: QuickCommand.Direction, _ amount: QuickCommand.Amount = .normal) -> Self { .quick(.scroll(way, amount)) }
    static func tell(_ to: String?, _ text: String, sends: Bool = true) -> Self { .message(Dictated(to: to, text: text, sends: sends)) }

    static func system(_ what: String, _ how: String = "") -> Self { .steps([.system(what, how)]) }
    static func press(_ names: String...) -> Self { .steps([.press(names, .first)]) }

    private static func encoded(_ text: String) -> String { text.addingPercentEncoding(withAllowedCharacters: .alphanumerics.union(.init(charactersIn: "-._~"))) ?? "" }
    static func play(_ what: String) -> Self { .system("link", "spotify:search:\(encoded(what))") }
    static func videos(_ what: String) -> Self { .system("link", "https://www.youtube.com/results?search_query=\(encoded(what))") }

    private static let gear = SkillStep.press(["Settings", "Configurações", "Detalhes"], .last)
    private static let qualities = SkillStep.press(["Quality*", "Qualidade*"], .first)
    static func quality(_ lines: String) -> Self { .steps([gear, qualities, .press(["\(lines)p*"], .first)]) }
    static var bestQuality: Self { .steps([gear, qualities, .press(["4320p*", "2160p*", "1440p*", "1080p*", "720p*", "480p*", "360p*"], .best)]) }
    static var autoQuality: Self { .steps([gear, qualities, .press(["Auto*"], .first)]) }
    static func speed(_ times: String) -> Self { .steps([gear, .press(["Playback speed*", "Velocidade da reprodução*"], .first), .press([times], .first)]) }

    static var pauseVideo: Self { .press("Pause (k)*", "Pausa (k)*", "Pause", "Pausar*") }
    static var playVideo: Self { .press("Play (k)*", "Reproduzir (k)*", "Play", "Reproduzir") }
    static var fullVideo: Self { .press("Full screen*", "Tela inteira*", "Tela cheia*") }
    static var leaveFullVideo: Self { .steps([.either(.press(["Exit full screen*", "Sair da tela*", "Sair do modo*"], .first), .keys("escape"))]) }
    static var skipAd: Self { .press("Skip Ad*", "Skip ads*", "Pular anúncio*", "Pular anúncios*") }
    static var like: Self { .steps([.turn(["like this video*", "Marcar este vídeo*", "Gostei*"], on: true)]) }
    static func captions(_ on: Bool) -> Self { .steps([.turn(["Subtitles/closed captions*", "Legendas*"], on: on)]) }

    private static let makeFolder = SkillStep.menu([["Arquivo", "File"], ["Nova Pasta", "New Folder"]])
    static func folder(named name: String) -> Self { .steps([makeFolder, .wait(0.8), .type(name), .keys("return")]) }
    static func rename(_ name: String) -> Self { .steps([.menu([["Arquivo", "File"], ["Renomear", "Rename"]]), .wait(0.4), .keys("cmd+a"), .type(name), .keys("return")]) }
    static func find(onPage text: String) -> Self { .steps([.keys("cmd+f"), .wait(0.3), .type(text)]) }
    static func find(photo text: String) -> Self { .steps([.keys("cmd+f"), .type(text)]) }
}

// MARK: - The phrases

private typealias Phrase = EverydayTests.Phrase

let everydayBattery: [EverydayTests.Phrase] = [opening, closing, scrolling, tabs, pages, editing, sound, light, music, web, video, chats, mac, files, twoOrders, corrections, refusals, talk, followUps].flatMap { $0 }

private let opening: [Phrase] = [
    Phrase("abre o Brave", .open(.brave)),
    Phrase("abre o zap pra mim por favor", .open(.whatsApp)),
    Phrase("abre as Fotos", .open(.photos)),
    Phrase("abrindo as Notas", .open(.notes)),
    Phrase("dá pra abrir os Ajustes", .open(.settings)),
    Phrase("abre as configurações", .open(.settings)),
    Phrase("switch to Safari", .open(.safari)),
    Phrase("ô abre o Spotify aí", .open(.spotify)),
    Phrase("mano abre o Spotify", .open(.spotify)),
    Phrase("cara abre as Fotos pra mim", .open(.photos)),
    Phrase("abre aí o Spotify", .open(.spotify)),
    Phrase("tu pode abrir o Finder", .open(.finder)),
    Phrase("quero abrir o Spotify", .open(.spotify)),
    Phrase("abri o WhatsApp", .open(.whatsApp)),
    Phrase("abre o whats app", .open(.whatsApp)),
    Phrase("abre o Spotfy", .open(.spotify)),
    Phrase("abre o aplicativo do Spotify", .open(.spotify)),
    Phrase("volta pro WhatsApp", .open(.whatsApp)),
    Phrase("troca pra Fotos", .open(.photos)),
    Phrase("entra no WhatsApp", .open(.whatsApp)),
]

private let closing: [Phrase] = [
    Phrase("fecha o Spotify", .quit(.spotify)),
    Phrase("fecha o zap", .quit(.whatsApp)),
    Phrase("sai do WhatsApp", .quit(.whatsApp)),
    Phrase("close WhatsApp", .quit(.whatsApp)),
    Phrase("pode fechar o Brave", .quit(.brave)),
    Phrase("fechando o Spotify", .quit(.spotify)),
    Phrase("fecha aí o Spotify", .quit(.spotify)),
    Phrase("fecha essa janela", .keys("cmd+w")),
    Phrase("minimiza a janela", .keys("cmd+m")),
]

private let scrolling: [Phrase] = [
    Phrase("rola pra baixo", on: .news, .scroll(.down)),
    Phrase("desce aí", on: .news, .scroll(.down)),
    Phrase("sobe lá pro começo", on: .news, .scroll(.up, .edge)),
    Phrase("bola pra baixo", on: .news, .scroll(.down)),
    Phrase("scroll down", on: .news, .scroll(.down)),
    Phrase("mais um pouco", on: .news, .quick(.littleMore)),
    Phrase("dá um scroll", on: .news, .scroll(.down)),
    Phrase("rolando pra baixo", on: .news, .scroll(.down)),
    Phrase("descer um pouco", on: .news, .scroll(.down, .little)),
    Phrase("rola mais pra baixo", on: .news, .scroll(.down)),
    Phrase("desce só um pouco", on: .news, .scroll(.down, .little)),
    Phrase("vai até o final da página", on: .news, .scroll(.down, .edge)),
    Phrase("vai pro topo da página", on: .news, .scroll(.up, .edge)),
]

private let tabs: [Phrase] = [
    Phrase("próxima aba", on: .news, .keys("ctrl+tab")),
    Phrase("next tab", on: .news, .keys("ctrl+tab")),
    Phrase("abre uma aba nova aí", on: .news, .keys("cmd+t")),
    Phrase("fecha essa aba aí", on: .news, .keys("cmd+w")),
    Phrase("close tab", on: .news, .keys("cmd+w")),
    Phrase("abre uma janela anônima", on: .news, .keys("cmd+shift+n")),
    Phrase("abre uma nova guia", on: .news, .keys("cmd+t")),
    Phrase("abre um new tab", on: .news, .keys("cmd+t")),
    Phrase("fechar essa aba", on: .news, .keys("cmd+w")),
    Phrase("volta pra aba anterior", on: .news, .keys("ctrl+shift+tab")),
    Phrase("passa pra próxima aba", on: .news, .keys("ctrl+tab")),
    Phrase("vai pra segunda aba", on: .news, .keys("cmd+2")),
    Phrase("reabre a aba que eu fechei", on: .news, .keys("cmd+shift+t")),
]

private let pages: [Phrase] = [
    Phrase("volta aí", on: .news, .keys("cmd+[")),
    Phrase("volta uma página", on: .news, .keys("cmd+[")),
    Phrase("aumenta o zoom", on: .news, .keys("cmd+plus")),
    Phrase("copia o link da página", on: .news, .steps([.keys("cmd+l"), .keys("cmd+c")])),
    Phrase("volta pra página anterior", on: .news, .keys("cmd+[")),
    Phrase("dá um refresh", on: .news, .keys("cmd+r")),
    Phrase("atualizar a página", on: .news, .keys("cmd+r")),
    Phrase("dá um zoom", on: .news, .keys("cmd+plus")),
    Phrase("aumenta a letra um pouco", on: .news, .keys("cmd+plus")),
    Phrase("volta o zoom pro normal", on: .news, .keys("cmd+0")),
]

private let editing: [Phrase] = [
    Phrase("copia isso aí", .keys("cmd+c")),
    Phrase("cola aqui", .keys("cmd+v")),
    Phrase("desfaz isso aí por favor", .keys("cmd+z")),
    Phrase("selecionar tudo", .keys("cmd+a")),
    Phrase("copia esse texto", .keys("cmd+c")),
    Phrase("dá um ctrl c", .keys("cmd+c")),
    Phrase("desfaz a última", .keys("cmd+z")),
    Phrase("salva esse documento", .keys("cmd+s")),
    Phrase("aperta enter", .keys("return")),
]

private let sound: [Phrase] = [
    Phrase("aumenta o som aí", .volume("up")),
    Phrase("abaixa o som um pouquinho", .volume("down")),
    Phrase("coloca o volume em cinquenta", .volume("50")),
    Phrase("bota o volume em 30%", .volume("30")),
    Phrase("aumentar o volume", .volume("up")),
    Phrase("aumenta o volume pra 80", .volume("80")),
    Phrase("põe o volume no máximo", .volume("100")),
    Phrase("abaixa esse som", .volume("down")),
    Phrase("deixa no mudo", .volume("mute")),
    Phrase("mais alto", .volume("up")),
]

private let light: [Phrase] = [
    Phrase("diminui o brilho da tela", .system("brightness", "down")),
    Phrase("brilho em cinquenta por cento", .system("brightness", "50")),
    Phrase("bota o brilho no mínimo", .system("brightness", "min")),
    Phrase("bota no modo escuro", .system("dark_mode", "on")),
    Phrase("abaixa o brilho um pouco", .system("brightness", "down")),
    Phrase("deixa a tela mais clara", .system("brightness", "up")),
    Phrase("tu pode aumentar o brilho", .system("brightness", "up")),
    Phrase("liga o dark mode", .system("dark_mode", "on")),
    Phrase("ativa o modo noturno", .system("dark_mode", "on")),
]

private let music: [Phrase] = [
    Phrase("pausa a música", .system("media", "pause")),
    Phrase("dá um pause aí", .system("media", "pause")),
    Phrase("pula essa música", .system("media", "next")),
    Phrase("toca Legião Urbana no Spotify aí", .play("Legião Urbana")),
    Phrase("toca Anitta", on: .spotify, .play("Anitta")),
    Phrase("next", on: .spotify, .system("media", "next")),
    Phrase("passa essa música", on: .spotify, .system("media", "next")),
    Phrase("mano pausa a música", .system("media", "pause")),
    Phrase("coloca Marisa Monte no Spotify", .play("Marisa Monte")),
    Phrase("bota Djavan pra tocar", on: .spotify, .play("Djavan")),
]

private let web: [Phrase] = [
    Phrase("pesquisa no Google receita de bolo de cenoura", .search("receita de bolo de cenoura")),
    Phrase("procura no Google por passagem pra Recife", .search("passagem pra Recife")),
    Phrase("entra no globo.com", on: .news, .site("globo.com")),
    Phrase("abre o site da Folha", .search("Folha")),
    Phrase("pesquisa preço na página", on: .news, .find(onPage: "preço")),
    Phrase("pesquisa receita de pão no Google", .search("receita de pão")),
    Phrase("joga no Google previsão do tempo", .search("previsão do tempo")),
    Phrase("busca aí na internet restaurante japonês", .search("restaurante japonês")),
    Phrase("pesquisa voo barato pra Lisboa", on: .news, .search("voo barato pra Lisboa")),
    Phrase("abre o YouTube", .site("youtube.com")),
    Phrase("entra no Instagram", on: .news, .site("instagram.com")),
    Phrase("entra no g1 ponto globo ponto com", on: .news, .site("g1.globo.com")),
]

private let video: [Phrase] = [
    Phrase("bota em 1080p", on: .youTube, .quality("1080")),
    Phrase("muda a qualidade pra setecentos e vinte", on: .youTube, .quality("720")),
    Phrase("bota na melhor qualidade aí", on: .youTube, .bestQuality),
    Phrase("deixa a qualidade no automático", on: .youTube, .autoQuality),
    Phrase("coloca na velocidade 1.5", on: .youTube, .speed("1.5")),
    Phrase("pausa", on: .youTube, .pauseVideo),
    Phrase("para o vídeo", on: .youTube, .pauseVideo),
    Phrase("dá play", on: .youTube, .playVideo),
    Phrase("bota em tela cheia", on: .youTube, .fullVideo),
    Phrase("full screen", on: .youTube, .fullVideo),
    Phrase("sai da tela cheia", on: .youTube, .leaveFullVideo),
    Phrase("pula o anúncio", on: .youTube, .skipAd),
    Phrase("ativa as legendas", on: .youTube, .captions(true)),
    Phrase("procura aula de violão", on: .youTube, .videos("aula de violão")),
    Phrase("ô pausa o vídeo aí", on: .youTube, .pauseVideo),
    Phrase("coloca em 1080", on: .youTube, .quality("1080")),
    Phrase("muda pra 4K", on: .youTube, .quality("2160")),
    Phrase("bota em 2x", on: .youTube, .speed("2")),
    Phrase("aumenta a velocidade pra 1,5", on: .youTube, .speed("1,5")),
    Phrase("velocidade normal", on: .youTube, .speed("1")),
    Phrase("coloca em full screen", on: .youTube, .fullVideo),
    Phrase("pula esse comercial", on: .youTube, .skipAd),
    Phrase("dá um like", on: .youTube, .like),
]

private let chats: [Phrase] = [
    Phrase("abre a conversa com o Murilo", on: .chat, .chat("Murilo")),
    Phrase("entra no grupo da família", on: .chat, .chat("família")),
    Phrase("abre a Ana", on: .chat, .chat("Ana")),
    Phrase("abre a conversa com a Ana no WhatsApp", .chat("Ana")),
    Phrase("manda pro Murilo que eu tô chegando", on: .chat, .tell("Murilo", "Eu tô chegando")),
    Phrase("manda uma mensagem pra Ana dizendo que vou atrasar", .tell("Ana", "Vou atrasar")),
    Phrase("fala pra minha mãe que eu tô indo", .tell("minha mãe", "Eu tô indo")),
    Phrase("pode avisar a Ana que deu certo", .tell("Ana", "Deu certo")),
    Phrase("responde que eu vou sim", on: .chat, .tell(nil, "Eu vou sim")),
    Phrase("escreve pra Ana que o jantar é às 8", on: .chat, .tell("Ana", "O jantar é às 8", sends: false)),
    Phrase("aperta enviar", on: .chat, .send),
    Phrase("vai na conversa da Wendie aí", on: .chat, .chat("Wendie")),
    Phrase("manda um oi pra Ana", on: .chat, .tell("Ana", "Oi")),
    Phrase("escreve que eu já tô chegando e envia", on: .chat, .tell(nil, "Eu já tô chegando")),
    Phrase("por favor avisa a Ana que eu chego às 7", .tell("Ana", "Eu chego às 7")),
    Phrase("mano manda pro Murilo que eu cheguei", on: .chat, .tell("Murilo", "Eu cheguei")),
]

private let mac: [Phrase] = [
    Phrase("tira um print da tela aí", .system("screenshot")),
    Phrase("tira print de uma parte da tela", .system("screenshot", "area")),
    Phrase("bloqueia a tela", .system("lock")),
    Phrase("abre os ajustes de som", .system("settings", "com.apple.Sound-Settings.extension")),
    Phrase("onde fica o Bluetooth", .show("bluetooth")),
    Phrase("printa a tela", .system("screenshot")),
    Phrase("tira uma foto da tela", .system("screenshot")),
    Phrase("bate um print", .system("screenshot")),
    Phrase("trava a tela", .system("lock")),
]

private let files: [Phrase] = [
    Phrase("abre a pasta de downloads", .system("folder", "~/Downloads")),
    Phrase("cria uma pasta chamada Viagem", on: .finder, .folder(named: "Viagem")),
    Phrase("renomeia pra Contrato", on: .finder, .rename("Contrato")),
    Phrase("mostra os arquivos ocultos", on: .finder, .keys("cmd+shift+.")),
    Phrase("procura fotos da praia", on: .photos, .find(photo: "praia")),
]

private let twoOrders: [Phrase] = [
    Phrase("abre o Safari e o Spotify", .open(.safari), .open(.spotify)),
    Phrase("rola pra baixo depois volta", on: .news, .scroll(.down), .keys("cmd+[")),
    Phrase("abre o WhatsApp e manda pro Murilo que eu tô indo", .open(.whatsApp), .tell("Murilo", "Eu tô indo")),
    Phrase("abre o Spotify e toca Djavan", .open(.spotify), .play("Djavan")),
    Phrase("muda pra 1080p e bota em tela cheia", on: .youTube, .quality("1080"), .fullVideo),
    Phrase("tira um print e abre as Fotos", .system("screenshot"), .open(.photos)),
    Phrase("aumenta o brilho e abaixa o volume", .system("brightness", "up"), .volume("down")),
    Phrase("pausa a música e fecha o Spotify", on: .spotify, .system("media", "pause"), .quit(.spotify)),
    Phrase("manda pra Ana que eu cheguei e abre o Spotify", on: .chat, .tell("Ana", "Eu cheguei"), .open(.spotify)),
    Phrase("abre o Spotify aumenta o volume", .open(.spotify), .volume("up")),
]

private let corrections: [Phrase] = [
    Phrase("não, abre o WhatsApp", after: "abre o Spotify", .open(.whatsApp)),
    Phrase("opa, fecha o Spotify", after: "fecha o WhatsApp", .quit(.spotify)),
    Phrase("não, manda pro Murilo que chego às 6", on: .chat, after: "manda pro Murilo que chego às 5", .tell("Murilo", "Chego às 6")),
    Phrase("na verdade abre o Finder", after: "abre as Notas", .open(.finder)),
    Phrase("não, o WhatsApp", after: "abre o Spotify", .open(.whatsApp)),
    Phrase("abre o Spotify quer dizer o WhatsApp", .open(.whatsApp)),
]

private let refusals: [Phrase] = [
    Phrase("não abre o Brave", .nothing),
    Phrase("ô não abre o Spotify não", .nothing),
    Phrase("não fecha a aba", on: .news, .nothing),
    Phrase("não manda nada pro Murilo", on: .chat, .nothing),
    Phrase("não quero que tu feche o Spotify", .nothing),
    Phrase("fecha o Spotify não", .nothing),
    Phrase("abre o Spotify mas não toca nada", .open(.spotify)),
    Phrase("Não abre o Spotify. Abre o Finder.", .open(.finder)),
]

private let talk: [Phrase] = [
    Phrase("eu abri o Spotify ontem", .brain),
    Phrase("o brilho tá bom assim", .brain),
    Phrase("a música parou do nada", on: .spotify, .brain),
    Phrase("manda um áudio pra Ana", on: .chat, .brain),
    Phrase("liga pro Murilo", on: .chat, .brain),
    Phrase("abre a porta da garagem", .brain),
]

/// Additional short requests, including language changes in the same breath.
private let followUps: [Phrase] = [
    Phrase("no WhatsApp, abre a conversa com a Ana", .chat("Ana")),
    Phrase("no zap me mostra a conversa do Murilo", .chat("Murilo")),
    Phrase("pelo WhatsApp, escreve pra Ana que já saí", .tell("Ana", "Já saí", sends: false)),
    Phrase("no WhatsApp manda pro Murilo que eu cheguei", .tell("Murilo", "Eu cheguei")),
    Phrase("abre o bate-papo com a Wendie", on: .chat, .chat("Wendie")),
    Phrase("abre a conversa da Ana no Whats App por favor", .chat("Ana")),
    Phrase("vai pro chat do Murilo no zap", .chat("Murilo")),
    Phrase("abre o Brave e scroll down", .open(.brave), .scroll(.down)),
    Phrase("rola um pouquinho pra baixo", .scroll(.down, .little)),
    Phrase("sobe só mais um pouquinho", .scroll(.up, .little)),
    Phrase("desce bem mais", .scroll(.down, .lot)),
    Phrase("scroll a bit down", .scroll(.down, .little)),
    Phrase("scroll all the way up", .scroll(.up, .edge)),
    Phrase("scroll all the way down", .scroll(.down, .edge)),
    Phrase("rola até o topo da página", .scroll(.up, .edge)),
    Phrase("vai pra guia anterior", on: .news, .keys("ctrl+shift+tab")),
    Phrase("muda pra próxima guia", on: .news, .keys("ctrl+tab")),
    Phrase("vai pra aba número três", on: .news, .keys("cmd+3")),
    Phrase("vai para a guia 2", on: .news, .keys("cmd+2")),
    Phrase("pressiona a tecla enter", .keys("return")),
    Phrase("pressiona esc", .keys("escape")),
    Phrase("press the space bar", .keys("space")),
    Phrase("aperta a tecla tab", .keys("tab")),
    Phrase("não aperta a tecla enter", .nothing),
    Phrase("não abre a conversa com a Ana", .nothing),
    Phrase("escreve pra Ana que te espero no WhatsApp", .tell("Ana", "Te espero no WhatsApp", sends: false)),
    Phrase("no WhatsApp, não manda nada", .nothing),
]
