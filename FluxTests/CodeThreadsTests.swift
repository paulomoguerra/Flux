import Foundation
import Testing
@testable import Flux

@Suite struct CodeThreadsTests {
    private let catalog = CodeCatalog(
        projects: [.init(id: "p1", title: "Padaria", root: "/x/padaria-site"), .init(id: "p2", title: "Relógio de Parede", root: "/x/relogio"),
                   .init(id: "p3", title: "Padaria App", root: "/x/app")],
        agents: CodeCatalog.agents(settings: ["providerInstances": ["pi": ["driver": "pi", "enabled": true], "grok": ["driver": "grok", "enabled": true], "kiro": ["driver": "kiro", "enabled": false], "cursor": ["driver": "cursor"], "muse": ["driver": "muse", "enabled": true, "config": ["enabled": false]],
                                                                     "antigravity": ["driver": "antigravity", "enabled": true, "config": ["apiKey": "never read"]]] as [String: Any]],
                                   manifest: ["providers": ["claudeAgent": ["defaults": ["chat": "claude-opus-5-5"]], "codex": ["defaults": ["chat": "gpt-6.3-astra"]]],
                                              "currentModels": ["claudeAgent": ["claude-fable-5-2", "claude-opus-5-5", "claude-sonnet-5-5"], "codex": ["gpt-6.3-astra", "gpt-6.2-sol"]]]))

    @Test func onlyAgentsThatAreOnAreOffered() {
        #expect(catalog.agents.map(\.id) == ["antigravity", "claudeAgent", "codex", "pi"])
        #expect(catalog.agents.first { $0.id == "pi" }?.models == ["default"])
    }

    @Test(arguments: [("Claude Code", "", "claudeAgent", "claude-opus-5-5"), ("cloud code", "", "claudeAgent", "claude-opus-5-5"), ("codex", "Sol 6.2", "codex", "Sol 6.2"),
                      ("codex", "6.2 sol", "codex", "gpt-6.2-sol"), ("pai", "", "pi", "default"), ("", "sonnet", "claudeAgent", "claude-sonnet-5-5"), ("Opus", "", "claudeAgent", "claude-opus-5-5"),
                      ("Claude", "Fable 5.2", "claudeAgent", "claude-fable-5-2"), ("gemini", "", "antigravity", "default"), ("Claude Sonnet", "", "claudeAgent", "claude-sonnet-5-5"), ("pi", "ollama/x", "pi", "ollama/x")])
    func agentsAreFoundAsTheyAreSaid(said: String, model: String, id: String, with: String) throws {
        let found = try #require(catalog.agent(said, model: model))
        #expect(found.agent.id == id && found.model == with)
    }

    @Test func anUnknownAgentIsNotReplacedByAnother() {
        for said in ["Kiro", "Windsurf", "o", "Claude Trabalho", "Cursor", "Muse", "Codex Sonnet"] { #expect(catalog.agent(said, model: "") == nil, "\(said)") }
    }

    @Test func aProjectIsOneOrNone() {
        #expect(catalog.project("padaria")?.id == "p1" && catalog.project("no projeto Padaria")?.id == "p1")
        #expect(catalog.project("relogio")?.id == "p2" && catalog.project("padaria-site")?.id == "p1" && catalog.project("padaria app")?.id == "p3")
        for said in ["", "Sorveteria", "projeto"] { #expect(catalog.project(said) == nil, "\(said)") }
    }

    @Test func aThreadBetweenTwoStepsHasNotEnded() {
        #expect(CodeThreads.state(["status": "completed"]) == .finished && CodeThreads.state(["status": "running"]) == .working)
        #expect(CodeThreads.state(["status": "completed", "pendingBackgroundTasks": ["x"]]) == .working && CodeThreads.state(["status": "completed", "blockedOnThreadWait": true]) == .working)
        #expect(CodeThreads.state(["status": "running", "waitingForInput": true]) == .waiting && CodeThreads.state(["status": "failed"]) == .failed)
        #expect(CodeThreads.state(["status": "something new"]) == .working)
    }

    @Test func theNewsIsTheFirstThingTheAgentSays() {
        let thread = CodeThreads.Thread(id: "t", name: "Testes", project: "Padaria", projectID: "p1", agent: "Codex")
        #expect(CodeThreads.news(thread, .finished, "## **Pronto.** Corrigi `login.ts`, veja [o diff](https://x.y).\n\nMais…", pt: true) == "A thread “Testes” (Padaria) terminou: Pronto. Corrigi login.ts, veja o diff.")
        #expect(CodeThreads.news(thread, .waiting, "", pt: false) == "The thread “Testes” (Padaria) is waiting for you.")
        #expect(CodeThreads.gist(String(repeating: "a ", count: 400)).count < 205)
    }

    @Test func onlyAnErrorFromBeforeItLeftIsARefusal() {
        for said in ["No running T3 Code server uses /x. Start T3 Code, then retry.", "No T3 Code project matches '/x'.", "Provider instance \"grok\" is disabled for project 1.", "Model x is not advertised by provider codex."] {
            #expect(T3Thread.isRefusal(said), "\(said)")
        }
        for said in ["", "socket hang up", "Unexpected t3_thread_launch result", "fetch failed", "Terminated"] { #expect(!T3Thread.isRefusal(said), "\(said)") }
    }

    @Test func aMissingT3LeavesNothingToOffer() {
        let nowhere = CodeCatalog.read(from: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        #expect(nowhere.projects.isEmpty)
    }
}
