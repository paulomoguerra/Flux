import Foundation
import Testing
@testable import Flux

/// Goal checks on what the Mac shows after an act, from injected probes. Nothing here reads the real clipboard or apps.
@MainActor @Suite struct ActionVerificationTests {
    // MARK: - Copy: the clipboard changed, and holds a picture when one was asked for

    @Test func aCopyIsVerifiedWhenTheClipboardChanged() {
        #expect(ActionVerification.judge(.copied(changeCountBefore: 5, picture: false), ActionProbe(changeCount: 6)) == .verified)
    }

    @Test func aCopyThatLeftTheClipboardAloneIsPending() {
        #expect(ActionVerification.judge(.copied(changeCountBefore: 5, picture: false), ActionProbe(changeCount: 5))
            == .pending("the clipboard did not change"))
    }

    @Test func aPictureCopyIsVerifiedOnlyWithAPictureType() {
        let goal = ActionGoal.copied(changeCountBefore: 5, picture: true)
        #expect(ActionVerification.judge(goal, ActionProbe(changeCount: 6, pictureTypes: ["public.png"])) == .verified)
        #expect(ActionVerification.judge(goal, ActionProbe(changeCount: 6, pictureTypes: ["public.tiff", "public.utf8-plain-text"])) == .verified)
        #expect(ActionVerification.judge(goal, ActionProbe(changeCount: 6, pictureTypes: ["public.utf8-plain-text"]))
            == .refuted("the clipboard holds no picture"))
    }

    @Test func aPictureCopyWhoseTypeCannotBeReadIsUnknownNotVerified() {
        let verdict = ActionVerification.judge(.copied(changeCountBefore: 5, picture: true), ActionProbe(changeCount: 6, pictureTypes: nil))
        guard case .unknown = verdict else { Issue.record("expected unknown, got \(verdict)"); return }
    }

    @Test func anUnreadableClipboardIsUnknownAndNeverVerified() {
        let verdict = ActionVerification.judge(.copied(changeCountBefore: 5, picture: false), ActionProbe(changeCount: nil))
        guard case .unknown = verdict else { Issue.record("expected unknown, got \(verdict)"); return }
    }

    // MARK: - Quit and close: the thing is gone

    @Test func anAppThatIsGoneIsVerified() {
        #expect(ActionVerification.judge(.appGone(pid: 42), ActionProbe(appRunning: false)) == .verified)
    }

    @Test func anAppStillRunningIsPending() {
        #expect(ActionVerification.judge(.appGone(pid: 42), ActionProbe(appRunning: true)) == .pending("the app is still running"))
    }

    @Test func anAppThatCannotBeLookedUpIsUnknown() {
        let verdict = ActionVerification.judge(.appGone(pid: 42), ActionProbe(appRunning: nil))
        guard case .unknown = verdict else { Issue.record("expected unknown, got \(verdict)"); return }
    }

    @Test func aWindowThatIsGoneIsVerifiedAndAnOpenOneIsPending() {
        #expect(ActionVerification.judge(.windowGone(id: 9), ActionProbe(windowOpen: false)) == .verified)
        #expect(ActionVerification.judge(.windowGone(id: 9), ActionProbe(windowOpen: true)) == .pending("the window is still open"))
    }

    // MARK: - Waiting for the Mac to show it

    @Test func settleLooksAgainUntilTheGoalIsSeen() async {
        final class Counter { var looks = 0 }
        let counter = Counter()
        let verdict = await ActionVerification.settle(.appGone(pid: 42), waits: [.zero, .zero, .zero]) {
            counter.looks += 1
            return ActionProbe(appRunning: counter.looks < 3)
        }
        #expect(verdict == .verified)
        #expect(counter.looks == 3)
    }

    @Test func settleReturnsTheLastVerdictWhenTheWaitsRunOut() async {
        final class Counter { var looks = 0 }
        let counter = Counter()
        let verdict = await ActionVerification.settle(.windowGone(id: 9), waits: [.zero]) {
            counter.looks += 1
            return ActionProbe(windowOpen: true)
        }
        #expect(verdict == .pending("the window is still open"))
        #expect(counter.looks == 2, "one look, one wait, one more look")
    }

    @Test func settleStopsAtOnceWhenTheFirstLookVerifies() async {
        final class Counter { var looks = 0 }
        let counter = Counter()
        let verdict = await ActionVerification.settle(.copied(changeCountBefore: 1, picture: false), waits: [.zero, .zero]) {
            counter.looks += 1
            return ActionProbe(changeCount: 2)
        }
        #expect(verdict == .verified)
        #expect(counter.looks == 1)
    }
}
