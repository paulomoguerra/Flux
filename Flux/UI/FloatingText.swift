import AppKit
import SwiftUI

/// What Flux answers, written near the pointer instead of inside the pill. It goes along with the pointer, settles as soon
/// as the pointer rests, and leaves by itself.
struct FloatingReply: Equatable {
    let text: String
    /// Nil while it is still being written.
    var entry: UUID?
    var writing: Bool { entry == nil }

    /// Failures and what the user asked to be told about stay on the pill until they are seen.
    static func floats(_ entry: TranscriptEntry) -> Bool { entry.kind == .flux && !entry.stays }

    static func current(phase: Phase, stream: String, feedback: TranscriptEntry?) -> Self? {
        guard phase.question == nil else { return nil }
        let feedback = feedback.flatMap { floats($0) ? $0 : nil }
        if !stream.isEmpty { return .init(text: stream, entry: feedback?.text == stream ? feedback?.id : nil) }
        switch phase {
        case .idle, .listening, .speaking: break
        default: return nil
        }
        return feedback.map { .init(text: $0.text, entry: $0.id) }
    }

    /// Counted from the last word.
    var readingTime: Double { min(45, max(4.5, Double(text.count) * 0.075)) }

    /// The same answer, longer or finished, stays where it is. Another one starts at the pointer again.
    func continues(_ before: Self) -> Bool { before.writing || before.entry == entry }
}

/// Where the text goes. Everything is in points from the top left, as cua-driver gives them.
struct FloatingPlace: Equatable {
    enum Anchor: Equatable { case pointer(CGPoint), subject(CGRect) }

    static let width: CGFloat = 330
    private static let margin: CGFloat = 12
    private static let rest = 0.45

    private(set) var anchor: Anchor
    private(set) var following: Bool
    private var pointer: CGPoint
    private var movedAt = -Double.infinity

    init(pointer: CGPoint, subject: CGRect?) {
        self.pointer = pointer
        anchor = subject.map { .subject($0) } ?? .pointer(pointer)
        following = subject == nil
    }

    /// Goes with the pointer until it rests. After that it stays, so it can be read, unless the pointer comes onto the text:
    /// then it makes room and settles again.
    mutating func pointerAt(_ point: CGPoint, now: Double, text: CGRect) {
        let moved = hypot(point.x - pointer.x, point.y - pointer.y) > 2
        if moved { pointer = point; movedAt = now }
        if !following, moved, text.insetBy(dx: -6, dy: -6).contains(point) { following = true }
        guard following else { return }
        anchor = .pointer(pointer)
        if now - movedAt >= Self.rest { following = false }
    }

    /// `room` is kept free from the first word on, so a text that grows does not change sides.
    func origin(size: CGSize, room: CGSize, in screen: CGRect, avoiding pill: CGRect?) -> CGPoint {
        let space = CGSize(width: max(size.width, room.width), height: max(size.height, room.height))
        let area = screen.insetBy(dx: Self.margin, dy: Self.margin)
        let spots: [CGPoint] = switch anchor {
        case .pointer(let point):
            [point.y + 20, point.y - 16 - space.height].flatMap { y in
                [point.x + 22, point.x - 18 - space.width].map { CGPoint(x: $0, y: y) }
            }
        case .subject(let frame):
            // Inside the far edge of something wide, and from the near edge of a button.
            [frame.maxY + 10, frame.minY - 12 - space.height].map {
                CGPoint(x: frame.width > space.width + 28 ? frame.maxX - space.width - 14 : frame.minX, y: $0)
            }
        }
        func inside(_ spot: CGPoint) -> CGPoint {
            CGPoint(x: max(area.minX, min(area.maxX - space.width, spot.x)), y: max(area.minY, min(area.maxY - space.height, spot.y)))
        }
        func clear(_ spot: CGPoint) -> Bool { pill?.insetBy(dx: -8, dy: -8).intersects(CGRect(origin: spot, size: space)) != true }
        let fitting = spots.first { spot in
            // Beside a narrow button the text may have to slide sideways; only its height has to fit.
            if case .subject = anchor { return inside(spot).y == spot.y && clear(inside(spot)) }
            return inside(spot) == spot && clear(spot)
        }
        if let spot = fitting ?? spots.first(where: { clear(inside($0)) }) { return inside(spot) }
        // The pointer is on the pill itself: under it, or over it at the bottom of the screen.
        guard let pill else { return inside(spots[0]) }
        let under = inside(CGPoint(x: spots[0].x, y: pill.maxY + 10))
        return clear(under) ? under : inside(CGPoint(x: spots[0].x, y: pill.minY - 10 - space.height))
    }
}

@MainActor
final class FloatingTextController {
    private let conductor: Conductor
    private var panel: NSPanel?
    private var shown: FloatingReply?
    /// Read, or put away by a new request. The same entry does not come back.
    private var done: FloatingReply?
    private var place: FloatingPlace?
    private var room = CGSize.zero
    private var size = CGSize.zero
    private var corner = CGPoint.zero
    private var loop: Task<Void, Never>?
    private var leaving: (soon: Bool, task: Task<Void, Never>)?

    init(conductor: Conductor) { self.conductor = conductor }

    /// Its own observation: the words arrive many times a second, and the hot keys need not hear about them.
    func start() {
        withObservationTracking { update() } onChange: { [weak self] in
            Task { @MainActor in self?.start() }
        }
    }

    func update() {
        #if DEBUG
        if Toolbox.hidesItself { return }
        #endif
        let settings = conductor.settings
        let current = FloatingReply.current(phase: conductor.phase, stream: conductor.liveReply, feedback: conductor.feedback)
        let mayShow = !settings.expandedPill && (settings.showHUD || conductor.conversing)
        // The main window shows the conversation itself.
        let reading = NSApp.isActive && SessionPillController.console?.isKeyWindow == true
        guard mayShow, !reading else {
            // Read somewhere else, so it does not turn up here later.
            if current?.writing == false { done = current }
            return leave(soon: true)
        }
        guard let reply = current, reply != done else { return leave(soon: true) }
        show(reply)
    }

    func dismiss() {
        done = conductor.feedback.map { .init(text: $0.text, entry: $0.id) } ?? shown
        hide()
    }

    private func show(_ reply: FloatingReply) {
        guard reply != shown else {
            // Still the same. It was about to leave only because of a moment between two states.
            if leaving?.soon == true { leave(soon: false) }
            return
        }
        stay()
        let starts = panel == nil || shown.map { !reply.continues($0) } ?? true
        shown = reply
        if starts {
            place = FloatingPlace(pointer: Self.pointer, subject: Drawing.shared.subject)
            room = reply.writing ? CGSize(width: FloatingPlace.width, height: 84) : .zero
        }
        let panel = panel ?? makePanel()
        let height = (screen?.visibleFrame.height ?? 800) * 0.6
        let view = FloatingText(text: reply.text, writing: reply.writing, neon: conductor.settings.look == .neon, height: height)
        if let content = panel.contentView as? NSHostingView<FloatingText> { content.rootView = view }
        else {
            let content = NSHostingView(rootView: view)
            content.sizingOptions = [.intrinsicContentSize]
            panel.contentView = content
        }
        panel.contentView?.layoutSubtreeIfNeeded()
        size = panel.contentView?.fittingSize ?? .zero
        if self.panel == nil {
            self.panel = panel
            corner = goal ?? corner
            move()
            panel.alphaValue = 0
            panel.orderFrontRegardless()
            NSAnimationContext.runAnimationGroup { $0.duration = 0.22; panel.animator().alphaValue = 1 }
            run()
        } else { move() }
        leave(soon: false)
    }

    private func stay() {
        leaving?.task.cancel()
        leaving = nil
    }

    /// After the time it takes to read, or right away when there is nothing left to show.
    private func leave(soon: Bool) {
        guard let shown, !soon || leaving?.soon != true else { return }
        stay()
        guard soon || !shown.writing else { return }
        let seconds = soon ? 0.25 : shown.readingTime
        leaving = (soon, Task { [weak self] in
            do {
                try await Task.sleep(for: .seconds(seconds))
                while self?.conductor.phase == .speaking { try await Task.sleep(for: .milliseconds(300)) }
            } catch { return }
            guard let self else { return }
            done = self.shown
            hide()
        })
    }

    private func hide() {
        stay()
        loop?.cancel()
        loop = nil
        shown = nil
        place = nil
        guard let panel else { return }
        self.panel = nil
        NSAnimationContext.runAnimationGroup({ $0.duration = 0.22; panel.animator().alphaValue = 0 }, completionHandler: {
            MainActor.assumeIsolated { panel.orderOut(nil) }
        })
    }

    // MARK: - Moving

    private static var top: CGFloat { NSScreen.screens.first?.frame.maxY ?? 0 }
    private static var pointer: CGPoint { CGPoint(x: NSEvent.mouseLocation.x, y: top - NSEvent.mouseLocation.y) }

    private var screen: NSScreen? {
        let frame: CGRect = switch place?.anchor {
        case .subject(let frame): frame
        case .pointer(let point): CGRect(origin: point, size: .zero)
        case nil: CGRect(origin: Self.pointer, size: .zero)
        }
        return Drawing.screen(holding: frame) ?? NSScreen.main
    }

    private var goal: CGPoint? {
        guard let place, let visible = screen?.visibleFrame else { return nil }
        let area = CGRect(x: visible.minX, y: Self.top - visible.maxY, width: visible.width, height: visible.height)
        let pill = SessionPillController.frame.map { CGRect(x: $0.minX, y: Self.top - $0.maxY, width: $0.width, height: $0.height) }
        return place.origin(size: size, room: room, in: area, avoiding: pill)
    }

    private func move() {
        panel?.setFrame(CGRect(x: corner.x.rounded(), y: (Self.top - corner.y - size.height).rounded(), width: size.width, height: size.height), display: true)
    }

    /// Follows the pointer only while the text is on screen. No event tap and no permission: the position is simply asked for.
    private func run() {
        loop = Task { [weak self] in
            var last = ProcessInfo.processInfo.systemUptime
            while !Task.isCancelled {
                guard let self else { return }
                let now = ProcessInfo.processInfo.systemUptime
                place?.pointerAt(Self.pointer, now: now, text: CGRect(origin: corner, size: size))
                var still = true
                if let goal, hypot(goal.x - corner.x, goal.y - corner.y) > 0.5 {
                    // 16% of the way at 60 frames a second, whatever the real pace.
                    let part = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? 1 : 1 - pow(0.84, (now - last) * 60)
                    corner = CGPoint(x: corner.x + (goal.x - corner.x) * part, y: corner.y + (goal.y - corner.y) * part)
                    move()
                    still = false
                }
                last = now
                try? await Task.sleep(for: .milliseconds(still && place?.following != true ? 80 : 16))
                if still { last = ProcessInfo.processInfo.systemUptime - 1 / 60 }
            }
        }
    }

    private func makePanel() -> NSPanel {
        let panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.title = "Flux"
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        // The pointer reaches what is underneath.
        panel.ignoresMouseEvents = true
        panel.hidesOnDeactivate = false
        panel.level = .statusBar
        panel.animationBehavior = .none
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle, .stationary]
        return panel
    }
}

struct FloatingText: View {
    let text: String
    let writing: Bool
    var neon = false
    /// A very long answer ends in "…"; the arrow on the pill opens all of it.
    var height: CGFloat = 500

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: neon ? 8 : 15, style: .continuous)
        Fitted(limit: CGSize(width: FloatingPlace.width - 28, height: height - 24)) {
            Text("\(text)\(Text(writing ? " ●" : "").font(.system(size: 11)).foregroundStyle(neon ? Neon.cyan : Ink.lilac))")
                .font(.system(size: 15, weight: .medium))
                .lineSpacing(3)
                .foregroundStyle(.white)
        }
        .padding(.horizontal, 14).padding(.vertical, 12)
        .background(neon ? Neon.panel : Ink.night, in: shape)
        .overlay { shape.strokeBorder(neon ? Neon.cyan.opacity(0.42) : .white.opacity(0.18)) }
        .environment(\.colorScheme, .dark)
    }

    /// As narrow as the words, up to the limit.
    private struct Fitted: Layout {
        let limit: CGSize
        func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
            subviews.first?.sizeThatFits(ProposedViewSize(limit)) ?? .zero
        }
        func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
            subviews.first?.place(at: bounds.origin, proposal: ProposedViewSize(width: limit.width, height: limit.height))
        }
    }
}
