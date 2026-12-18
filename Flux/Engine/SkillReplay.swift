import Foundation

/// One control as the window reader sees it right now.
struct ReplayControl: Equatable {
    let row: Int
    /// The role without its "AX" prefix.
    let role: String
    let label: String
    let enabled: Bool
}

/// What the window looked like when it was read for one step. Every step reads again: nothing from an earlier step is trusted.
struct ReplayReading: Equatable {
    var title: String
    /// The bundle identifier of the app in front, nil when it is not known.
    var front: String?
    var controls: [ReplayControl]
    /// A sheet, dialog or alert is up. Its buttons may not be the ones meant for the window beneath, so nothing is pressed.
    var dialogOpen: Bool
}

/// What pressing a control gave back. `refused` means the ordinary safety path said no; `failed` includes an effect that could not be checked.
enum PressResult: Equatable {
    case done
    case refused(String)
    case failed(String)
}

/// The hands a replay uses. The live one is an isolated toolbox, so the rows and the target of the Conductor's own toolbox never move.
@MainActor protocol ReplayHands: AnyObject {
    /// Brings the app in front. False when it is not running or does not come forward.
    func focus(bundleID: String, app: String) async -> Bool
    /// A fresh reading of the target window. Nil when the window cannot be read, for example because it closed.
    func reading() async -> ReplayReading?
    func press(row: Int) async -> PressResult
}

/// Permission to press one sensitive control. It belongs to one run and one step, and it is only good for a short time.
/// A yes for another run, another step or an old question never counts.
struct ReplayApproval: Equatable {
    static let lifetime: TimeInterval = 60
    let run: UUID
    let index: Int
    let label: String
    let issued: Date
}

enum ReplayOutcome: Equatable {
    case finished(steps: Int)
    /// A sensitive control is next. Nothing was pressed; a yes that matches this approval lets the run go on.
    case waiting(ReplayApproval)
    /// Stopped before index `index`, with the reason to say aloud. Nothing after it ran.
    case stopped(index: Int, reason: String)
}

/// Runs a taught skill step by step, in the call that started it, so cancelling the turn cancels the run. A control is pressed only when
/// exactly one enabled control has the same role and name, the app is in front, the window is not private and no dialog is open.
/// Anything else stops the run, and nothing is guessed.
@MainActor enum SkillReplay {
    static func run(_ steps: [TaughtStep], run: UUID, from start: Int = 0, approval: ReplayApproval? = nil,
                    clock: () -> Date, hands: ReplayHands, isRisky: (String) -> Bool, isPrivate: (String, String) -> Bool,
                    shouldStop: () -> Bool = { false }, pt: Bool, settle: () async -> Void = {}) async -> ReplayOutcome {
        func stopped(_ index: Int, _ reason: String) -> ReplayOutcome { .stopped(index: index, reason: reason) }
        var index = start
        while index < steps.count {
            if Task.isCancelled || shouldStop() {
                return stopped(index, pt ? "Parei a habilidade." : "I stopped the skill.")
            }
            let step = steps[index]
            switch step.kind {
            case .focus:
                guard await hands.focus(bundleID: step.bundleID, app: step.app) else {
                    return stopped(index, pt ? "\(step.app) não está aberto ou não veio para a frente. Abra e diga de novo."
                        : "\(step.app) is not open or did not come forward. Open it and say it again.")
                }
            case .press:
                guard let reading = await hands.reading() else {
                    return stopped(index, pt ? "Não consegui ler a janela de \(step.app). Ela pode ter fechado." : "I could not read the \(step.app) window. It may have closed.")
                }
                guard reading.front == step.bundleID else {
                    return stopped(index, pt ? "\(step.app) não está mais na frente. Parei aqui, sem apertar nada." : "\(step.app) is no longer in front. I stopped here, without pressing anything.")
                }
                guard !reading.dialogOpen else {
                    return stopped(index, pt ? "Há um diálogo aberto em \(step.app). Feche-o e diga de novo." : "A dialog is open in \(step.app). Close it and say it again.")
                }
                guard !isPrivate(step.app, reading.title) else {
                    return stopped(index, pt ? "A janela de \(step.app) agora é privada. Parei aqui, sem apertar nada." : "The \(step.app) window is private now. I stopped here, without pressing anything.")
                }
                if isRisky(step.label), !isApproved(approval, run: run, index: index, clock: clock) {
                    return .waiting(ReplayApproval(run: run, index: index, label: step.label, issued: clock()))
                }
                let wanted = AutomationText.fold(step.label)
                let matches = reading.controls.filter { $0.enabled && $0.role == step.role && AutomationText.fold($0.label) == wanted }
                if matches.isEmpty {
                    return stopped(index, pt ? "Não achei “\(step.label)” em \(step.app) agora. Parei aqui." : "I could not find “\(step.label)” in \(step.app) now. I stopped here.")
                }
                if matches.count > 1 {
                    return stopped(index, pt ? "Há \(matches.count) controles chamados “\(step.label)” em \(step.app); não sei qual apertar. Parei aqui."
                        : "There are \(matches.count) controls named “\(step.label)” in \(step.app); I don't know which to press. I stopped here.")
                }
                switch await hands.press(row: matches[0].row) {
                case .done: break
                case .refused(let why), .failed(let why): return stopped(index, why)
                }
            }
            index += 1
            if index < steps.count { await settle() }
        }
        return .finished(steps: steps.count - start)
    }

    private static func isApproved(_ approval: ReplayApproval?, run: UUID, index: Int, clock: () -> Date) -> Bool {
        guard let approval, approval.run == run, approval.index == index else { return false }
        return clock().timeIntervalSince(approval.issued) < ReplayApproval.lifetime
    }
}
