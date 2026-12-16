import SwiftUI

/// The signature element: a ring of light with three beams meeting at the centre.
/// It listens (ticks follow the microphone), thinks (pulses run down the beams), speaks (ticks follow the voice).
struct NeonCore: View {
    let phase: Phase
    let level: Float
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 60, paused: reduceMotion)) { timeline in
            Canvas { context, size in
                let time = reduceMotion ? 0 : timeline.date.timeIntervalSinceReferenceDate
                draw(in: &context, size: size, time: time)
            }
        }
        .aspectRatio(1, contentMode: .fit)
        .accessibilityElement()
        .accessibilityLabel("Flux status: \(phase.label.capitalized)")
    }

    private var tint: Color { Neon.color(for: phase) }

    private var energy: Double {
        switch phase {
        case .idle: 0.28
        case .listening, .speaking: 0.55 + Double(level) * 0.45
        case .transcribing: 0.6
        case .thinking, .delegating: 0.8
        case .acting: 0.9
        case .confirming: 1
        }
    }

    private var spin: Double {
        switch phase {
        case .idle: 0.06
        case .listening, .speaking: 0.16
        case .transcribing: 0.5
        case .thinking: 0.42
        case .delegating: 0.22
        case .acting: 0.7
        case .confirming: 0.1
        }
    }

    private func draw(in context: inout GraphicsContext, size: CGSize, time: Double) {
        let center = CGPoint(x: size.width / 2, y: size.height / 2)
        let radius = min(size.width, size.height) / 2 * 0.92
        let blink = isConfirming ? (sin(time * 6) > 0 ? 1.0 : 0.35) : 1.0
        let strength = energy * blink

        context.drawLayer { layer in
            layer.addFilter(.blur(radius: radius * 0.07))
            strokeStructure(in: &layer, center: center, radius: radius, time: time, opacity: strength * 0.9, glow: true)
        }
        strokeStructure(in: &context, center: center, radius: radius, time: time, opacity: min(1, strength + 0.25), glow: false)
    }

    private var isConfirming: Bool {
        if case .confirming = phase { return true }
        return false
    }

    private func strokeStructure(in context: inout GraphicsContext, center: CGPoint, radius: CGFloat, time: Double, opacity: Double, glow: Bool) {
        let color = tint.opacity(opacity)
        let thin = max(1, radius * 0.012)

        // Outer ring.
        context.stroke(circle(center, radius), with: .color(color), lineWidth: thin * (glow ? 2.4 : 1.4))

        // Three rotating arc segments.
        let rotation = time * spin * 2 * .pi
        for index in 0..<3 {
            let start = rotation + Double(index) * 2 * .pi / 3
            var arc = Path()
            arc.addArc(center: center, radius: radius * 0.87, startAngle: .radians(start), endAngle: .radians(start + 1.25), clockwise: false)
            context.stroke(arc, with: .color(color), style: StrokeStyle(lineWidth: thin * (glow ? 5 : 3.2), lineCap: .butt))
        }

        // Tick ring: a radial meter for the voice going in or out.
        let ticks = 72
        let reactive = phase == .listening || phase == .speaking
        for index in 0..<ticks {
            let angle = Double(index) / Double(ticks) * 2 * .pi
            var length = 0.035
            if reactive {
                let wobble = 0.5 + 0.5 * sin(Double(index) * 0.9 + time * 9) * sin(Double(index) * 0.37 - time * 5)
                length += Double(level) * 0.16 * (0.35 + wobble)
            } else if phase == .transcribing {
                length += 0.05 * (0.5 + 0.5 * sin(Double(index) * 0.5 - time * 14))
            }
            let inner = radius * 0.70
            let outer = radius * (0.70 + length)
            var tick = Path()
            tick.move(to: point(center, inner, angle))
            tick.addLine(to: point(center, outer, angle))
            context.stroke(tick, with: .color(color.opacity(index % 6 == 0 ? 1 : 0.55)), lineWidth: thin)
        }

        // Inner ring.
        context.stroke(circle(center, radius * 0.60), with: .color(color.opacity(0.5)), lineWidth: thin)

        // Three beams in a Y, meeting at the core.
        let beamAngles: [Double] = [-150, -30, 90].map { $0 * .pi / 180 }
        let pulsing: Bool = {
            switch phase {
            case .thinking, .acting, .delegating, .transcribing: true
            default: false
            }
        }()
        for (beamIndex, angle) in beamAngles.enumerated() {
            var beam = Path()
            beam.move(to: point(center, radius * 0.58, angle))
            beam.addLine(to: point(center, radius * 0.12, angle))
            context.stroke(beam, with: .color(color.opacity(pulsing ? 0.45 : 0.7)), style: StrokeStyle(lineWidth: thin * (glow ? 4 : 2.2), lineCap: .round))

            guard pulsing else { continue }
            let speed: Double = {
                switch phase {
                case .acting: 2.6
                case .delegating: 0.9
                default: 1.7
                }
            }()
            for pulse in 0..<3 {
                let progress = (time * speed + Double(pulse) / 3 + Double(beamIndex) * 0.11).truncatingRemainder(dividingBy: 1)
                let distance = radius * (0.58 - 0.46 * progress)
                let dot = point(center, distance, angle)
                let dotRadius = radius * (glow ? 0.045 : 0.024)
                context.fill(circle(dot, dotRadius), with: .color(Color.white.opacity(glow ? 0.9 : 1)))
            }
        }

        // Core.
        let breathing = 0.5 + 0.5 * sin(time * 2.2)
        let coreRadius = radius * (0.075 + 0.05 * Double(level) + (phase == .idle ? 0.012 * breathing : 0.02))
        context.fill(circle(center, coreRadius * (glow ? 1.9 : 1)), with: .color(glow ? color : Color.white.opacity(0.92)))
    }

    private func circle(_ center: CGPoint, _ radius: CGFloat) -> Path {
        Path(ellipseIn: CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2))
    }

    private func point(_ center: CGPoint, _ distance: CGFloat, _ angle: Double) -> CGPoint {
        CGPoint(x: center.x + CGFloat(cos(angle)) * distance, y: center.y + CGFloat(sin(angle)) * distance)
    }
}

/// A floor of light lines running to the horizon, drifting toward the viewer while Flux is busy.
struct GridFloor: View {
    var active: Bool
    var color: Color = Neon.cyan
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 30, paused: reduceMotion || !active)) { timeline in
            Canvas { context, size in
                let time = reduceMotion ? 0 : timeline.date.timeIntervalSinceReferenceDate
                let horizon = size.height * 0.08
                let vanish = CGPoint(x: size.width / 2, y: horizon)
                let lineColor = color.opacity(0.34)

                let columns = 16
                for index in 0...columns {
                    let x = (Double(index) / Double(columns) - 0.5) * Double(size.width) * 3.2 + Double(size.width) / 2
                    var line = Path()
                    line.move(to: vanish)
                    line.addLine(to: CGPoint(x: x, y: size.height))
                    context.stroke(line, with: .color(lineColor), lineWidth: 1)
                }

                let rows = 12
                let drift = active ? (time * 0.35).truncatingRemainder(dividingBy: 1) : 0
                for index in 0..<rows {
                    let depth = (Double(index) + drift) / Double(rows)
                    let y = horizon + (size.height - horizon) * pow(depth, 2.4)
                    var line = Path()
                    line.move(to: CGPoint(x: 0, y: y))
                    line.addLine(to: CGPoint(x: size.width, y: y))
                    context.stroke(line, with: .color(lineColor.opacity(0.25 + 0.75 * depth)), lineWidth: 1)
                }
            }
        }
        .mask(LinearGradient(colors: [.clear, .black.opacity(0.9), .black], startPoint: .top, endPoint: .bottom))
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}
