import AppKit
import SwiftUI

/// Rings, arrows and labels over whatever is on screen, to show a place instead of touching it.
/// The look is docs/mockups/desenhos.html, approved on 15/12/2026. The idea of labels that stay out of each other's way
/// comes from OpenSkydive (MIT, see docs/CREDITS.md).
struct Mark: Equatable {
    /// In screen points with the origin at the top left, as cua-driver gives them.
    var frame: CGRect
    var label: String
}

@MainActor
final class Drawing {
    static let shared = Drawing()
    private var panel: NSPanel?
    private var fading: Task<Void, Never>?
    private(set) var marks: [Mark] = []
    /// The control pressed for the order under way, from the top left, and when.
    var touched: (frame: CGRect, at: Date)?

    /// What an answer given now is about: the places being shown, or the control pressed a moment ago.
    var subject: CGRect? {
        // Room for the label under a ring, or over it at the bottom of the screen.
        if let first = marks.first { return marks.dropFirst().reduce(first.frame) { $0.union($1.frame) }.insetBy(dx: -5, dy: -46) }
        return touched.flatMap { Date().timeIntervalSince($0.at) < 10 ? $0.frame : nil }
    }

    /// Shows these in order, joined by arrows when there are several. They leave by themselves.
    /// False when the place is on no screen, so nobody is told to look at nothing.
    @discardableResult
    func show(_ marks: [Mark], for seconds: Double = 8) -> Bool {
        clear()
        guard let first = marks.first, let screen = Self.screen(holding: first.frame) else { return false }
        let marks = marks.filter { Self.screen(holding: $0.frame) == screen }
        self.marks = marks
        let window = NSPanel(contentRect: screen.frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = false
        // Nothing here can be clicked: the pointer reaches what is underneath.
        window.ignoresMouseEvents = true
        window.hidesOnDeactivate = false
        window.level = .floating
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle, .stationary]
        let origin = Self.topLeft(of: screen)
        let local = marks.map { mark in
            var moved = mark
            moved.frame = mark.frame.offsetBy(dx: -origin.x, dy: -origin.y)
            return moved
        }
        window.contentView = NSHostingView(rootView: MarkLayer(marks: local, size: screen.frame.size))
        window.setFrame(screen.frame, display: true)
        window.orderFrontRegardless()
        panel = window
        fading = Task { [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            if !Task.isCancelled { self?.clear() }
        }
        return true
    }

    func clear() {
        fading?.cancel()
        fading = nil
        panel?.orderOut(nil)
        panel = nil
        marks = []
    }

    static func topLeft(of screen: NSScreen) -> CGPoint {
        CGPoint(x: screen.frame.minX, y: (NSScreen.screens.first?.frame.maxY ?? 0) - screen.frame.maxY)
    }

    static func screen(holding frame: CGRect) -> NSScreen? {
        let middle = CGPoint(x: frame.midX, y: frame.midY)
        return NSScreen.screens.first { CGRect(origin: topLeft(of: $0), size: $0.frame.size).contains(middle) }
    }
}

struct MarkLayer: View {
    let marks: [Mark]
    let size: CGSize
    @State private var drawn: Bool
    @Environment(\.accessibilityReduceMotion) private var still

    /// `finished` skips the drawing-in, for a still picture.
    init(marks: [Mark], size: CGSize, finished: Bool = false) {
        self.marks = marks
        self.size = size
        _drawn = State(initialValue: finished)
    }

    private static let gap: CGFloat = 5

    var body: some View {
        ZStack(alignment: .topLeading) {
            ForEach(marks.indices, id: \.self) { index in
                let ring = Self.ring(marks[index].frame)
                let color = Ink.lilac
                RoundedRectangle(cornerRadius: 10).fill(color.opacity(drawn ? 0.14 : 0))
                    .frame(width: ring.width, height: ring.height).offset(x: ring.minX, y: ring.minY)
                line(RoundedRectangle(cornerRadius: 10).path(in: ring), color)
            }
            ForEach(marks.indices.dropLast(), id: \.self) { index in
                line(Self.arrow(from: Self.ring(marks[index].frame), to: Self.ring(marks[index + 1].frame)), Ink.lilac)
            }
            ForEach(marks.indices, id: \.self) { index in
                tag(index).modifier(Placed(ring: Self.ring(marks[index].frame), size: size))
                    .opacity(drawn ? 1 : 0)
                    .animation(still ? nil : .easeOut(duration: 0.25).delay(0.3), value: drawn)
            }
        }
        .frame(width: size.width, height: size.height, alignment: .topLeading)
        .environment(\.colorScheme, .dark)
        .onAppear { withAnimation(still ? nil : .easeOut(duration: 0.45)) { drawn = true } }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(marks.map(\.label).joined(separator: ", "))
    }

    /// The dark edge keeps the line visible on light and dark windows alike.
    private func line(_ path: Path, _ color: Color) -> some View {
        ZStack {
            path.trim(from: 0, to: drawn ? 1 : 0).stroke(Ink.night, style: StrokeStyle(lineWidth: 6, lineCap: .round, lineJoin: .round))
            path.trim(from: 0, to: drawn ? 1 : 0).stroke(color, style: StrokeStyle(lineWidth: 3, lineCap: .round, lineJoin: .round))
        }
    }

    private func tag(_ index: Int) -> some View {
        let mark = marks[index]
        return HStack(spacing: 7) {
            Text(marks.count > 1 ? "\(index + 1)" : "●")
                .foregroundStyle(Ink.lilac)
            Text(mark.label).lineLimit(1)
        }
        .font(.system(size: 13, weight: .semibold))
        .foregroundStyle(.white)
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(Ink.night, in: .rect(cornerRadius: 11))
        .overlay { RoundedRectangle(cornerRadius: 11).strokeBorder(.white.opacity(0.17)) }
        .frame(maxWidth: 260)
        .fixedSize()
    }

    static func ring(_ frame: CGRect) -> CGRect { frame.insetBy(dx: -gap, dy: -gap) }

    /// Leaves the side that faces the next ring and ends just before it, with a head of two short strokes.
    static func arrow(from a: CGRect, to b: CGRect) -> Path {
        let sideways = abs(b.midX - a.midX) >= abs(b.midY - a.midY)
        let start, end, bend: CGPoint, ahead: CGVector
        if sideways {
            let right = b.midX >= a.midX
            start = CGPoint(x: right ? a.maxX : a.minX, y: a.midY)
            end = CGPoint(x: right ? b.minX - 4 : b.maxX + 4, y: b.midY)
            ahead = CGVector(dx: right ? 1 : -1, dy: 0)
            bend = CGPoint(x: (start.x + end.x) / 2, y: 0)
        } else {
            let down = b.midY >= a.midY
            start = CGPoint(x: a.midX, y: down ? a.maxY : a.minY)
            end = CGPoint(x: b.midX, y: down ? b.minY - 4 : b.maxY + 4)
            ahead = CGVector(dx: 0, dy: down ? 1 : -1)
            bend = CGPoint(x: 0, y: (start.y + end.y) / 2)
        }
        var path = Path()
        path.move(to: start)
        path.addCurve(to: end, control1: sideways ? CGPoint(x: bend.x, y: start.y) : CGPoint(x: start.x, y: bend.y),
                      control2: sideways ? CGPoint(x: bend.x, y: end.y) : CGPoint(x: end.x, y: bend.y))
        for side: CGFloat in [-1, 1] {
            path.move(to: end)
            path.addLine(to: CGPoint(x: end.x - ahead.dx * 8 + side * ahead.dy * 6, y: end.y - ahead.dy * 8 + side * ahead.dx * 6))
        }
        return path
    }
}

/// Puts a label under its ring, or above it when there is no room, and keeps it on the screen.
private struct Placed: ViewModifier {
    let ring: CGRect
    let size: CGSize
    @State private var label = CGSize.zero

    func body(content: Content) -> some View {
        let below = ring.maxY + 9 + label.height < size.height - 8
        let x = min(max(8, ring.midX - label.width / 2), size.width - label.width - 8)
        content
            .onGeometryChange(for: CGSize.self) { $0.size } action: { label = $0 }
            .offset(x: x, y: below ? ring.maxY + 9 : ring.minY - 9 - label.height)
    }
}
