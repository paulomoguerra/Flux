import Foundation
import Testing
@testable import Flux

@MainActor @Suite struct NavigationShortcutTests {
    private let browser = Toolbox.Target(pid: 10, windowID: nil, appName: "Brave Browser", bundleID: "com.brave.Browser")
    private let page = Toolbox.Target(pid: 10, windowID: 7, appName: "Brave Browser", bundleID: "com.brave.Browser")
    private let editor = Toolbox.Target(pid: 20, windowID: 8, appName: "Xcode", bundleID: "com.apple.dt.Xcode")
    private let chat = Toolbox.Target(pid: 30, windowID: 9, appName: "WhatsApp", bundleID: "net.whatsapp.WhatsApp")
    private let start = Date(timeIntervalSince1970: 1_000)

    private func decide(_ text: String, _ app: Toolbox.Target?) -> TerraDecision? { NavigationShortcut().resolve(text, app: app, now: start) }
    private func scroll(_ direction: String, _ amount: String = "normal") -> TerraDecision { .init(action: .scroll, value: direction, target: amount) }
    private func afterScroll(_ direction: String = "down", in app: Toolbox.Target? = nil) -> NavigationShortcut {
        let shortcut = NavigationShortcut()
        shortcut.record(scroll(direction), app: app ?? page, now: start)
        return shortcut
    }

    @Test func browserHistoryNeedsAChangeInTheSameWindow() throws {
        let page = try #require(PageLocation(window: 7, title: "Home", address: "file:///first.html"))
        let next = try #require(PageLocation(window: 7, title: "Home", address: "file:///second.html"))
        let other = try #require(PageLocation(window: 8, title: "News", address: "file:///second.html"))
        let renamed = try #require(PageLocation(window: 7, title: "Home (1)", address: "file:///first.html"))
        let fallback = try #require(PageLocation(window: 7, title: "Blog", address: nil))
        #expect(page.changed(to: next))
        #expect(page.changed(to: fallback))
        #expect(!page.changed(to: other))
        #expect(!page.changed(to: renamed))
        #expect(!page.changed(to: page))
        #expect(PageLocation(window: 7, title: "", address: nil) == nil)
    }

    // MARK: - Scrolling

    @Test(arguments: [
        ("Rola para baixo", "down", "normal"), ("rola pra baixo.", "down", "normal"), ("Flux, rola pra cima por favor", "up", "normal"),
        ("Pode rolar pra baixo", "down", "normal"), ("desce", "down", "normal"), ("Desce a página", "down", "normal"), ("sobe a tela", "up", "normal"),
        ("rola um pouquinho pra baixo", "down", "little"), ("desce mais um pouco", "down", "little"), ("sobe bastante", "up", "lot"),
        ("desce até o fim", "down", "edge"), ("sobe lá pro topo", "up", "edge"), ("vai pro fim da página", "down", "edge"),
        ("scroll down", "down", "normal"), ("Please scroll up a bit", "up", "little"), ("scroll all the way down", "down", "edge"),
        ("go to the top", "up", "edge"),
    ])
    func explicitScroll(said: String, direction: String, amount: String) throws {
        let wanted = scroll(direction, amount)
        for app in [browser, page, editor, chat] { #expect(decide(said, app) == wanted) }
        #expect(decide(said, nil) == nil)
        // What leaves here has to be a decision the executor takes.
        let raw = String(decoding: try JSONEncoder().encode(wanted), as: UTF8.self)
        #expect(try TerraDecision.decode(raw, alreadyActed: false) == wanted)
    }

    @Test(arguments: ["rola", "rola a página", "rola um pouco", "scroll", "sobe para baixo", "desce até o topo"])
    func directionIsNeverGuessed(said: String) { #expect(decide(said, page) == nil) }

    @Test func conversationIsScrolledOnlyInsideTheChatApp() {
        #expect(decide("rola a conversa pra baixo", chat) == scroll("down"))
        #expect(decide("scroll the chat up", chat) == scroll("up"))
        #expect(decide("rola a conversa pra baixo", page) == nil)
        for said in ["rola a conversa do João pra baixo", "sobe a conversa com a Ana", "rola a lista de conversas pra baixo", "rola pra baixo no WhatsApp",
                     "abre a conversa da Ana"] {
            #expect(decide(said, chat) == nil, "\(said)")
        }
    }

    // MARK: - Pages and tabs

    @Test(arguments: [
        ("próxima aba", "ctrl+tab"), ("vai pra próxima guia", "ctrl+tab"), ("next tab", "ctrl+tab"), ("switch to the next tab", "ctrl+tab"),
        ("aba anterior", "ctrl+shift+tab"), ("volta pra aba anterior", "ctrl+shift+tab"), ("volta uma aba", "ctrl+shift+tab"), ("go to the previous tab", "ctrl+shift+tab"),
        ("abre uma nova aba", "cmd+t"), ("nova guia", "cmd+t"), ("open a new tab", "cmd+t"),
        ("vai pra aba 3", "cmd+3"), ("abre a segunda aba", "cmd+2"), ("vai para a última aba", "cmd+9"), ("go to tab 4", "cmd+4"), ("switch to the last tab", "cmd+9"),
        ("volta uma página", "cmd+["), ("volta a página", "cmd+["), ("volta pra página anterior", "cmd+["), ("go back one page", "cmd+["),
        ("avança uma página", "cmd+]"), ("go forward a page", "cmd+]"),
    ])
    func browserOnly(said: String, keys: String) {
        let wanted = TerraDecision(action: .press_keys, value: keys, target: "")
        #expect(decide(said, browser) == wanted)
        #expect(decide(said, page) == wanted)
        for app in [editor, chat, nil] { #expect(decide(said, app) == nil) }
    }

    @Test(arguments: [
        // May lose something, or do not say which one.
        "fecha a aba", "close tab", "recarrega a página", "reload", "troca de aba", "outra aba", "volta", "go back", "avança", "próxima página", "vai pra aba 9",
        // Clicks, typing, sending, other commands.
        "clica em Enviar", "clica em próxima aba", "aperta enter", "envia", "escreve rola pra baixo", "copia", "desfaz", "abre o Safari", "aumenta o volume",
        "pesquisa no Google rola pra baixo", "de novo",
        // Questions, with or without the mark.
        "rola pra baixo?", "você pode rolar pra baixo", "dá pra descer", "can you scroll down", "como rola pra baixo", "desce, né", "how do I scroll down",
        // Refusals.
        "não rola pra baixo", "não, rola pra baixo", "nunca desce a página", "rola pra baixo não", "don't scroll down", "do not scroll down", "não abre uma nova aba",
        // Quoted or reported.
        "\"rola pra baixo\"", "“próxima aba”", "ele disse rola pra baixo", "manda pra Ana: rola pra baixo", "responde que desce até o fim", "tell John to scroll down",
        // More than one order.
        "rola pra baixo e clica em Enviar", "rola pra baixo e depois sobe", "próxima aba e rola pra baixo", "abre uma nova aba e pesquisa pão", "scroll down and click Send",
        "Rola pra baixo. Rola pra cima.",
        // About something else.
        "preciso descer", "quero subir", "sobe o volume", "desce o preço", "rolando pra baixo", "a página rola para baixo", "para", "",
    ])
    func goesToTheBrain(said: String) {
        for app in [page, editor, chat] { #expect(decide(said, app) == nil, "\(said)") }
    }

    // MARK: - A little more

    @Test(arguments: ["mais um pouco", "Mais um pouquinho.", "só mais um pouco", "mais", "rola mais um pouco", "a little more", "scroll a bit more"])
    func continuesTheSameWay(said: String) {
        for direction in ["up", "down"] {
            #expect(afterScroll(direction).resolve(said, app: page, now: start + 5) == scroll(direction, "little"))
        }
        #expect(decide(said, page) == nil)
    }

    @Test func continuesForFifteenSeconds() {
        for (seconds, works) in [(0.0, true), (14.9, true), (15.0, true), (15.1, false), (-1.0, false)] {
            #expect((afterScroll().resolve("mais um pouco", app: page, now: start + seconds) != nil) == works, "\(seconds)")
            #expect(afterScroll().needsWindow("mais um pouco", app: browser, now: start + seconds) == works, "\(seconds)")
        }
    }

    @Test func eachConfirmedScrollStartsTheTimeAgain() throws {
        let shortcut = afterScroll("up")
        let more = try #require(shortcut.resolve("mais um pouco", app: page, now: start + 14))
        shortcut.record(more, app: page, now: start + 14)
        #expect(shortcut.resolve("mais um pouco", app: page, now: start + 28) == scroll("up", "little"))
    }

    @Test func onlyTheSameProcessAndWindow() {
        var otherWindow = page, otherProcess = page
        otherWindow.windowID = 99
        otherProcess.pid = 11
        for app in [otherWindow, otherProcess, editor, nil] { #expect(afterScroll().resolve("mais um pouco", app: app, now: start + 1) == nil) }
        for app in [page, otherWindow, editor, nil] { #expect(!afterScroll().needsWindow("mais um pouco", app: app, now: start + 1)) }
    }

    @Test func asksForTheWindowBeforeContinuing() {
        let shortcut = afterScroll()
        #expect(shortcut.needsWindow("mais um pouco", app: browser, now: start + 1))
        #expect(shortcut.resolve("mais um pouco", app: browser, now: start + 1) == nil)
        // Not knowing the window yet does not spend the memory.
        #expect(shortcut.resolve("mais um pouco", app: page, now: start + 2) == scroll("down", "little"))
        #expect(!shortcut.needsWindow("rola pra baixo", app: browser, now: start + 2))
        #expect(!shortcut.needsWindow("mais um pouco?", app: browser, now: start + 2))
        #expect(!NavigationShortcut().needsWindow("mais um pouco", app: browser, now: start))
    }

    @Test func onlyAConfirmableScrollIsRemembered() {
        #expect(afterScroll(in: chat).resolve("mais um pouco", app: chat, now: start + 1) == scroll("down", "little"))
        #expect(afterScroll(in: editor).resolve("mais um pouco", app: editor, now: start + 1) == nil)
        #expect(afterScroll(in: browser).resolve("mais um pouco", app: page, now: start + 1) == nil)
    }

    @Test func anythingElseInBetweenForgets() {
        let acted = afterScroll()
        acted.record(.init(action: .press_keys, value: "ctrl+tab", target: ""), app: page, now: start + 1)
        let asked = afterScroll()
        _ = asked.resolve("que horas são?", app: page, now: start + 1)
        // An order that was decided but never confirmed leaves nothing to continue.
        let failed = afterScroll()
        _ = failed.resolve("sobe a página", app: page, now: start + 1)
        let cleared = afterScroll()
        cleared.reset()
        for shortcut in [acted, asked, failed, cleared] { #expect(shortcut.resolve("mais um pouco", app: page, now: start + 2) == nil) }
    }
}
