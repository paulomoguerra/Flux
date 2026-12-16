import Foundation
import Testing
@testable import Flux

@Suite struct PointingTests {
    private static func control(_ row: Int, _ role: String, _ label: String, _ x: CGFloat, _ y: CGFloat, _ width: CGFloat = 80, _ height: CGFloat = 30, value: String = "", enabled: Bool = true) -> Screen.Control {
        Screen.Control(row: row, role: role, label: label, value: value, frame: CGRect(x: x, y: y, width: width, height: height), isEnabled: enabled)
    }

    /// A video open on YouTube in Brave: names, roles and rows as the driver gave them, shortened. The places are made up.
    private static let watching: [Screen.Control] = [
        control(13, "Button", "Voltar", 10, 50), control(14, "Button", "Avançar", 50, 50, enabled: false), control(15, "Button", "Recarregar", 90, 50),
        control(18, "TextField", "Barra de endereço e de pesquisa", 200, 50, 600, value: "youtube.com/watch?v=mtixtN10AG8"),
        control(20, "Button", "Instalar YouTube", 820, 50), control(26, "PopUpButton", "Extensões", 900, 50),
        control(41, "Button", "(1) YouTube", 10, 86, 100, 24), control(42, "Button", "Carros elétricos e híbridos | InsideEVs Brasil", 120, 86, 200, 24), control(49, "Button", "Twitch", 330, 86, 60, 24),
        control(52, "Button", "Guide", 10, 130, 40, 40), control(53, "Link", "YouTube Premium Home", 60, 130), control(56, "ComboBox", "", 400, 130, 400, value: "Search"),
        control(57, "Button", "Search", 800, 130, 50), control(58, "Button", "Search with your voice", 860, 130, 40), control(59, "Button", "Create", 1000, 130), control(61, "PopUpButton", "Account menu", 1200, 130, 40),
        control(65, "Group", "YouTube Video Player", 20, 190, 1200, 675), control(67, "Slider", "Seek slider", 30, 800, 1180, 10), control(68, "Button", "Pause (k)", 30, 820, 40), control(69, "Button", "Mute (m)", 80, 820, 40),
        control(72, "Button", "In this video", 300, 820), control(74, "Button", "Autoplay is off", 900, 820, 40), control(77, "PopUpButton", "Settings", 1000, 820, 40), control(80, "Button", "Full screen (f)", 1100, 820, 40),
        control(81, "Heading", "Apple Says Siri Can Do All of This Now... Let's Find Out!", 20, 880, 800),
        control(83, "Link", "9to5Mac", 20, 920, 40, 40), control(84, "Image", "9to5Mac", 20, 920, 40, 40), control(85, "Link", "9to5Mac", 70, 920),
        control(89, "Button", "Join this channel", 200, 920), control(91, "CheckBox", "like this video along with 775 other people", 700, 920), control(92, "CheckBox", "Dislike this video", 790, 920),
        control(93, "Button", "Share", 880, 920), control(95, "Button", "Save to playlist", 970, 920), control(96, "Button", "More actions", 1060, 920),
        control(99, "Link", "https://link.amazon/B00nMuq5t", 20, 1000, 200), control(106, "Button", "more", 20, 1100), control(112, "TextField", "", 70, 1200, 600, value: "Add a comment..."),
        control(190, "CheckBox", "Like this comment along with 4 other people", 70, 1300, 40), control(192, "CheckBox", "Dislike this comment", 120, 1300, 40), control(193, "Button", "Reply", 170, 1300),
        control(202, "Link", "10:40", 70, 1400, 40), control(205, "CheckBox", "Like this comment along with 13 other people", 70, 1450, 40), control(208, "Button", "Reply", 170, 1450), control(222, "Button", "2 replies", 70, 1500),
        control(307, "PopUpButton", "Pesquisa em todas as guias", 1250, 10), control(308, "Button", "Nova guia", 400, 10),
    ]

    private static let watchingPage = Screen(app: "Brave Browser", title: "Apple Says Siri Can Do All of This Now... Let's Find Out! - YouTube", controls: watching, headings: ["YouTube Video Player"])
    /// As it is read while the player is only a heading, with a recommended video that must not be taken for it.
    private static let unreadControls: [Screen.Control] = watching.filter { $0.row != 65 } + [control(400, "Link", "Siri e Claude 3 minutos e 2 segundos", 1250, 200)]
    private static let unread = Screen(app: "Brave Browser", title: "Siri - YouTube", controls: unreadControls, headings: ["YouTube Video Player"])
    /// The rows are not in the order they are read, and a picture opens the same video as the title below it.
    private static let list = Screen(app: "Brave Browser", title: "siri - YouTube", controls: [
        control(2, "RadioButton", "siri - YouTube", 100, 10, 180), control(3, "RadioButton", "Nova guia", 300, 10, 180), control(4, "RadioButton", "Nova guia", 490, 10, 180),
        control(5, "TextField", "Barra de endereço e de pesquisa", 200, 50, 600),
        control(10, "Link", "Página inicial do YouTube", 60, 130), control(11, "ComboBox", "Pesquisar", 400, 130, 400), control(12, "Button", "Pesquisar", 800, 130, 50), control(13, "Button", "Vídeos", 60, 180),
        control(20, "Link", "Siri e Claude lado a lado 1 hora e 2 minutos", 20, 600, 360), control(30, "Link", "Apple responde 8 minutos e 57 segundos", 400, 304, 360, 200),
        control(40, "Link", "Siri de verdade 12 minutos e 47 segundos", 20, 300, 360, 200), control(41, "Link", "Siri de verdade 12 minutos e 47 segundos", 20, 510, 360, 40),
        control(60, "Link", "há 5 minutos", 20, 560), control(70, "Link", "Como apagar a Siri 3 minutos e 2 segundos", 20, 900, 360),
    ])
    private static let english = Screen(app: "Safari", title: "siri - YouTube", controls: [
        control(5, "Link", "18 hours ago", 20, 200), control(6, "Link", "Siri on trial 12 minutes, 47 seconds", 20, 300, 360), control(7, "Link", "Meet the new Siri 2 hours ago 8 minutes", 20, 400, 360),
    ])
    private static let untimed = Screen(app: "Safari", title: "siri - YouTube", controls: [
        control(5, "Link", "Página inicial do YouTube", 20, 60), control(6, "SearchField", "", 300, 60, 300), control(7, "Link", "Shorts", 20, 200), control(8, "Link", "Tudo sobre a nova Siri", 200, 200, 360),
    ])
    private static let google = Screen(app: "Google Chrome", title: "farmácia - Pesquisa Google", controls: [
        control(4, "TextField", "Barra de endereço e de pesquisa", 200, 50, 600),
        control(10, "Link", "Acessar a página inicial do Google", 20, 90), control(11, "ComboBox", "Pesquisar", 200, 90, 500), control(12, "Button", "Pesquisar por voz", 710, 90, 40), control(14, "Link", "Fazer login", 1100, 90),
        control(13, "Link", "Imagens", 200, 150), control(20, "Link", "Farmácia – Wikipédia https://pt.wikipedia.org › wiki", 200, 300, 500), control(22, "Link", "Traduzir esta página", 200, 340),
        control(21, "Link", "Drogaria Central drogariacentral.com.br", 200, 450, 500), control(23, "Image", "Mapa da região", 800, 300, 600, 400), control(24, "Image", "Drogaria Central", 720, 450, 60, 60), control(25, "Image", "🍎", 720, 600, 16, 16),
    ])
    private static let shop = Screen(app: "Loja", title: "Carrinho", controls: [
        control(1, "Button", "Close", 10, 40), control(2, "Button", "Comprar agora", 10, 80), control(3, "Button", "Next", 10, 120), control(4, "Button", "Enviar", 10, 160), control(5, "Button", "Play (k)", 10, 200),
        control(6, "Button", "Download", 10, 240), control(7, "CheckBox", "Aceitar termos", 10, 280), control(8, "Link", "Finalizar pedido", 10, 320), control(9, "Button", "Salvar como rascunho", 10, 360),
        control(10, "Button", "Subscribe", 10, 400), control(11, "TextField", "E-mail", 10, 440), control(13, "Button", "Detalhes", 10, 480, enabled: false), control(14, "Link", "Termos e Condições", 10, 520),
        Screen.Control(row: 12, role: "Button", label: "Ajuda"),
    ])
    private static let mail = Screen(app: "Mail", title: "Entrada", controls: [
        control(3, "Row", "Banco: fatura de novembro", 10, 200, 300, 60), control(1, "Row", "Ana: reunião amanhã", 10, 80, 300, 60), control(2, "Row", "Murilo: fotos da viagem", 10, 140, 300, 60),
        control(6, "MenuItem", "Por data", 400, 80), control(7, "MenuItem", "Por remetente", 400, 110),
    ])

    private static let screens: [String: Screen] = [
        "watching": watchingPage, "unread": unread, "list": list, "english": english, "untimed": untimed, "google": google, "shop": shop, "mail": mail,
    ]

    private static let cases: [(String, String, Int?)] = [
        ("clica no vídeo", "watching", 65), ("Flux, clica nesse vídeo, por favor.", "watching", 65), ("click the video", "watching", 65), ("clica em cima do vídeo", "watching", 65),
        ("clica na barra de pesquisa", "watching", 56), ("toca no campo de busca", "watching", 56), ("click the search bar", "watching", 56), ("clica na barra de endereço", "watching", 18),
        ("clica em pesquisar", "watching", 57), ("clica no botão de pesquisa", "watching", 57),
        ("clica em curtir", "watching", 91), ("clica no botão de like", "watching", 91), ("clica em curtir o vídeo", "watching", 91), ("aperta o botão de curtir o vídeo", "watching", 91),
        ("clica em compartilhar", "watching", 93), ("clica em compartilhar o vídeo", "watching", 93), ("abre as configurações", "watching", 77), ("clica nas configurações do vídeo", "watching", 77),
        ("clica em 2 replies", "watching", 222), ("clica em 9to5Mac", "watching", 85), ("clica na foto do 9to5Mac", "watching", 84),
        ("abre o primeiro link", "watching", 53), ("abre o segundo link", "watching", 83), ("abre o terceiro link", "watching", 99), ("clica no último link", "watching", 202),
        ("clica em voltar", "watching", 13), ("go back", "watching", 13),
        ("clica no play", "watching", nil), ("clica em responder", "watching", nil), ("click reply", "watching", nil), ("clica em avançar", "watching", nil), ("clica em instalar", "watching", nil),
        ("abre o primeiro vídeo", "watching", nil), ("clica no primeiro resultado", "watching", nil), ("clica no 4", "watching", nil), ("clica em carros", "watching", nil),
        ("clica no vídeo", "unread", nil), ("clica no primeiro vídeo", "unread", 400),

        ("clica no vídeo", "list", 40), ("clica no primeiro vídeo", "list", 40), ("abre o segundo vídeo", "list", 30), ("abre o vídeo 2", "list", 30), ("abre o vídeo número 2", "list", 30),
        ("clica no 3º vídeo", "list", 20), ("clicar no terceiro resultado", "list", 20), ("open the second result", "list", 30), ("clica no vídeo da Apple", "list", 30),
        ("clica em vídeos", "list", 13), ("clica na barra de busca", "list", 11), ("clica em buscar", "list", 12), ("vai para a segunda aba", "list", 3), ("clica na última aba", "list", 4), ("abre a aba do YouTube", "list", 2),
        ("clica no vídeo de apagar a Siri", "list", 70), ("clica no último vídeo", "list", nil), ("clica no vídeo da Siri", "list", nil), ("clica no décimo vídeo", "list", nil), ("clica no segundo", "list", nil), ("abre 2 vídeos", "list", nil),
        ("clica no primeiro vídeo", "english", 6), ("open the last video", "english", 7), ("clica no vídeo", "untimed", 8), ("clica na barra de pesquisa", "untimed", 6),

        ("clica no primeiro resultado", "google", 20), ("clica no primeiro resultado da busca", "google", 20), ("open the first search result", "google", 20), ("abre o 2º resultado", "google", 21),
        ("clica em entrar", "google", 14), ("click sign in", "google", 14), ("clica em imagens", "google", 13), ("clica na foto", "google", 23), ("clica na imagem da drogaria", "google", 24), ("clica na drogaria", "google", 21),
        ("clica na segunda imagem", "google", 24), ("clica no terceiro link da página", "google", 13),

        ("fecha essa janelinha", "shop", 1), ("fecha o pop-up", "shop", 1), ("close this dialog", "shop", 1), ("clica em fechar", "shop", 1),
        ("clica em próximo", "shop", 3), ("clica no próximo vídeo", "shop", 3), ("clica no play", "shop", 5), ("aperta em reproduzir", "shop", 5), ("clica em baixar", "shop", 6),
        ("click send", "shop", 4), ("clica em inscrever-se", "shop", 10), ("clica em comprar", "shop", 2), ("clica em rascunho", "shop", 9), ("clica no campo de e-mail", "shop", 11), ("clica em termos e condições", "shop", 14),
        ("clica no terceiro botão", "shop", 3), ("clica no botão 3", "shop", 3),
        ("clica no segundo botão", "shop", nil), ("clica na primeira opção", "shop", nil), ("abre o pedido", "shop", nil), ("clica em ajuda", "shop", nil), ("abre os detalhes", "shop", nil), ("clica no vídeo", "shop", nil),
        ("fecha o Safari", "shop", nil), ("fecha a janela", "shop", nil), ("não clica em fechar", "shop", nil), ("clica em fechar?", "shop", nil), ("clica em próximo e clica em fechar", "shop", nil),
        ("o próximo é melhor", "shop", nil), ("clica", "shop", nil), ("clica aqui", "shop", nil), ("", "shop", nil),

        ("abre a primeira mensagem", "mail", 1), ("seleciona a segunda mensagem", "mail", 2), ("clica no último item da lista", "mail", 3), ("abre a mensagem da Ana", "mail", 1), ("escolhe a segunda opção", "mail", 7), ("abre a mensagem", "mail", nil),
    ]

    @Test func compactDurationsAndPromotions() {
        let page = Screen(app: "Brave Browser", title: "YouTube", controls: [
            Self.control(1, "Link", "Patrocinado · Curso de música 10:02", 20, 40),
            Self.control(2, "Link", "Aula de teclado 04:53", 20, 140),
            Self.control(3, "Link", "Aula de teclado 04:53", 20, 150),
            Self.control(4, "Link", "12:45", 20, 200),
            Self.control(5, "Link", "Concerto de piano 1:25:04", 20, 350),
        ])
        #expect(Pointing.target(in: "clica no primeiro vídeo", on: page)?.row == 2)
        #expect(Pointing.target(in: "clica no segundo vídeo", on: page)?.row == 5)
        #expect(Pointing.target(in: "clica no terceiro vídeo", on: page) == nil)
        let calendar = Screen(app: "Calendar", controls: page.controls)
        #expect(Pointing.target(in: "clica no primeiro vídeo", on: calendar) == nil)
    }

    @Test(arguments: PointingTests.cases)
    func whatIsPointedAtIsFound(said: String, on name: String, row: Int?) throws {
        let screen = try #require(Self.screens[name])
        #expect(Pointing.target(in: said, on: screen)?.row == row)
    }

    @Test func aWeightyControlIsNeverAGuess() throws {
        for (name, screen) in Self.screens {
            for said in ["clica no primeiro botão", "clica no segundo botão", "clica no último botão", "clica na opção", "clica no primeiro link", "clica no último link", "clica no último vídeo", "abre o primeiro item"] {
                guard let found = Pointing.target(in: said, on: screen) else { continue }
                #expect(!SafetyGate.isRisky(label: found.label), "\(said) on \(name)")
            }
        }
    }

    @Test(arguments: [("clica no segundo vídeo", true), ("abre o primeiro resultado", true), ("clica no vídeo", true), ("clica no link", true), ("clica no botão de anexar", false), ("clica em salvar", false), ("abre o Safari", false), ("o segundo vídeo é bom", false)])
    func whatGoesByPlace(said: String, byPlace: Bool) { #expect(Pointing.isByPlace(said) == byPlace) }
}
