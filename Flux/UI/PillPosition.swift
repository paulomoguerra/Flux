import AppKit
import Observation
import SwiftUI

/// Save the top left relative to the display. Opening the keyboard should not move the grip.
struct PillPosition: Codable, Equatable {
    let display: UInt32
    let horizontal: CGFloat
    let vertical: CGFloat
    /// The gap to the right or bottom edge when the pill was left against it. The pill changes size with its state,
    /// so measuring from the far side keeps it on that edge. Positions saved before this have neither.
    private let trailing: CGFloat?
    private let bottom: CGFloat?
    private static let edge: CGFloat = 24

    init(frame: CGRect, visible: CGRect, display: UInt32) {
        self.display = display
        trailing = visible.maxX - frame.maxX < Self.edge ? max(0, visible.maxX - frame.maxX) : nil
        bottom = frame.minY - visible.minY < Self.edge ? max(0, frame.minY - visible.minY) : nil
        horizontal = Self.fraction(frame.minX - visible.minX, room: visible.width)
        vertical = Self.fraction(visible.maxY - frame.maxY, room: visible.height)
    }

    private static func fraction(_ offset: CGFloat, room: CGFloat) -> CGFloat {
        room > 0 ? min(1, max(0, offset / room)) : 0.5
    }

    func frame(size: CGSize, visible: CGRect) -> CGRect {
        let width = min(size.width, visible.width)
        let height = min(size.height, visible.height)
        let left = trailing.map { visible.maxX - $0 - width } ?? visible.minX + (visible.width * horizontal).rounded()
        let low = bottom.map { visible.minY + $0 } ?? visible.maxY - (visible.height * vertical).rounded() - height
        return CGRect(x: max(visible.minX, min(visible.maxX - width, left)),
                      y: min(visible.maxY - height, max(visible.minY, low)),
                      width: width, height: height)
    }

    static func initial(size: CGSize, visible: CGRect, session: Bool) -> CGRect {
        let frame = CGRect(x: visible.midX - size.width / 2,
                           y: session ? visible.maxY - size.height - 10 : visible.minY + 32,
                           width: size.width, height: size.height)
        return Self(frame: frame, visible: visible, display: 0).frame(size: size, visible: visible)
    }
}

/// Whether the pill is on screen. A session always shows it; everything else follows the two switches in Settings.
enum PillVisibility: Equatable {
    case hidden, shown
    /// Without the resting pill, a reply to a held key stays a few seconds and then leaves.
    case lingering

    static func decide(session: Bool, busy: Bool, persistent: Bool, showHUD: Bool, consoleInFront: Bool,
                       concealed: Bool, freshReply: Bool, notice: Bool = false, teaching: Bool = false) -> Self {
        // A teaching observes the screen, so its indicator shows whatever the main window or the settings say, and cannot be concealed.
        if teaching { return .shown }
        if session { return .shown }
        guard showHUD else { return .hidden }
        if notice, !concealed { return .shown }
        if persistent { return busy || !concealed ? .shown : .hidden }
        guard !consoleInFront else { return .hidden }
        return busy ? .shown : freshReply ? .lingering : .hidden
    }
}

private extension NSScreen {
    var pillDisplayID: UInt32 {
        (deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value ?? 0
    }
}

private final class PillPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

/// The drag surface covers only the indicator and caption. Background panels must accept
/// the very first mouse-down without activating Flux or waiting for a second click.
struct PillGrip: NSViewRepresentable {
    let moved: (Bool) -> Void

    final class Grip: NSView {
        var moved: (Bool) -> Void = { _ in }
        private var start: (origin: CGPoint, pointer: CGPoint)?
        override var mouseDownCanMoveWindow: Bool { false }
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override func resetCursorRects() { addCursorRect(bounds, cursor: .openHand) }

        /// Quartz points are global and increase down. AppKit window origins increase up.
        /// Window-local positions from queued events may refer to an earlier origin.
        private func pointer(_ event: NSEvent) -> CGPoint {
            if let location = event.cgEvent?.location { return location }
            let mouse = NSEvent.mouseLocation
            return CGPoint(x: mouse.x, y: (NSScreen.screens.first?.frame.maxY ?? 0) - mouse.y)
        }

        override func mouseDown(with event: NSEvent) {
            guard let window else { return }
            start = (window.frame.origin, pointer(event))
            moved(true)
        }

        override func mouseDragged(with event: NSEvent) {
            guard let window, let start else { return }
            let point = pointer(event)
            window.setFrameOrigin(CGPoint(x: start.origin.x + point.x - start.pointer.x,
                                          y: start.origin.y + start.pointer.y - point.y))
        }

        override func mouseUp(with event: NSEvent) {
            start = nil
            moved(false)
        }
    }

    func makeNSView(context: Context) -> Grip {
        let view = Grip()
        view.setAccessibilityElement(false)
        view.moved = moved
        return view
    }

    func updateNSView(_ nsView: Grip, context: Context) { nsView.moved = moved }
}

/// One nonactivating window for the resting pill, a held shortcut and an always-on session.
@MainActor
final class SessionPillController: NSObject {
    static weak var console: NSWindow?
    private static weak var pill: NSWindow?
    /// Where the pill is, so a floating answer does not cover it.
    static var frame: CGRect? { pill.flatMap { $0.isVisible ? $0.frame : nil } }
    private var panel: PillPanel? { didSet { Self.pill = panel } }
    private var initialDisplay: UInt32?
    private var dragging = false
    private var deferredSize: CGSize?
    private var showingSession = false
    private var persistent = false
    /// The user put the resting pill away. Talking to Flux again, or switching the setting back on, returns it.
    private var concealed = false
    private var shownNotice: UUID?
    private var dismissal: Task<Void, Never>?
    private let conductor: Conductor

    init(conductor: Conductor) {
        self.conductor = conductor
        super.init()
        NotificationCenter.default.addObserver(self, selector: #selector(displaysChanged),
            name: NSApplication.didChangeScreenParametersNotification, object: nil)
        if !Paths.isUnderTest { observeTeaching() }
    }

    /// The indicator follows Flux's teaching on its own: a teaching that starts shows it, and one that ends removes it.
    private func observeTeaching() {
        guard !Paths.isUnderTest else { return }
        withObservationTracking {
            _ = conductor.automations.isTeaching
            _ = conductor.automations.teachingStepCount
        } onChange: { [weak self] in
            Task { @MainActor in
                self?.update()
                self?.observeTeaching()
            }
        }
    }

    func update() {
        // Under XCTest the pill never touches the app's state: its teaching indicator reads the automations, which would open the real vault.
        guard !Paths.isUnderTest else { return }
        #if DEBUG
        if Toolbox.hidesItself { return }
        #endif
        let session = conductor.conversing
        let busy = conductor.phase.isBusy
        let keeps = conductor.settings.persistentPill
        let notice = conductor.feedback.flatMap { $0.stays ? $0.id : nil }
        if session || busy || keeps != persistent || notice != nil && notice != shownNotice { concealed = false }
        shownNotice = notice
        let moved = session != showingSession || keeps != persistent
        // Read before `showingSession` changes: the pill of a session that just ended does not linger.
        // An answer that floats leaves nothing to read here.
        let freshReply = panel != nil && !showingSession
            && conductor.feedback.map { Date().timeIntervalSince($0.time) < 8 && (conductor.settings.expandedPill || !FloatingReply.floats($0)) } == true
        persistent = keeps
        let visibility = PillVisibility.decide(
            session: session, busy: busy, persistent: keeps, showHUD: conductor.settings.showHUD,
            consoleInFront: NSApp.isActive && Self.console?.isKeyWindow == true,
            concealed: concealed, freshReply: freshReply, notice: notice != nil, teaching: conductor.automations.isTeaching)
        if visibility == .lingering {
            if dismissal == nil {
                dismissal = Task { [weak self] in
                    do { try await Task.sleep(for: .seconds(8)) } catch { return }
                    self?.hide()
                }
            }
            return
        }
        dismissal?.cancel()
        dismissal = nil
        showingSession = session
        guard visibility == .shown else { return hide() }
        if let panel {
            // One window through every state, so starting or ending a session never makes it blink.
            if moved { place(panel, size: panel.frame.size) }
            return
        }
        let window = makePanel()
        panel = window
        place(window, size: window.contentView?.fittingSize ?? window.frame.size)
        window.orderFrontRegardless()
    }

    private func conceal() {
        concealed = true
        hide()
    }

    private func hide() {
        dismissal?.cancel()
        dismissal = nil
        panel?.orderOut(nil)
        panel = nil
        initialDisplay = nil
        dragging = false
        deferredSize = nil
    }

    @objc private func displaysChanged() {
        guard let panel else { return }
        place(panel, size: panel.frame.size)
    }

    private func drag(_ moving: Bool) {
        dragging = moving
        guard !moving, let panel, let screen = panel.screen ?? NSScreen.main else { return }
        conductor.settings.pillPosition = PillPosition(frame: panel.frame, visible: screen.visibleFrame, display: screen.pillDisplayID)
        place(panel, size: deferredSize ?? panel.frame.size)
        deferredSize = nil
    }

    private func place(_ window: NSWindow, size: CGSize) {
        guard window === panel, size.width > 0, size.height > 0 else { return }
        guard !dragging else { deferredSize = size; return }
        let position = conductor.settings.pillPosition
        let screens = NSScreen.screens
        let preferred = position?.display ?? initialDisplay
        guard let screen = screens.first(where: { $0.pillDisplayID == preferred }) ?? NSScreen.main ?? screens.first else { return }
        initialDisplay = screen.pillDisplayID
        let frame = position?.frame(size: size, visible: screen.visibleFrame)
            ?? PillPosition.initial(size: size, visible: screen.visibleFrame, session: showingSession || persistent)
        guard window.frame != frame else { return }
        window.setFrame(frame, display: true)
    }

    private func makePanel() -> PillPanel {
        let panel = PillPanel(contentRect: NSRect(x: 0, y: 0, width: 304, height: 42),
                              styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.title = "Flux"
        panel.isFloatingPanel = true
        panel.level = .statusBar
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = true
        panel.isMovable = true
        panel.hidesOnDeactivate = false
        panel.becomesKeyOnlyIfNeeded = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        let content = NSHostingView(rootView: SessionPill(
            conductor: conductor,
            focusField: { [weak panel] in panel?.makeKey() },
            moved: { [weak self] moving in self?.drag(moving) },
            resetPosition: { [weak self, weak panel] in
                guard let self, let panel else { return }
                self.initialDisplay = panel.screen?.pillDisplayID
                self.conductor.settings.pillPosition = nil
                self.place(panel, size: panel.frame.size)
            },
            dismiss: { [weak self] in self?.conceal() },
            resized: { [weak self, weak panel] size in
                guard let self, let panel else { return }
                self.place(panel, size: size)
            }))
        content.sizingOptions = []
        panel.contentView = content
        return panel
    }
}
