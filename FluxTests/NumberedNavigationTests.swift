import Foundation
import Testing
@testable import Flux

/// The local correction to a numbered page control, decided from fixed observations. Nothing here touches the Mac.
@MainActor @Suite struct NumberedNavigationTests {
    private let t0 = Date(timeIntervalSince1970: 1_000)

    private func candidate(_ label: String, role: String = "Link", enabled: Bool = true, isField: Bool = false, risky: Bool = false) -> NumberedNavigation.Candidate {
        .init(label: label, role: role, enabled: enabled, isField: isField, risky: risky)
    }

    /// A reading of the page as the Toolbox keeps it: the app process, the window, the hash of the address and when it was read.
    private func reading(_ digest: Int?, window: Int = 9, pid: Int = 42, at: Date) -> NumberedNavigation.Binding {
        .init(pid: pid, windowID: window, digest: digest, at: at)
    }

    /// A move confirmed in a browser document: the reading before the press (address 1) and the reading after it (address 2).
    private func confirmed(_ label: String = "Página 2", at: Date? = nil) -> NumberedNavigation.Memory? {
        let after = at ?? t0
        return NumberedNavigation.confirmedMove(label: label, role: "Link", uniqueOnPage: true, risky: false,
                                                before: reading(1, at: after.addingTimeInterval(-1)), after: reading(2, at: after),
                                                app: "Safari", title: "Resultados – Página 2", browser: true, privateOrChat: false)
    }

    /// Whether the page now is the one the move led to, with the defaults of the confirmed move.
    private func sameDocument(_ memory: NumberedNavigation.Memory, now: NumberedNavigation.Binding?, front: Int? = 42, app: String = "Safari",
                              title: String = "Resultados – Página 2", browser: Bool = true, privateOrChat: Bool = false) -> Bool {
        NumberedNavigation.sameDocument(memory, now: now, frontPID: front, app: app, title: title, browser: browser, privateOrChat: privateOrChat)
    }

    // MARK: - Which controls are numbered pages

    @Test func aNumberedPageLabelIsRecognisedInPortugueseAndEnglish() {
        #expect(NumberedNavigation.label(of: "Página 2") == .init(prefix: "pagina", number: 2))
        #expect(NumberedNavigation.label(of: "Página dois") == .init(prefix: "pagina", number: 2), "a number said in words is the same page")
        #expect(NumberedNavigation.label(of: "Page 3") == .init(prefix: "page", number: 3))
        #expect(NumberedNavigation.label(of: "pág. 4") == .init(prefix: "pag", number: 4))
    }

    @Test func aLabelThatIsNotExactlyAPageNumberIsNotOne() {
        for text in ["Página 2 de 10", "Ir para a página 2", "Página", "Pagar 2", "Salvar", "Página 2 Próxima", "Page one of ten"] {
            #expect(NumberedNavigation.label(of: text) == nil, "\(text) is not a numbered page control")
        }
    }

    // MARK: - Which utterances are corrections

    @Test func anExplicitPortugueseCorrectionGivesThePageNumber() {
        #expect(NumberedNavigation.correctionNumber("não, era a três") == 3)
        #expect(NumberedNavigation.correctionNumber("não era a três") == 3)
        #expect(NumberedNavigation.correctionNumber("eu pedi a três") == 3)
        #expect(NumberedNavigation.correctionNumber("pedi a três") == 3)
        #expect(NumberedNavigation.correctionNumber("não, eu pedi a terceira") == 3)
        #expect(NumberedNavigation.correctionNumber("eu pedi a 3") == 3)
        #expect(NumberedNavigation.correctionNumber("eu pedi a página três") == 3, "a page word may come before the number")
    }

    @Test func anExplicitEnglishCorrectionGivesThePageNumber() {
        #expect(NumberedNavigation.correctionNumber("no, the third") == 3)
        #expect(NumberedNavigation.correctionNumber("I asked for the third") == 3)
        #expect(NumberedNavigation.correctionNumber("I asked for three") == 3)
        #expect(NumberedNavigation.correctionNumber("no, I asked for page three") == 3)
    }

    @Test func broadOrUnrelatedSentencesAreNeverCorrections() {
        for text in ["eu pedi a três pra Ana", "era a três", "a três", "clica em página dois", "página dois", "não", "eu pedi",
                     "eu pedi a três e depois a quatro", "the third", "bom, eu pedi a três", "eu pedi a rua três", "eu pedi a pessoa"] {
            #expect(NumberedNavigation.correctionNumber(text) == nil, "“\(text)” must not be read as a correction")
        }
    }

    @Test func aNumberAboveTheWordsAPageCountsIsNotACorrection() {
        #expect(NumberedNavigation.correctionNumber("eu pedi a onze") == nil)
        #expect(NumberedNavigation.correctionNumber("eu pedi a 42") == nil)
    }

    // MARK: - What a confirmed move remembers

    @Test func onlyAUniqueNonRiskyNumberedControlWhosePageChangedIsRemembered() {
        #expect(confirmed() != nil)
        #expect(confirmed()?.number == 2)
        #expect(confirmed()?.prefix == "pagina")
        #expect(confirmed()?.windowID == 9)
        #expect(confirmed()?.at == t0, "the memory is dated by the reading after the press")
    }

    @Test func aPressThatLeftThePageAloneIsNotRemembered() {
        let unchanged = NumberedNavigation.confirmedMove(label: "Página 2", role: "Link", uniqueOnPage: true, risky: false,
                                                         before: reading(7, at: t0), after: reading(7, at: t0),
                                                         app: "Safari", title: "x", browser: true, privateOrChat: false)
        #expect(unchanged == nil, "a press that changed nothing is not a confirmed move")
    }

    @Test func aPressWithoutAKnownAddressBeforeOrAfterIsNotRemembered() {
        let before = reading(1, at: t0), after = reading(2, at: t0)
        let unknownBefore = NumberedNavigation.confirmedMove(label: "Página 2", role: "Link", uniqueOnPage: true, risky: false,
                                                             before: nil, after: after, app: "Safari", title: "x", browser: true, privateOrChat: false)
        let noAddressBefore = NumberedNavigation.confirmedMove(label: "Página 2", role: "Link", uniqueOnPage: true, risky: false,
                                                               before: reading(nil, at: t0), after: after, app: "Safari", title: "x", browser: true, privateOrChat: false)
        let noAddressAfter = NumberedNavigation.confirmedMove(label: "Página 2", role: "Link", uniqueOnPage: true, risky: false,
                                                              before: before, after: reading(nil, at: t0), app: "Safari", title: "x", browser: true, privateOrChat: false)
        #expect(unknownBefore == nil)
        #expect(noAddressBefore == nil, "a window with no address before the press is not bound")
        #expect(noAddressAfter == nil, "a window with no address after the press is not bound")
    }

    @Test func aPressThatMovedToAnotherWindowOrProcessIsNotRemembered() {
        let otherWindow = NumberedNavigation.confirmedMove(label: "Página 2", role: "Link", uniqueOnPage: true, risky: false,
                                                           before: reading(1, at: t0), after: reading(2, window: 10, at: t0),
                                                           app: "Safari", title: "x", browser: true, privateOrChat: false)
        let otherProcess = NumberedNavigation.confirmedMove(label: "Página 2", role: "Link", uniqueOnPage: true, risky: false,
                                                            before: reading(1, at: t0), after: reading(2, pid: 43, at: t0),
                                                            app: "Safari", title: "x", browser: true, privateOrChat: false)
        #expect(otherWindow == nil, "the page must be read in the window the press was made in")
        #expect(otherProcess == nil)
    }

    @Test func aNonUniqueRiskyNonBrowserOrPrivateMoveIsNotRemembered() {
        func move(_ label: String = "Página 2", role: String = "Link", unique: Bool = true, risky: Bool = false,
                  browser: Bool = true, privateOrChat: Bool = false) -> NumberedNavigation.Memory? {
            NumberedNavigation.confirmedMove(label: label, role: role, uniqueOnPage: unique, risky: risky, before: reading(1, at: t0),
                                             after: reading(2, at: t0), app: "Safari", title: "x", browser: browser, privateOrChat: privateOrChat)
        }
        #expect(move() != nil)
        #expect(move(unique: false) == nil, "two controls with that name are not one page control")
        #expect(move(risky: true) == nil, "a risky control is never a move to remember")
        #expect(move(browser: false) == nil, "only a browser document is corrected")
        #expect(move(privateOrChat: true) == nil, "a chat or a private page is never corrected")
        #expect(move("Salvar") == nil, "only a numbered page control is remembered")
        #expect(move(role: "TextField") == nil, "only a kind of control that is pressed")
    }

    // MARK: - The window and page it may be corrected in

    @Test func theCorrectionIsOnlyInTheWindowAndPageTheMoveLedTo() {
        let memory = confirmed()!
        #expect(sameDocument(memory, now: reading(2, at: t0)))
        #expect(!sameDocument(memory, now: reading(2, at: t0), front: 7), "another app in front is not the same focus")
        #expect(!sameDocument(memory, now: reading(2, at: t0), front: nil))
        #expect(!sameDocument(memory, now: reading(2, at: t0), title: "Outra página"), "another document is not the same one")
        #expect(!sameDocument(memory, now: reading(2, at: t0), browser: false))
        #expect(!sameDocument(memory, now: reading(2, at: t0), privateOrChat: true))
        #expect(!sameDocument(memory, now: reading(2, window: 10, at: t0)), "the same title in another window is another document")
        #expect(!sameDocument(memory, now: reading(2, pid: 43, at: t0)), "another app process is another document")
        #expect(!sameDocument(memory, now: reading(3, at: t0)), "an address changed since the move is another page")
        #expect(!sameDocument(memory, now: reading(nil, at: t0)), "without a known address the page is not known")
        #expect(!sameDocument(memory, now: nil))
    }

    @Test func aReadingOlderThanTheMoveDoesNotBindTheWindow() {
        let memory = confirmed()!
        #expect(!NumberedNavigation.sameWindow(memory, now: reading(2, at: t0.addingTimeInterval(-1)), frontPID: 42),
                "the page read last must be the one read after the move")
        #expect(NumberedNavigation.sameWindow(memory, now: reading(2, at: t0.addingTimeInterval(4)), frontPID: 42),
                "a newer reading of the same address is still the same page")
    }

    // MARK: - The sibling that is pressed

    @Test func theExactUniqueSiblingIsTheOneCorrectedTo() {
        let memory = confirmed()!
        let page = [candidate("Página 1"), candidate("Página 2"), candidate("Página 3"), candidate("Próxima")]
        #expect(NumberedNavigation.sibling(of: memory, number: 3, candidates: page, now: t0) == "Página 3")
    }

    @Test func aSiblingSaidInWordsIsTheSameExactPage() {
        let memory = confirmed()!
        let page = [candidate("Página 2"), candidate("Página três")]
        #expect(NumberedNavigation.sibling(of: memory, number: 3, candidates: page, now: t0) == "Página três")
    }

    @Test func noSiblingOrMoreThanOneIsAsked() {
        let memory = confirmed()!
        #expect(NumberedNavigation.sibling(of: memory, number: 3, candidates: [candidate("Página 2")], now: t0) == nil, "no sibling")
        let twice = [candidate("Página 3"), candidate("Página três")]
        #expect(NumberedNavigation.sibling(of: memory, number: 3, candidates: twice, now: t0) == nil, "ambiguous: two matches")
    }

    @Test func aSiblingThatIsDisabledAFieldRiskyOrOfAnotherKindIsNotPressed() {
        let memory = confirmed()!
        #expect(NumberedNavigation.sibling(of: memory, number: 3, candidates: [candidate("Página 3", enabled: false)], now: t0) == nil)
        #expect(NumberedNavigation.sibling(of: memory, number: 3, candidates: [candidate("Página 3", isField: true)], now: t0) == nil)
        #expect(NumberedNavigation.sibling(of: memory, number: 3, candidates: [candidate("Página 3", risky: true)], now: t0) == nil)
        #expect(NumberedNavigation.sibling(of: memory, number: 3, candidates: [candidate("Página 3", role: "StaticText")], now: t0) == nil)
    }

    @Test func aDifferentPageWordOrAnExtendedLabelIsNotTheSibling() {
        let memory = confirmed()!
        #expect(NumberedNavigation.sibling(of: memory, number: 3, candidates: [candidate("Page 3")], now: t0) == nil, "another page word is another control")
        #expect(NumberedNavigation.sibling(of: memory, number: 3, candidates: [candidate("Página 3 de 10")], now: t0) == nil)
    }

    @Test func theSameNumberIsNotACorrection() {
        let memory = confirmed()!
        #expect(NumberedNavigation.sibling(of: memory, number: 2, candidates: [candidate("Página 2")], now: t0) == nil)
    }

    // MARK: - Only for a short time

    @Test func aMoveCanBeCorrectedWithinTheTimeToLiveAndNotAfter() {
        let memory = confirmed()!
        let page = [candidate("Página 3")]
        #expect(NumberedNavigation.sibling(of: memory, number: 3, candidates: page, now: t0.addingTimeInterval(NumberedNavigation.ttl)) == "Página 3")
        #expect(NumberedNavigation.sibling(of: memory, number: 3, candidates: page, now: t0.addingTimeInterval(NumberedNavigation.ttl + 1)) == nil)
        #expect(NumberedNavigation.sibling(of: memory, number: 3, candidates: page, now: t0.addingTimeInterval(-1)) == nil, "never before the move")
    }

    // MARK: - The whole QA path, from the press to the correction

    @Test func aConfirmedPageTwoIsCorrectedToPageThreeAndAnUnrelatedNextRequestIsNot() {
        let memory = confirmed()!
        let afterPress = [candidate("Página 1"), candidate("Página 2"), candidate("Página 3")]
        // "eu pedi a três" is read as the correction, and its sibling is the one pressed.
        let number = NumberedNavigation.correctionNumber("eu pedi a três")
        #expect(number.flatMap { NumberedNavigation.sibling(of: memory, number: $0, candidates: afterPress, now: t0.addingTimeInterval(5)) } == "Página 3")
        // A request that is not a correction is never decided here.
        #expect(NumberedNavigation.correctionNumber("abre o Safari") == nil)
    }
}
