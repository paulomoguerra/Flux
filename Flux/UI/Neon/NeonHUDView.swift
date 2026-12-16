import SwiftUI

/// A reduced detail indicator for the small floating control.
struct NeonHUDView: View {
    let conductor: Conductor

    var body: some View {
        let phase = conductor.phase
        let color = Neon.color(for: phase)
        let level = phase == .listening ? conductor.micLevel : conductor.voiceLevel
        HStack(spacing: 2) {
            ForEach(0..<5) { index in
                Capsule()
                    .fill(color)
                    .frame(width: 2, height: CGFloat(3 - abs(2 - index)) * (3 + CGFloat(level) * 4))
            }
        }
        .frame(width: 24, height: 24)
        .overlay { Circle().strokeBorder(color.opacity(0.55)) }
        .accessibilityLabel(phase.title)
    }
}
