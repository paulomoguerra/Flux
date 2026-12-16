import SwiftUI

/// A family of loops with a rotating elliptical cross section. The folds where
/// neighbouring strands converge are brighter, like light catching pleated silk.
struct FluxCore: View {
    let conductor: Conductor
    var compact = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let phase = conductor.phase
        let audio = phase == .listening || phase == .speaking
        let level = audio ? Double(phase == .listening ? conductor.micLevel : conductor.voiceLevel) : 0
        let still = reduceMotion || !phase.isBusy || phase.question != nil
        TimelineView(.animation(minimumInterval: 1 / 24, paused: still)) { tick in
            let time = still ? 0 : tick.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 24) * .pi / 12
            Canvas { context, size in
                Silk.draw(in: &context, size: size, time: time, level: reduceMotion ? 0 : level, moving: !still,
                          compact: compact, approval: phase.question != nil)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityAddTraits(.isImage)
        .accessibilityLabel(audio ? (phase == .listening ? "Microphone level" : "Voice level") : "Flux")
        .accessibilityValue(audio ? level.formatted(.percent.precision(.fractionLength(0))) : phase.title)
    }
}

enum Silk {
    static func draw(in context: inout GraphicsContext, size: CGSize, time: Double,
                     level: Double, moving: Bool, compact: Bool, approval: Bool) {
        // Reserve space for the full projected depth as the loop turns towards an edge.
        let scale = min(size.width, size.height) * (moving ? 0.916 - 0.105 * level : 1)
        context.translateBy(x: size.width / 2, y: size.height / 2)
        context.scaleBy(x: scale, y: scale)
        let colors = (approval
            ? [0xFFF4CF, 0xFFAC60, 0xFF7676, 0xFFC08B]
            : [0xFFE6BB, 0xFF8A87, 0xEA87E4, 0xA383FF, 0x79C8FF])
            .map { Color(rgb: $0) }
        let silk = GraphicsContext.Shading.linearGradient(Gradient(colors: colors),
            startPoint: CGPoint(x: -0.25, y: -0.35), endPoint: CGPoint(x: 0.28, y: 0.35))
        let count = compact ? 18 : 76
        let samples = compact ? 76 : 168
        let spin = 3 * time
        let amplitude = 0.038 + level * 0.072
        let twist = 0.83 + 0.34 * sin(5 * time)
        var paths = Array(repeating: Path(), count: count)
        let angles = (0..<count).map { Double($0) * 2 * .pi / Double(count) }
        let cosines = angles.map(cos)
        let sines = angles.map(sin)
        for i in 0..<samples {
            let a = Double(i) * 2 * .pi / Double(samples)
            let radius = 0.326 + amplitude * sin(3 * a + spin + 0.35) + 0.015 * cos(2 * a - spin)
            let t = 2 * a + twist + 0.46 * sin(3 * a + 2 * time) + 2 * time
            let c = cos(t), s = sin(t)
            let dx = cos(a), dy = sin(a)
            for j in 0..<count {
                let width = cosines[j] * 0.117
                let depth = sines[j] * 0.048
                let r = radius + width * c - depth * s
                let z = width * s + depth * c
                let p = CGPoint(x: r * dx + z * 0.32, y: r * dy - z * 0.68)
                if i == 0 { paths[j].move(to: p) } else { paths[j].addLine(to: p) }
            }
        }
        for j in 0..<count {
            paths[j].closeSubpath()
            context.opacity = compact ? 0.84 : 0.38 + 0.32 * (cosines[j] + 1) / 2
            context.stroke(paths[j], with: silk, lineWidth: compact ? 0.016 : 0.0031)
        }
    }
}
