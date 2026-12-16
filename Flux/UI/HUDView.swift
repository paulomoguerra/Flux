import AppKit
import SwiftUI

struct Approval: View {
    let conductor: Conductor
    let question: String
    var compact = false
    @State private var armed = false
    @State private var ready = false
    @AccessibilityFocusState private var reading: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("Approval required", systemImage: "hand.raised.fill")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Ink.amber)
            ViewThatFits(in: .vertical) {
                prompt.fixedSize(horizontal: false, vertical: true)
                ScrollView { prompt }
            }
            .frame(maxHeight: compact ? 92 : 136, alignment: .topLeading)
            .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 12) {
                Button {
                    respond(false)
                } label: {
                    Text("No").frame(maxWidth: .infinity, minHeight: 36)
                }
                .buttonStyle(SurfaceButton(fill: .white, foreground: Ink.night, radius: 9))
                Button {
                    if !armed { armed = true }
                    else if ready { respond(true) }
                } label: {
                    Text(armed ? "Confirm Yes" : "Yes…").frame(maxWidth: .infinity, minHeight: 36)
                }
                .buttonStyle(SurfaceButton(fill: armed ? Ink.amber : .white.opacity(0.12),
                                           foreground: armed ? Ink.night : .white, radius: 9))
                .accessibilityHint(armed ? "Approve this action" : "Requires a second confirmation")
            }
            .font(.system(size: 14, weight: .semibold))
        }
        .padding(compact ? 16 : 20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Ink.night, in: .rect(cornerRadius: 18))
        .overlay { RoundedRectangle(cornerRadius: 18).strokeBorder(Ink.amber, lineWidth: 2) }
        .onAppear { if !compact { reading = true } }
        .task(id: armed) {
            ready = false
            guard armed else { return }
            do {
                // A double-click on Yes must never count as two decisions.
                try await Task.sleep(for: .seconds(max(0.65, NSEvent.doubleClickInterval)))
                ready = true
                try await Task.sleep(for: .seconds(6))
                armed = false
            } catch { return }
        }
    }

    private var prompt: some View {
        Text(question)
            .font(.system(size: compact ? 15 : 17, weight: .medium))
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityFocused($reading)
    }

    private func respond(_ yes: Bool) {
        guard conductor.phase.question == question else { return }
        conductor.answerConfirmation(yes)
    }
}

struct HUDView: View {
    let conductor: Conductor

    var body: some View {
        FluxCore(conductor: conductor, compact: true)
    }
}
