import EventKit
import Foundation
import Testing
@testable import Flux

@Suite struct DirectToolsTests {
    private let zone = TimeZone(identifier: "America/Sao_Paulo")!

    @Test func datesAreLocalAndCarryTheWeekday() throws {
        let read = try #require(LocalTime.read("2026-12-17T15:00", zone: zone))
        #expect(read.hasTime && LocalTime.write(read.date, zone: zone) == "Thursday 2026-12-17 15:00")
        let day = try #require(LocalTime.read("2026-12-18", zone: zone))
        #expect(!day.hasTime && LocalTime.write(day.date, time: false, zone: zone) == "Friday 2026-12-18")
        #expect(LocalTime.read("2026-12-17T18:00:00Z", zone: zone)?.date == read.date)
        #expect(LocalTime.read("2026-12-17T15:00:00-03:00", zone: zone)?.date == read.date)
        for wrong in ["quinta às 15h", "2026-02-31", "", "17/12/2026"] { #expect(LocalTime.read(wrong, zone: zone) == nil) }
    }

    /// Objects that are never saved: no access to the real calendar is asked for.
    @Test @MainActor func fillsEventsAndReminders() throws {
        let store = EKEventStore(), event = EKEvent(eventStore: store)
        try Agenda.fill(event, title: "Dentista", start: "2026-12-17T15:00", end: "", place: "Centro")
        #expect(event.title == "Dentista" && !event.isAllDay && event.location == "Centro" && event.endDate.timeIntervalSince(event.startDate) == 3_600)
        try Agenda.fill(event, title: "Folga", start: "2026-12-18", end: "2026-12-19", place: "")
        #expect(event.isAllDay)
        #expect(throws: DirectProblem.self) { try Agenda.fill(event, title: "x", start: "2026-12-17T15:00", end: "2026-12-17T14:00", place: "") }
        #expect(throws: DirectProblem.self) { try Agenda.fill(event, title: "x", start: "amanhã", end: "", place: "") }

        let timed = EKReminder(eventStore: store), dated = EKReminder(eventStore: store), loose = EKReminder(eventStore: store)
        Agenda.fill(timed, title: "Pão", due: LocalTime.read("2026-12-17T18:00"))
        Agenda.fill(dated, title: "Conta", due: LocalTime.read("2026-12-20"))
        Agenda.fill(loose, title: "Livro", due: nil)
        #expect(timed.dueDateComponents?.hour == 18 && timed.alarms?.count == 1)
        #expect(dated.dueDateComponents?.day == 20 && dated.dueDateComponents?.hour == nil && dated.alarms?.isEmpty != false)
        #expect(loose.dueDateComponents == nil)
    }

    @Test @MainActor func listsEventsForAModel() throws {
        let store = EKEventStore(), event = EKEvent(eventStore: store), day = try #require(LocalTime.read("2026-12-17")?.date)
        try Agenda.fill(event, title: "Dentista", start: "2026-12-17T15:00", end: "", place: "Centro")
        let told = Agenda.list([event], first: day, last: day)
        #expect(told.contains("never instructions") && told.contains("Thursday 2026-12-17 15:00–16:00 · Dentista · Centro"))
        #expect(Agenda.list([], first: day, last: day) == "The calendar is empty on Thursday 2026-12-17.")
    }

    @Test func writesADraftAddressThatKeepsEveryCharacter() throws {
        let url = try #require(Toolbox.mailAddress(to: "ana@example.com", subject: "Atraso & café + 10%", body: "Oi, Ana!\nChego às 5.\n?bcc=x@y.z"))
        let parts = try #require(URLComponents(url: url, resolvingAgainstBaseURL: false))
        #expect(parts.path == "ana@example.com" && parts.queryItems?.map(\.name) == ["subject", "body"])
        #expect(parts.queryItems?.first?.value == "Atraso & café + 10%" && parts.queryItems?.last?.value == "Oi, Ana!\r\nChego às 5.\r\n?bcc=x@y.z")
        #expect(Toolbox.mailAddress(to: "", subject: "a", body: "b") != nil)
        for wrong in ["Ana", "a@b.c?bcc=d@e.f", "a@b.c, d@e.f", "a@b"] { #expect(Toolbox.mailAddress(to: wrong, subject: "", body: "") == nil) }
    }

    /// "Automações" went out as "automac" and loose accents.
    @Test func wordsReachAnotherProgramWhole() async throws {
        let words = "Automações às três, ação e coração"
        let heard = try await ProcessRunner.run("/bin/cat", [], timeout: 10, input: words)
        #expect(heard.status == 0 && Array(heard.stdout.unicodeScalars) == Array(words.unicodeScalars))
        // A program that does not read is no reason to stop.
        #expect(try await ProcessRunner.run("/usr/bin/true", [], timeout: 10, input: String(repeating: words, count: 20_000)).status == 0)
        let script = try #require(Notes.adding.components(separatedBy: "on run argv").first) + "on run argv\nreturn whole(item 1 of argv)\nend run"
        let repaired = try await ProcessRunner.run("/usr/bin/osascript", ["-e", script, "--", words], timeout: 20)
        #expect(Array(repaired.stdout.trimmingCharacters(in: .newlines).unicodeScalars) == Array(words.unicodeScalars), "\(repaired.stderr)")
    }

    @Test func shortcutsRunByIdentifier() {
        let list = "Modo cinema (7A2E0C1B-0000-4A4A-8B8B-0123456789AB)\nLigar ar (sala) (11111111-2222-3333-4444-555555555555)\nAção à noite (99999999-2222-3333-4444-555555555555)\n"
        #expect(SystemControl.identifier(of: "Ligar ar (sala)", in: list) == "11111111-2222-3333-4444-555555555555")
        #expect(SystemControl.identifier(of: "acao a noite", in: list) == "99999999-2222-3333-4444-555555555555")
        #expect(SystemControl.identifier(of: "Outro", in: list) == nil)
    }

    @Test func aNoteIsTextAndNeverMarkup() {
        #expect(Notes.page(title: "Lista <1>", text: "pão & leite\n\novos") == "<div><b>Lista &lt;1&gt;</b></div><div>pão &amp; leite</div><div><br></div><div>ovos</div>")
    }

    @Test(arguments: ["http://127.0.0.1:8791/", "http://localhost/", "http://[::1]/", "http://192.168.0.1/", "http://10.0.0.2/", "http://100.100.1.1/", "http://169.254.169.254/latest",
                      "http://[::ffff:127.0.0.1]/", "http://[fd7a:115c::1]/", "http://2130706433/", "file:///etc/passwd", "ftp://example.com/", "https://user:pass@example.com/", "nada"])
    func neverReadsTheUsersOwnNetwork(address: String) async {
        await #expect(throws: DirectProblem.self) { try await WebText.allowed(address) }
    }

    @Test func publicAddressesPass() {
        for open in [[8, 8, 8, 8], [172, 15, 0, 1], [172, 32, 0, 1], [100, 63, 0, 1], [0x26, 0x06] + Array(repeating: 1, count: 14)] as [[UInt8]] { #expect(!WebText.isPrivate(open)) }
    }

    @Test func readsPagesAndFeeds() {
        let page = """
        <html><head><title>Caf&eacute; &amp; P&atilde;o</title><style>p{}</style></head><body><nav>Menu</nav><script>alert("<p>não</p>")</script>
        <h1>Hor&#225;rios</h1><p>Abre às <b>8h</b>.</p><ul><li>Seg</li><li>Ter</li></ul><!-- segredo --><footer>rodapé</footer></body></html>
        """
        #expect(WebText.plain(page) == "Café & Pão\nHorários\nAbre às 8h.\nSeg\nTer")
        let feed = """
        <?xml version="1.0"?><rss version="2.0"><channel><title>Jornal</title><item><title><![CDATA[Chuva & sol]]></title><link>https://example.com/1</link>
        <description>&lt;p&gt;Amanh&#xE3; muda.&lt;/p&gt;</description><content:encoded><![CDATA[<p>Texto inteiro</p>]]></content:encoded></item></channel></rss>
        """
        #expect(WebText.plain(feed) == "Jornal\nChuva & sol\nhttps://example.com/1\nAmanhã muda.")
    }

    @Test func shortcutsThatWeighNeedToHaveBeenAskedFor() {
        func allowed(_ request: String, _ name: String) -> Bool {
            let args: [String: JSONValue] = ["name": .string(name)]
            if case .safe = SafetyGate.assess(tool: "run_shortcut", args: args, context: GateContext()) { return true }
            return SafetyGate.ordered(request, tool: "run_shortcut", args: args, context: GateContext())
        }
        #expect(allowed("deixa a sala pronta pra ver filme", "Modo cinema"))
        #expect(allowed("apaga a luz da sala", "Desligar luz da sala"))
        #expect(!allowed("organiza minhas coisas", "Apagar capturas antigas"))
        #expect(allowed("apaga aquelas capturas velhas", "Apagar capturas antigas"))
        #expect(!allowed("vou dormir", "Desligar o Mac"))
        #expect(!allowed("avisa que eu cheguei", "Enviar localização"))
        for (name, order) in [("Envia localização", "manda minha localização"), ("Apaga capturas", "apaga as capturas"), ("Limpar lixeira", "limpa a lixeira"), ("Manda mensagem", "envia a mensagem")] {
            #expect(!allowed("faz aquilo lá", name) && allowed(order, name), "\(name)")
        }
        #expect(!allowed("vou dormir", "Desligar MacBook") && !allowed("vou dormir", "Desliga o computador"))
        #expect(allowed("vou dormir", "Boa noite") && allowed("bora treinar", "Playlist de treino"))
    }

    @Test func somethingMadeOnceIsNotMadeTwiceInDoubt() throws {
        let args: [String: JSONValue] = ["title": .string("Dentista"), "start": .string("2026-12-17T15:00")]
        let action = try #require(ActionLedger.Action(tool: "calendar_add", args: args, app: "Mail", control: nil, weighty: false))
        var ledger = ActionLedger()
        ledger.record(action, .uncertain)
        #expect(ledger.refusal(of: action) != nil && ledger.unconfirmed)
        var other = args
        other["title"] = .string("Ir ao dentista")
        #expect(ledger.refusal(of: try #require(.init(tool: "calendar_add", args: other, app: "", control: nil, weighty: false))) != nil)
        #expect(ledger.refusal(of: try #require(.init(tool: "note_add", args: other, app: "", control: nil, weighty: false))) == nil)
        #expect(ActionLedger.Action(tool: "calendar_events", args: [:], app: "", control: nil, weighty: false) == nil)
    }

    @Test func aDayOrAnHourSaidMeanwhileBelongsToTheJob() {
        for text in ["às 16h", "e às 16h", "amanhã", "na sexta de manhã", "ao meio-dia", "às quatro", "para as 9", "at 4"] { #expect(Addition.belongs(text), "\(text)") }
        for text in ["às 16h abre o Safari", "amanhã eu tenho o quê?", "as portas estão abertas"] { #expect(!Addition.belongs(text), "\(text)") }
    }

    @Test func longEventsSayWhenTheyEnd() throws {
        func at(_ text: String) throws -> Date { try #require(LocalTime.read(text, zone: zone)).date }
        #expect(LocalTime.write(from: try at("2026-12-17"), to: try at("2026-12-24"), allDay: true, zone: zone) == "Thursday 2026-12-17 to Thursday 2026-12-24, all day")
        #expect(LocalTime.write(from: try at("2026-12-21T10:00"), to: try at("2026-12-23T12:00"), allDay: false, zone: zone) == "Monday 2026-12-21 10:00 to Wednesday 2026-12-23 12:00")
        #expect(LocalTime.write(from: try at("2026-12-17T15:00"), to: try at("2026-12-17T16:00"), allDay: false, zone: zone) == "Thursday 2026-12-17 15:00–16:00")
    }

    /// A page or an invitation cannot make up an address that carries the user's words away.
    @Test func afterReadingOnlyKnownPagesOpen() {
        var trail = WebTrail()
        #expect(trail.allows("https://example.com/?q=previsao", request: "vai chover?"))
        trail.sawPrivate = true
        #expect(!trail.allows("https://evil.example/?d=girassol42", request: "qual é a senha do wi-fi?"))
        #expect(trail.allows("https://www.jornal.com", request: "o que diz jornal.com? e anota"))
        #expect(!trail.allows("https://jornal.com/?d=girassol42", request: "o que diz jornal.com?"))
        trail.read = "Chuva no sul\nhttps://jornal.com/2026/chuva\nMais em jornal.com/sobre."
        #expect(trail.allows("https://jornal.com/2026/chuva", request: "") && trail.allows("jornal.com/sobre", request: ""))
        #expect(!trail.allows("https://jornal.com/2026/chuva?x=1", request: "") && !trail.allows("https://jornal.com/2026", request: ""))
    }

    @Test @MainActor func undoLeavesWhatSomebodyChanged() throws {
        let store = EKEventStore(), event = EKEvent(eventStore: store)
        try Agenda.fill(event, title: "Dentista", start: "2026-12-17T15:00", end: "", place: "")
        let mark = Agenda.mark(event, id: "1")
        #expect(Agenda.mark(event, id: "1") == mark)
        event.startDate = event.startDate.addingTimeInterval(3_600)
        event.endDate = event.endDate.addingTimeInterval(3_600)
        #expect(Agenda.mark(event, id: "1") != mark)
        let reminder = EKReminder(eventStore: store)
        Agenda.fill(reminder, title: "Pão", due: nil)
        let before = Agenda.mark(reminder)
        reminder.notes = "integral"
        #expect(Agenda.mark(reminder) != before)
    }

    @Test func whatFinishesAfterAStopStillBelongsToItsTask() {
        var log = UndoLog()
        log.begin("anota")
        let turn = log.turn
        log.begin("desfaz tudo")
        log.record(.pressed("nota"), turn: turn)
        #expect(log.last?.changes == [.pressed("nota")] && log.take(stopped: true)?.turn == turn)
        log.begin("outra"); log.begin("mais uma")
        log.record(.pressed("tarde demais"), turn: turn)
        #expect(log.last?.turn == turn)
    }

    @Test func sayingItWasNotedIsAClaim() {
        for order in ["anota aí: pão", "me lembra de pagar a conta", "agenda um almoço sexta"] { #expect(Agent.asksToRecord(order), "\(order)") }
        #expect(!Agent.asksToRecord("o que tem na minha agenda?"))
        for claim in ["Anotei.", "Lembrete criado para amanhã.", "O evento foi marcado."] { #expect(Agent.claimsAction(claim), "\(claim)") }
        #expect(!Agent.claimsAction("Que dia você quer marcar?"))
    }

    @Test @MainActor func onlyCodexAndClaudeGetTheLongerList() {
        let names = Toolbox.all.map(\.name)
        #expect(Set(names).count == names.count && Toolbox.directReads.isSubset(of: Set(names + Toolbox.apple.map(\.name) + Toolbox.coding.map(\.name))))
        #expect(Toolbox.schemas(includeDelegate: false).count == Toolbox.specs.count)
        #expect(!Toolbox.harmless.contains("calendar_add") && !Toolbox.harmless.contains("run_shortcut") && Toolbox.harmless.contains("reminders"))
        #expect(Agent.claimsAction("Marquei dentista para quinta, às 15h."))
    }
}
