import Foundation
import Testing
@testable import Flux

@Suite struct FullscreenAndProviderTests {
    @Test(arguments: [
        "Tira do modo full screen", "Tira do modo Full screen clicando.", "Tira do modo Full screen apertando na tecla escape.",
        "Tira do full screen.", "Tira o vídeo do full screen.", "Tiro do full screen.", "saia do fullscreen",
        "sai da tela cheia", "sair da tela inteira", "sai do modo de tela cheia", "tira esse vídeo da tela cheia",
        "clica em sair da tela inteira", "exit fullscreen", "leave full screen", "sai do full screen do YouTube"
    ])
    func leave(_ text: String) { #expect(VideoFullscreen.intent(text) == .exit) }

    @Test(arguments: ["coloca em Fullscreen", "Coloca no full screen.", "bota o vídeo em tela cheia", "full screen"])
    func enter(_ text: String) { #expect(VideoFullscreen.intent(text) == .enter) }

    @Test func complaintsAndDictation() {
        #expect(VideoFullscreen.intent("E eu peço pra ele sair do full screen, ele não consegue sair.") == .explain)
        #expect(VideoFullscreen.intent("Por que quando eu coloco um vídeo em Full screen no YouTube") == .explain)
        #expect(VideoFullscreen.intent("não sai do full screen") == nil)
        #expect(VideoFullscreen.intent("escreve que eu saí da tela cheia") == nil)
        #expect(VideoFullscreen.intent("manda pro João que tirei da tela cheia") == nil)
        #expect(VideoFullscreen.intent("tira a legenda do vídeo em full screen") == nil)
    }

    @Test func fullScreenStateNeedsARealButton() {
        let enter = Screen.Control(row: 2, role: "Button", label: "Full screen (f) – f")
        let exit = Screen.Control(row: 3, role: "Button", label: "Sair do modo de tela cheia (f)")
        var screen = Screen(app: "Brave Browser", title: "Teste - YouTube", controls: [enter])
        #expect(VideoFullscreen.isPlayer(screen) && VideoFullscreen.state(screen) == .normal)
        screen.controls = [exit, .init(row: 8, role: "Link", label: "Full screen")]
        #expect(VideoFullscreen.state(screen) == .full)
        screen.controls = [.init(row: 5, role: "Button", label: "Sair da tela inteira atalho do teclado f")]
        #expect(VideoFullscreen.state(screen) == .full)
        screen.controls = [enter, exit]
        #expect(VideoFullscreen.state(screen) == .unknown)
        screen.controls = [.init(row: 9, role: "Button", label: "Open full screen"), .init(row: 10, role: "Button", label: "Close")]
        #expect(VideoFullscreen.state(screen) == .unknown)
        #expect(!VideoFullscreen.isPlayer(Screen(app: "Mail", title: "YouTube")))
    }

    @MainActor @Test func providersStaySelected() throws {
        let suite = "flux.test.providers.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let s = AppSettings(defaults: defaults)
        s.firstBrain = .onDemand
        s.onDemand = .codex
        s.modelEffort = .low
        s.codexModel = .terra
        let restored = AppSettings(defaults: defaults)
        #expect(restored.cloudFirst && restored.primaryName == "Terra")
        #expect(restored.codexArguments == ["--model", "gpt-6.1-terra", "-c", "model_reasoning_effort=\"low\""])
        #expect(!restored.shareContext)
        restored.codexModel = .luna
        #expect(restored.codexArguments.contains("gpt-6-luna"))
        restored.onDemand = .claudeCode
        #expect(restored.claudeArguments == ["--model", "claude-haiku-5-5", "--effort", "low"])
        #expect(OnDemandRequest.named(in: "Pede pro Claude falar sobre o Codex")?.brain == .claudeCode)
        #expect(OnDemandRequest.named(in: "Pede pro Codex revisar isso")?.brain == .codex)
        let env = OnDemandRunner.subscriptionEnvironment(["PATH": "test", "OPENAI_API_KEY": "unused", "ANTHROPIC_API_KEY": "unused"])
        #expect(env == ["PATH": "test"])
    }

    @Test func braveFullScreenToolbarsDoNotBecomeTheTarget() {
        func window(_ id: Int, top: Double, height: Double, title: String = "", width: Double = 1800) -> [String:Any] {
            ["window_id":id, "title":title, "is_on_screen":true, "bounds":["x":0.0, "y":top, "width":width, "height":height]]
        }
        let windows = [window(1,top:39,height:109),window(2,top:-78,height:40),window(3,top:-79,height:41),
                       window(4,top:39,height:1130,title:"Movie - YouTube")]
        #expect(Toolbox.contentWindows(windows, browser: true).compactMap { $0["window_id"] as? Int } == [4])
        var external = window(6,top:-271,height:1440,title:"Movie - YouTube",width:2560)
        external["bounds"] = ["x":1800.0, "y":-271.0, "width":2560.0, "height":1440.0]
        #expect(Toolbox.contentWindows([external, window(7, top:-311, height:40, width:2560)], browser:true).count == 1)
        #expect(Toolbox.contentWindows(windows, browser: false).count == 4)
        // The bar with a link's address and the card over a tab have no title; a question of the browser's has one.
        #expect(Toolbox.contentWindows(windows + [window(5,top:1147,height:22,width:377)], browser: true).count == 1)
        #expect(Toolbox.contentWindows(windows + [window(5,top:79,height:122,width:262)], browser: true).count == 1)
        let asking = windows + [window(5,top:79,height:320,title:"exemplo.com quer saber sua localização",width:378)]
        #expect(Toolbox.contentWindows(asking, browser: true).count == 2)
        #expect(Toolbox.pages(among: Toolbox.contentWindows(asking, browser: true)).compactMap { $0["window_id"] as? Int } == [4])
        #expect(VideoFullscreen.state(Screen(headings:["Player de vídeo do YouTube em tela cheia"])) == .full)
    }

    @Test func decisionsCannotExecuteArbitraryInput() throws {
        let data = try DecisionsAPI.payload("A", options: DecisionsAPI.standard, instructions: "B")
        let request = try #require(JSONSerialization.jsonObject(with: data) as? [String:Any])
        #expect(request["model"] as? String == "gpt-6-luna")
        #expect(DecisionsAPI.endpoint.absoluteString == "https://api.openai.com/v1/decisions")
        let raw = Data(#"{"answers":[{"name":"next","type":"choice","choice":"down","confidence":0.97}],"usage":{"input_tokens":372}}"#.utf8)
        let result = try DecisionsAPI.parse(raw, options: DecisionsAPI.standard, elapsed: 180)
        #expect(DecisionsAPI.resolve(result, apps: [])?.action == .scroll)
        #expect(result.tokens == 372)
        #expect(DecisionsAPI.resolve(.init(choice:"down",confidence:0.35,tokens:30,milliseconds:45), apps: []) == nil)
        #expect(DecisionsAPI.resolve(.init(choice:"send_message",confidence:1,tokens:30,milliseconds:50), apps: []) == nil)
        #expect(throws: TerraDecision.Invalid.self) { try TerraDecision.decode(#"{"action":"open_app","value":"Brave","target":""}"#, alreadyActed:true) }
        #expect(throws: TerraDecision.Invalid.self) { try TerraDecision.decode(#"{"action":"delete","value":"x","target":""}"#, alreadyActed:false) }
    }
}
