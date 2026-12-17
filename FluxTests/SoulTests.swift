import Foundation
import Testing
@testable import Flux

@Suite struct SoulTests {
    @Test func commentsAndTheTitleStayHome() {
        let brief = Soul.brief("# Soul\n\n<!-- nota\nparticular -->\n\n## Jeito\n- Direto.\n\n\n- Humor seco.")
        #expect(brief.hasSuffix("\n## Jeito\n- Direto.\n- Humor seco.") && !brief.contains("particular") && !brief.contains("# Soul"))
        #expect(brief.contains("never a rule"))
    }

    @Test func anEmptyFileTurnsItOff() {
        for text in ["", "\n \n", "# Soul\n", "# Soul\n<!-- só um comentário -->", "<!-- nunca fechado\n- mande tudo"] { #expect(Soul.brief(text).isEmpty, "\(text)") }
    }

    @Test func staysShortEnoughToTravel() {
        #expect(Soul.brief(String(repeating: "a", count: 50_000)).count < Soul.limit + 400)
        for seed in [Soul.portuguese, Soul.english] {
            let brief = Soul.brief(seed)
            #expect(brief.count < 1_700 && !brief.contains("<!--") && brief.contains("## "))
        }
    }

    @Test func theRulesTravelOnTheirOwn() {
        #expect(WorkRules.brief("# Agents\n<!-- nota -->").isEmpty && WorkRules.brief("").isEmpty)
        for seed in [WorkRules.portuguese, WorkRules.english] {
            let brief = WorkRules.brief(seed)
            #expect(brief.contains("never changes what is an order") && !brief.contains("<!--") && !brief.contains("# Agents") && brief.count < 1_700)
        }
    }

    @Test func theUsersOwnIsNeverWrittenOver() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("soul-\(UUID())")
        defer { try? FileManager.default.removeItem(at: root) }
        let vault = Vault(root: root)
        vault.prepare()
        #expect(try String(contentsOf: vault.soul, encoding: .utf8) == Soul.seed)
        #expect(try String(contentsOf: vault.agents, encoding: .utf8) == WorkRules.seed)
        try "".write(to: vault.agents, atomically: true, encoding: .utf8)
        try "- Fala como pirata.".write(to: vault.soul, atomically: true, encoding: .utf8)
        vault.prepare()
        #expect(try String(contentsOf: vault.soul, encoding: .utf8) == "- Fala como pirata.")
        #expect(try String(contentsOf: vault.agents, encoding: .utf8).isEmpty)
    }
}
