import Foundation
import Testing
@testable import Flux

/// Live awareness of the window in front, driven only by injected observations and fixed times. Nothing here reads the real Mac.
@MainActor @Suite struct WorkspaceAwarenessTests {
    private let t0 = Date(timeIntervalSince1970: 1_000)

    private func seen(pid: Int = 2, window: Int? = 10, title: String = "Ideias", hidden: Bool = false,
                      selection: [String] = [], fields: [String: String] = [:], dialog: Bool = false) -> WorkspaceAwareness.Observed {
        .init(pid: pid, windowID: window, title: title, isPrivate: hidden, selection: selection, fields: fields, dialogOpen: dialog)
    }

    /// A job working in app 2, with one reading of its window.
    private func working(title: String = "Ideias", fields: [String: String] = ["Corpo": "rascunho"], selection: [String] = ["Corpo"]) -> WorkspaceAwareness {
        var awareness = WorkspaceAwareness()
        awareness.setTarget(pid: 2, app: "Notas", isPrivate: false)
        awareness.read(seen(title: title, selection: selection, fields: fields), at: t0)
        return awareness
    }

    /// Whether a switch is a takeover. Works on a copy, so the question stays a plain read of the state.
    private func takeover(_ state: WorkspaceAwareness, pid: Int, bundle: String?, at now: Date, jobRunning: Bool) -> Bool {
        var copy = state
        return copy.frontChanged(pid: pid, bundle: bundle, at: now, jobRunning: jobRunning)
    }

    // MARK: - What is kept, and for how long

    @Test func aReadingIsCurrentOnlyWhileRecentAndBeforeAnyAction() {
        let awareness = working()
        #expect(awareness.current(now: t0) != nil)
        #expect(awareness.current(now: t0.addingTimeInterval(WorkspaceAwareness.freshFor + 1)) == nil)
        var acting = working()
        acting.acted()
        #expect(acting.current(now: t0) == nil, "after an action the controls shown may have moved")
    }

    @Test func aReadOfAnotherAppIsStaleAndIgnored() {
        var awareness = working()
        awareness.read(seen(pid: 99, title: "Outra janela", fields: ["Corpo": "de outro app"]), at: t0.addingTimeInterval(1))
        let kept = awareness.current(now: t0.addingTimeInterval(1))
        #expect(kept?.pid == 2)
        #expect(kept?.title == "Ideias")
    }

    @Test func aFreshTargetDropsWhatWasSeenOfTheOldOneAndKeepsOnlyAHintForSwitchingBack() {
        var awareness = working()
        awareness.setTarget(pid: 3, app: "Pages", isPrivate: false)
        #expect(awareness.current(now: t0) == nil)
        #expect(awareness.summary(now: t0) == nil, "the new app has never been read")
        awareness.setTarget(pid: 2, app: "Notas", isPrivate: false)
        #expect(awareness.current(now: t0) == nil, "switching back is not a current reading until the window is read again")
        #expect(awareness.summary(now: t0) == nil, "an old reading is never said to a model")
    }

    @Test func switchingBackAndReadingAgainSaysWhatChangedWhileAway() {
        var awareness = working(fields: ["Corpo": "primeira frase"])
        awareness.setTarget(pid: 3, app: "Pages", isPrivate: false)
        awareness.setTarget(pid: 2, app: "Notas", isPrivate: false)
        awareness.read(seen(fields: ["Corpo": "primeira frase, mudada enquanto eu estava fora"]), at: t0.addingTimeInterval(30))
        let text = awareness.summary(now: t0.addingTimeInterval(30)) ?? ""
        #expect(text.contains("Changed since the last read: “Corpo”."))
        #expect(!text.contains("mudada enquanto"), "the value itself is never said")
    }

    @Test func aBaselineFromLongAgoDoesNotCountAsChanged() {
        var awareness = working(fields: ["Corpo": "antigo"])
        awareness.setTarget(pid: 3, app: "Pages", isPrivate: false)
        awareness.setTarget(pid: 2, app: "Notas", isPrivate: false)
        let later = t0.addingTimeInterval(WorkspaceAwareness.rememberedFor + 1)
        awareness.read(seen(fields: ["Corpo": "novo"]), at: later)
        #expect(awareness.reading?.changed.isEmpty == true)
    }

    @Test func aReadingOlderThanTheFreshWindowIsSaidAsOldNotAsCurrent() {
        let awareness = working()
        let text = awareness.summary(now: t0.addingTimeInterval(21))
        #expect(text?.contains("Read it again before relying on it") == true)
        #expect(text?.contains("21 s ago") == true)
    }

    // MARK: - What changed, and what the model may see

    @Test func aChangedFieldIsNamedWithoutItsValue() {
        var awareness = working(fields: ["Corpo": "primeira frase"])
        awareness.read(seen(fields: ["Corpo": "primeira frase, e uma segunda, inventada"]), at: t0.addingTimeInterval(2))
        let text = awareness.summary(now: t0.addingTimeInterval(2)) ?? ""
        #expect(text.contains("Changed since the last read: “Corpo”."))
        #expect(!text.contains("segunda, inventada"), "a value the user typed is never said to a model")
    }

    @Test func anUnchangedFieldIsNotReportedAsChanged() {
        var awareness = working(fields: ["Corpo": "igual"])
        awareness.read(seen(fields: ["Corpo": "igual"]), at: t0.addingTimeInterval(2))
        #expect(awareness.reading?.changed.isEmpty == true)
    }

    @Test func aDialogAndTheFocusAreSaid() {
        var awareness = WorkspaceAwareness()
        awareness.setTarget(pid: 2, app: "Notas", isPrivate: false)
        awareness.read(seen(selection: ["Corpo"], dialog: true), at: t0)
        let text = awareness.summary(now: t0) ?? ""
        #expect(text.contains("Selected or focused rows: “Corpo”."))
        #expect(text.contains("A sheet or dialog is open in it."))
    }

    @Test func changesShownAreCapped() {
        var awareness = working(fields: [:], selection: [])
        let many = Dictionary(uniqueKeysWithValues: (1...10).map { ("Campo \($0)", "v\($0)") })
        awareness.read(seen(fields: many), at: t0)
        awareness.read(seen(fields: many.mapValues { $0 + " mudou" }), at: t0.addingTimeInterval(1))
        let changed = awareness.reading?.changed ?? []
        #expect(changed.count == 10)
        let text = awareness.summary(now: t0.addingTimeInterval(1)) ?? ""
        #expect(text.components(separatedBy: "“Campo").count - 1 == WorkspaceAwareness.labelsShown)
    }

    @Test func digestsTellValuesApartWithinARunAndHideTheText() {
        #expect(WorkspaceAwareness.digest("a") == WorkspaceAwareness.digest("a"))
        #expect(WorkspaceAwareness.digest("a") != WorkspaceAwareness.digest("b"))
        let awareness = working(fields: ["Corpo": "um texto qualquer"])
        #expect(awareness.reading?.fieldDigests["Corpo"] == WorkspaceAwareness.digest("um texto qualquer"))
    }

    // MARK: - Private apps

    @Test func aPrivateAppKeepsNoTitleLabelsOrValues() {
        var awareness = WorkspaceAwareness()
        awareness.setTarget(pid: 4, app: "Mail", isPrivate: true)
        awareness.read(seen(pid: 4, title: "Caixa de entrada", hidden: true, selection: ["Assunto"],
                            fields: ["Senha": "invented-secret"], dialog: true), at: t0)
        #expect(awareness.reading?.title == "")
        #expect(awareness.reading?.selection.isEmpty == true)
        #expect(awareness.reading?.fieldDigests.isEmpty == true)
        #expect(awareness.summary(now: t0) == nil, "the name alone is said elsewhere, never the window's contents")
    }

    @Test func aPrivateAppIsNeverRememberedWhenLeft() {
        var awareness = WorkspaceAwareness()
        awareness.setTarget(pid: 4, app: "Mail", isPrivate: true)
        awareness.read(seen(pid: 4, title: "Caixa de entrada", hidden: true), at: t0)
        awareness.setTarget(pid: 2, app: "Notas", isPrivate: false)
        awareness.setTarget(pid: 4, app: "Mail", isPrivate: true)
        #expect(awareness.summary(now: t0) == nil)
    }

    // MARK: - Takeover

    @Test func aSwitchToAnotherAppDuringAJobIsATakeover() {
        let awareness = working()
        #expect(takeover(awareness, pid: 7, bundle: "com.example.other", at: t0, jobRunning: true))
    }

    @Test func aSwitchBeforeTheJobActsIsNotATakeover() {
        let awareness = working()
        #expect(!takeover(awareness, pid: 7, bundle: "com.example.other", at: t0, jobRunning: false))
    }

    @Test func aSwitchToTheJobsOwnAppIsNotATakeover() {
        let awareness = working()
        #expect(!takeover(awareness, pid: 2, bundle: "com.example.notes", at: t0, jobRunning: true))
    }

    @Test func aSwitchFluxItselfCausedIsNotATakeover() {
        var awareness = working()
        awareness.expectRaise(pid: 7, bundle: nil, at: t0)
        #expect(!takeover(awareness, pid: 7, bundle: "com.example.other", at: t0.addingTimeInterval(1), jobRunning: true))
    }

    @Test func aBundleFluxOpenedIsNotATakeoverWhateverItsProcessId() {
        var awareness = working()
        awareness.expectRaise(pid: nil, bundle: "com.apple.Safari", at: t0)
        #expect(!takeover(awareness, pid: 55, bundle: "com.apple.Safari", at: t0.addingTimeInterval(1), jobRunning: true))
    }

    @Test func anOpenStartedByFluxCoversAnyAppForAMoment() {
        var awareness = working()
        awareness.expectRaise(pid: nil, bundle: nil, at: t0)
        #expect(!takeover(awareness, pid: 61, bundle: nil, at: t0.addingTimeInterval(1), jobRunning: true))
    }

    @Test func theCoverOfFluxsOwnSwitchEndsAfterTheGrace() {
        var awareness = working()
        awareness.expectRaise(pid: 7, bundle: nil, at: t0)
        let late = t0.addingTimeInterval(WorkspaceAwareness.ownRaiseGrace + 1)
        #expect(takeover(awareness, pid: 7, bundle: nil, at: late, jobRunning: true))
    }

    // MARK: - Reset

    @Test func turningTheSwitchOffForgetsEverything() {
        var awareness = working()
        awareness.setTarget(pid: 3, app: "Pages", isPrivate: false)
        awareness.setTarget(pid: 2, app: "Notas", isPrivate: false)
        awareness.reset()
        #expect(awareness.summary(now: t0) == nil)
        #expect(awareness.targetPID == nil)
        awareness.setTarget(pid: 2, app: "Notas", isPrivate: false)
        #expect(awareness.summary(now: t0) == nil, "the hint from before the reset is gone")
    }

    @Test func aTargetWithNoReadingSaysNothing() {
        var awareness = WorkspaceAwareness()
        awareness.setTarget(pid: 2, app: "Notas", isPrivate: false)
        #expect(awareness.summary(now: t0) == nil)
    }

    @Test func theSwitchIsOffWhileTestsRun() {
        #expect(LiveAwareness.enabled == false)
    }
}
