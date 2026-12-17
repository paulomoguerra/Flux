import Foundation
import Testing
@testable import Flux

@Suite struct AppleDataTests {
    private let tools = AppleData.read([
        ["name": "contacts_search", "description": "Find people", "inputSchema": ["type": "object"], "annotations": ["title": "Search Contacts", "readOnlyHint": true]],
        ["name": "events_delete", "description": "Delete an event", "annotations": ["title": "Delete Event", "readOnlyHint": false, "destructiveHint": true]],
        ["name": "weather_current", "annotations": ["title": "Get Current Weather", "readOnlyHint": true]],
        ["name": "mystery"],
    ])

    @Test func whatDoesNotSayItOnlyReadsIsTakenForAChange() {
        #expect(tools.map(\.readsOnly) == [true, false, true, false])
    }

    @Test func theListIsShortAndSaysHowToCall() {
        #expect(AppleData.list(tools, about: "contacts").hasPrefix("contacts_search (apple_read)") && !AppleData.list(tools, about: "contacts").contains("weather"))
        #expect(AppleData.list(tools, about: "events").contains("(apple_change)"))
        #expect(AppleData.list(tools, about: "").contains("weather_current, mystery") && AppleData.list(tools, about: "banana").hasPrefix("Nothing is called like"))
    }

    @Test func deletingNeedsToHaveBeenAsked() {
        func allowed(_ request: String, _ tool: String) -> Bool {
            let args: [String: JSONValue] = ["tool": .string(tool)]
            if case .safe = SafetyGate.assess(tool: "apple_change", args: args, context: GateContext()) { return true }
            return SafetyGate.ordered(request, tool: "apple_change", args: args, context: GateContext())
        }
        #expect(allowed("cancela o jantar da Ana", "events_delete") && allowed("apaga esse contato", "contacts_delete") && allowed("muda a reunião pras 11", "events_update"))
        #expect(!allowed("o que eu tenho amanhã?", "events_delete") && !allowed("não apaga o jantar", "events_delete") && !allowed("arruma minhas notas", "notes_trash"))
    }

    @Test func shortcutsGoTheirOwnWayAndWritingOverIsWeighed() {
        #expect(AppleData.read([["name": "shortcuts_run"], ["name": "events_update", "annotations": ["readOnlyHint": false]]]).map(\.name) == ["events_update"])
        let over: [String: JSONValue] = ["tool": .string("files_write"), "arguments": .string(#"{"path":"a","overwrite": true}"#)]
        if case .safe = SafetyGate.assess(tool: "apple_change", args: over, context: GateContext()) { Issue.record("writes over a file unasked") }
        for text in ["muda a reunião pras 11", "cancela o jantar", "coloca o telefone novo no contato da Ana"] { #expect(SafetyGate.asksToChange(text), "\(text)") }
        for text in ["o que eu tenho amanhã?", "não muda a reunião", "quem me ligou ontem"] { #expect(!SafetyGate.asksToChange(text), "\(text)") }
    }

    @Test func argumentsAndCodesAreChecked() {
        #expect(AppleData.object("")?.isEmpty == true && AppleData.object("{\"name\":\"Ana\"}")?["name"] as? String == "Ana")
        #expect(AppleData.object("[1]") == nil && AppleData.object("Ana") == nil)
        #expect(AppleKey.isCode("imcp_0123456789abcdefABCDEF") && !AppleKey.isCode("oi") && !AppleKey.isCode("uma frase qualquer copiada antes"))
    }
}
