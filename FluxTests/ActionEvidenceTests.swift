import Foundation
import Testing
@testable import Flux

/// The evidence Flux asks for before it says a step reached the Mac, decided from fixed observations. Nothing here reads the clipboard,
/// a window or a page.
@MainActor @Suite struct ActionEvidenceTests {
    private func press(_ label: String, row: Double = 1) -> ActionLedger.Action {
        ActionLedger.Action(tool: "press", args: ["row": .number(row)], app: "com.example.notas",
                            control: Toolbox.Row(role: "Button", label: label), weighty: false)!
    }

    private func stamp(pid: Int = 2, window: Int = 10, title: String = "Pauta") -> TargetStamp {
        TargetStamp(pid: pid, windowID: window, title: title)
    }

    // MARK: - Which copy an item makes

    @Test func aPictureCopyIsRecognisedInEnglishAndPortuguese() {
        for label in ["Copy Image", "copy image", "Copiar imagem", "Copiar a imagem", "Copy Picture", "Copiar foto", "Copy Image to Clipboard"] {
            #expect(CopyClassifier.kind(of: label) == .picture, "\(label)")
        }
    }

    @Test func copyingTextAboutAPictureIsNotAPictureCopy() {
        for label in ["Copy Image Address", "Copy Image URL", "Copiar endereço da imagem", "Copiar link da imagem", "Copy Image Name", "Copiar texto da imagem"] {
            #expect(CopyClassifier.kind(of: label) == .text, "\(label)")
        }
    }

    @Test func aPlainCopyIsATextCopy() {
        for label in ["Copy", "Copiar", "Copy Link", "Copiar link"] {
            #expect(CopyClassifier.kind(of: label) == .text, "\(label)")
        }
    }

    @Test func somethingThatIsNotAClipboardCopyIsNotClassified() {
        for label in ["Copy to Folder", "Copiar para a pasta", "Copy File", "Copiar arquivo", "Save Image", "Salvar imagem", "Imagem", ""] {
            #expect(CopyClassifier.kind(of: label) == nil, "\(label)")
        }
    }

    // MARK: - What a copy says

    @Test func aCopyThatChangedTheClipboardIsReachedAndAPictureCopySaysSo() {
        let picture = CopyReply.make(.verified, kind: .picture, label: "Copy Image", reply: "Chose “Copy Image”.")
        #expect(picture.level == .reached)
        #expect(picture.settled)
        #expect(!picture.failed)
        #expect(picture.text.hasSuffix("The clipboard holds a picture."))

        let text = CopyReply.make(.verified, kind: .text, label: "Copy Link", reply: "Chose “Copy Link”.")
        #expect(text.text.hasSuffix("The clipboard changed."))
        #expect(text.settled)
    }

    @Test func aCopyThatLeftTheClipboardAloneIsKnownNotToHaveHappened() {
        let reply = CopyReply.make(.pending("the clipboard did not change"), kind: .picture, label: "Copy Image", reply: "Chose “Copy Image”.")
        #expect(reply.failed)
        #expect(Toolbox.isFailure(reply.text), "the failure wording lets the rest of the app read it as a failure")
        #expect(reply.text.contains("“Copy Image”"))
        #expect(!reply.settled)
        #expect(reply.level == .asked)
    }

    @Test func aPictureCopyWhoseTypeCannotBeCheckedIsAcceptedButNotConfirmed() {
        let reply = CopyReply.make(.unknown("the clipboard changed, but its picture type could not be checked"),
                                   kind: .picture, label: "Copy Image", reply: "Chose “Copy Image”.")
        #expect(reply.uncertain)
        #expect(!reply.failed)
        #expect(!reply.settled)
        #expect(reply.level == .asked)
        #expect(reply.text.hasPrefix("Chose “Copy Image”."))
        #expect(reply.text.contains("Not confirmed"))
    }

    // MARK: - Windows and tabs: what was read, and what can be seen now

    @Test func theSameWindowWithTheSameTitleIsTheSameWindow() {
        #expect(TargetGuard.compare(stamp(), stamp()) == .same)
    }

    @Test func aChangedTitleIsAChangedPageUntilItIsReadAgain() {
        // A ticking title (an unread count) is refused rather than trusted: find reads it again and makes it the new identity.
        #expect(TargetGuard.compare(stamp(title: "Pauta"), stamp(title: "Pauta (3)")) == .changed("page"))
    }

    @Test func aDifferentWindowOfTheSameAppIsAChangedWindow() {
        #expect(TargetGuard.compare(stamp(window: 10), stamp(window: 11)) == .changed("window"))
    }

    @Test func aDifferentAppIsAChangedApp() {
        #expect(TargetGuard.compare(stamp(pid: 2), stamp(pid: 7)) == .changed("app"))
    }

    @Test func aWindowThatWasNeverTitledIsIdentifiedByItsIdWhenItsTitleStillIsNot() {
        #expect(TargetGuard.compare(stamp(title: ""), stamp(title: "Qualquer coisa")) == .same)
    }

    // MARK: - Regressions: a window that vanished or cannot be read is never the same

    @Test func aWindowThatCanNoLongerBeFoundIsUnverifiableNotSame() {
        let verdict = TargetGuard.compare(stamp(), nil)
        guard case .unverifiable = verdict else { Issue.record("a vanished window must not verify as the same"); return }
        #expect(verdict != .same)
        #expect(TargetGuard.admit(verdict) != .admit, "a vanished window must not be acted on")
    }

    @Test func aTitleThatCanNoLongerBeReadIsUnverifiableNotSame() {
        let verdict = TargetGuard.compare(stamp(title: "Pauta"), stamp(title: ""))
        guard case .unverifiable = verdict else { Issue.record("an unreadable title must not verify as the same"); return }
        #expect(TargetGuard.admit(verdict) != .admit)
    }

    @Test func onlyAVerifiedSameWindowAdmitsAStep() {
        #expect(TargetGuard.admit(.same) == .admit)
        for verdict in [StampVerdict.changed("page"), .changed("window"), .changed("app"), .unverifiable("the window can no longer be found")] {
            guard case .refuse(let text) = TargetGuard.admit(verdict) else { Issue.record("\(verdict) must refuse"); continue }
            #expect(Toolbox.isFailure(text), "the refusal reads as a failure to the rest of the app")
        }
    }

    @Test func onlyAnUnverifiableWindowIsObservedAgainBeforeRefusing() {
        #expect(StampVerdict.unverifiable("x").isUnverifiable)
        #expect(!StampVerdict.same.isUnverifiable)
        #expect(!StampVerdict.changed("page").isUnverifiable, "a changed window is refused at once, not observed again")
    }

    // MARK: - Which steps are checked, and against what

    @Test func readsAndScrollingAreNeverChecked() {
        for tool in ["find", "look", "scroll", "say", "notifications", "open_app", "open_url", "quit_app"] {
            #expect(ActExposureRule.of(tool: tool, ordered: false, hasRow: false, key: nil, modifiers: [], mouseAction: "click") == .none, "\(tool)")
        }
    }

    @Test func aModelsChangesAreAlwaysChecked() {
        #expect(ActExposureRule.of(tool: "type_text", ordered: false, hasRow: false, key: nil, modifiers: [], mouseAction: "click") == .checked)
        #expect(ActExposureRule.of(tool: "press_keys", ordered: false, hasRow: false, key: "t", modifiers: ["cmd"], mouseAction: "click") == .checked)
        #expect(ActExposureRule.of(tool: "close_window", ordered: false, hasRow: false, key: nil, modifiers: [], mouseAction: "click") == .checked)
        #expect(ActExposureRule.of(tool: "mouse", ordered: false, hasRow: false, key: nil, modifiers: [], mouseAction: "click") == .checked)
        #expect(ActExposureRule.of(tool: "mouse", ordered: false, hasRow: false, key: nil, modifiers: [], mouseAction: "move") == .none, "a pointer move changes nothing")
    }

    @Test func anOrderedFreshShortcutIsNotHeld() {
        for (key, modifiers) in [("t", ["cmd"]), ("n", ["cmd"]), ("c", ["cmd"]), ("l", ["cmd"])] {
            #expect(ActExposureRule.of(tool: "press_keys", ordered: true, hasRow: false, key: key, modifiers: modifiers, mouseAction: "click") == .none,
                    "cmd+\(key) opens or copies: it is not held")
        }
    }

    @Test func anOrderedCommitOrClosingIsChecked() {
        #expect(ActExposureRule.of(tool: "press_keys", ordered: true, hasRow: false, key: "return", modifiers: [], mouseAction: "click") == .checked)
        #expect(ActExposureRule.of(tool: "press_keys", ordered: true, hasRow: false, key: "w", modifiers: ["cmd"], mouseAction: "click") == .checked)
        #expect(ActExposureRule.of(tool: "press_keys", ordered: true, hasRow: false, key: "q", modifiers: ["cmd"], mouseAction: "click") == .checked)
    }

    @Test func anOrderedRowPressIsCheckedAndARowlessOneIsNot() {
        #expect(ActExposureRule.of(tool: "press", ordered: true, hasRow: true, key: nil, modifiers: [], mouseAction: "click") == .checked)
        #expect(ActExposureRule.of(tool: "press", ordered: true, hasRow: false, key: nil, modifiers: [], mouseAction: "click") == .none)
        #expect(ActExposureRule.of(tool: "type_text", ordered: true, hasRow: false, key: nil, modifiers: [], mouseAction: "click") == .checked, "typing goes to the focused field")
        #expect(ActExposureRule.of(tool: "mouse", ordered: true, hasRow: false, key: nil, modifiers: [], mouseAction: "click") == .checked)
    }

    @Test func aModelsUncheckableOrChangedWindowIsHeldUntilItIsReadAgain() {
        let plan = TargetGuard.plan(exposure: .checked, ordered: false, observed: stamp(), targetPID: 2, lost: true)
        guard case .needReading(let text) = plan else { Issue.record("a lost identity must need a reading"); return }
        #expect(Toolbox.isFailure(text))
        #expect(TargetGuard.plan(exposure: .checked, ordered: false, observed: stamp(), targetPID: 2, lost: false) == .verify(stamp()))
    }

    @Test func aModelsStepWithNoReadingIsHeldUntilTheWindowIsRead() {
        let plan = TargetGuard.plan(exposure: .checked, ordered: false, observed: nil, targetPID: 2, lost: false)
        guard case .needReading = plan else { Issue.record("a model's step needs a reading first"); return }
    }

    @Test func anOrderedStepWithNoReadingOfThisAppIsNotHeld() {
        #expect(TargetGuard.plan(exposure: .checked, ordered: true, observed: nil, targetPID: 2, lost: false) == .skip)
        #expect(TargetGuard.plan(exposure: .checked, ordered: true, observed: stamp(pid: 7), targetPID: 2, lost: false) == .skip,
                "a reading of another app protects nothing here")
        #expect(TargetGuard.plan(exposure: .checked, ordered: true, observed: stamp(), targetPID: 2, lost: false) == .verify(stamp()))
    }

    @Test func anUnlistedStepIsNeverPlanned() {
        #expect(TargetGuard.plan(exposure: .none, ordered: false, observed: nil, targetPID: 2, lost: true) == .skip)
    }

    // MARK: - Takeover ends only on the same window

    @Test func aTakeoverEndsOnlyWhenTheSameWindowIsFoundAgain() {
        let baseline = stamp()
        #expect(TargetGuard.clearsTakeover(baseline: baseline, now: stamp()))
        #expect(!TargetGuard.clearsTakeover(baseline: baseline, now: stamp(window: 11)), "another window does not end it")
        #expect(!TargetGuard.clearsTakeover(baseline: baseline, now: stamp(title: "Outra pauta")), "another page does not end it")
        #expect(!TargetGuard.clearsTakeover(baseline: baseline, now: stamp(pid: 7)), "another app does not end it")
    }

    @Test func aTakeoverWithoutABaselineIsNotEnded() {
        #expect(!TargetGuard.clearsTakeover(baseline: nil, now: stamp()))
    }

    // MARK: - Writes that build on a value read earlier

    @Test func aWriteProceedsOnlyWhileTheFieldStillHoldsTheValueListed() {
        #expect(WriteBaseline.decide(holdsValue: true, stamp: .same) == .proceed)
        if case .refused(let why) = WriteBaseline.decide(holdsValue: false, stamp: .same) {
            #expect(why.contains("changed since it was read"))
        } else {
            Issue.record("a changed field must refuse the write")
        }
    }

    @Test func aWriteIsRefusedWhenTheFieldCannotBeReadAgain() {
        if case .refused(let why) = WriteBaseline.decide(holdsValue: nil, stamp: .same) {
            #expect(why.contains("could not be read again"))
        } else {
            Issue.record("an unreadable field must refuse the write")
        }
    }

    @Test func aWriteIsRefusedWhenTheWindowChangedEvenIfTheFieldHoldsItsValue() {
        if case .refused(let why) = WriteBaseline.decide(holdsValue: true, stamp: .changed("page")) {
            #expect(why.contains("page changed"))
        } else {
            Issue.record("a changed page must refuse the write")
        }
    }

    // MARK: - Hosts

    @Test func aPageShowsItsHostAndTheWwwOrSubdomainOfIt() {
        #expect(HostProof.shows("www.example.com", asked: "example.com"))
        #expect(HostProof.shows("news.example.com", asked: "example.com"))
        #expect(HostProof.shows("example.com", asked: "www.example.com"))
    }

    @Test func aRedirectToAnotherSiteIsNotTheAskedHost() {
        #expect(!HostProof.shows("other.org", asked: "example.com"))
        #expect(!HostProof.shows("example.com", asked: "news.example.com"), "a parent host is not the subdomain asked for")
        #expect(!HostProof.shows("", asked: "example.com"))
        #expect(!HostProof.shows("example.com.evil.net", asked: "example.com"), "a longer name that only starts the same is not the host")
    }

    @Test func theHostOfAnAddressIsLowercasedAndNoPath() {
        #expect(HostProof.host(of: "https://WWW.Example.com/a?b=c") == "www.example.com")
        #expect(HostProof.host(of: "not an address") == nil)
    }

    // MARK: - Opening: accepted, and reached

    @Test func anAppWithoutAWindowIsOnlyAskedFor() {
        let reply = OpenReply.make(name: "Notas", window: nil, inFront: nil)
        #expect(reply.level == .asked)
        #expect(reply.uncertain)
        #expect(reply.text == "Asked to open Notas. It has no window yet.")
    }

    @Test func anAppWithAWindowIsReachedAndSaysWhetherItIsInFront() {
        let front = OpenReply.make(name: "Notas", window: "Ideias", inFront: true)
        #expect(front.level == .reached)
        #expect(front.text.hasSuffix("It is in front."))

        let behind = OpenReply.make(name: "Notas", window: "Ideias", inFront: false)
        #expect(behind.level == .reached)
        #expect(behind.text.contains("It is not in front"))

        let unknown = OpenReply.make(name: "Notas", window: "Ideias", inFront: nil)
        #expect(unknown.level == .reached)
        #expect(!unknown.text.contains("in front"))
    }

    // MARK: - Goals judged from probes

    @Test func theAppInFrontIsTheOneOpenedWhenItIsSeenThere() {
        #expect(ActionVerification.judge(.frontmost(pid: 2), ActionProbe(frontPID: 2)) == .verified)
        #expect(ActionVerification.judge(.frontmost(pid: 2), ActionProbe(frontPID: 5)) == .pending("another app is in front"))
        guard case .unknown = ActionVerification.judge(.frontmost(pid: 2), ActionProbe(frontPID: nil)) else {
            Issue.record("an unreadable front app is unknown, not in front"); return
        }
    }

    @Test func thePageShowsTheAskedHostOnlyWhenTheHostMatches() {
        #expect(ActionVerification.judge(.pageShows(host: "example.com"), ActionProbe(shownHost: "www.example.com")) == .verified)
        #expect(ActionVerification.judge(.pageShows(host: "example.com"), ActionProbe(shownHost: "other.org")) == .pending("the page shows another address"))
        guard case .unknown = ActionVerification.judge(.pageShows(host: "example.com"), ActionProbe(shownHost: nil)) else {
            Issue.record("an unreadable page is unknown, not shown"); return
        }
    }

    // MARK: - Settling doubts by goal

    @Test func aVerifiedCopySettlesAnEarlierUnconfirmedCopy() {
        var ledger = ActionLedger()
        let first = press("Copy Image")
        ledger.record(first, .uncertain)
        ledger.tag(first, goal: "copy")
        #expect(ledger.unconfirmed)
        let second = ActionLedger.Action(tool: "press_keys", args: ["keys": .string("cmd+c")], app: "com.example.notas", control: nil, weighty: false)!
        ledger.record(second, .done)
        ledger.settle(goal: "copy")
        #expect(!ledger.unconfirmed, "a verified copy by another route settles the earlier doubt")
    }

    @Test func aCopyDoesNotSettleAnOpenedPageDoubt() {
        var ledger = ActionLedger()
        let open = ActionLedger.Action(tool: "open_url", args: ["url": .string("https://example.com")], app: "", control: nil, weighty: false)!
        ledger.record(open, .uncertain)
        ledger.tag(open, goal: "page:example.com")
        ledger.settle(goal: "copy")
        #expect(ledger.unconfirmed)
        ledger.settle(goal: "page:example.com")
        #expect(!ledger.unconfirmed)
    }

    @Test func aTakeoverIsAnUnconfirmedStateUntilItIsEnded() {
        var ledger = ActionLedger()
        ledger.record(press("Atualizar"), .done)
        ledger.noteTakeover()
        #expect(ledger.isTakenOver)
        ledger.noteFreshRead()
        #expect(!ledger.isTakenOver)
    }
    // MARK: - A row that was never listed is refused by its own step

    @Test func aRowNotListedIsLeftToTheStepsOwnRefusal() {
        for tool in ["press", "double_click", "right_click", "type_text", "press_keys"] {
            #expect(ActExposureRule.leavesRowRefusalToStep(tool: tool, rowGiven: true, rowAimed: false), "\(tool) refuses an unlisted row itself")
        }
    }

    @Test func aListedRowOrARowlessStepIsStillCheckedHere() {
        #expect(!ActExposureRule.leavesRowRefusalToStep(tool: "press", rowGiven: true, rowAimed: true))
        #expect(!ActExposureRule.leavesRowRefusalToStep(tool: "press_keys", rowGiven: false, rowAimed: false), "a rowless key is not a row")
        #expect(!ActExposureRule.leavesRowRefusalToStep(tool: "mouse", rowGiven: true, rowAimed: false), "mouse does not refuse an unlisted row by itself here")
        #expect(!ActExposureRule.leavesRowRefusalToStep(tool: "close_window", rowGiven: true, rowAimed: false))
    }
}
