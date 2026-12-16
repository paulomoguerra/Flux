import SwiftUI

/// The main window in whichever look is chosen in Settings.
struct ThemedConsole: View {
    let conductor: Conductor

    var body: some View {
        Group {
            switch conductor.settings.look {
            case .neon: NeonConsoleView(conductor: conductor)
            case .studio: ConsoleView(conductor: conductor)
            }
        }
        .background(ConsoleWindowReference())
    }
}

/// The status indicator in the floating pill.
struct ThemedHUD: View {
    let conductor: Conductor

    var body: some View {
        switch conductor.settings.look {
        case .neon: NeonHUDView(conductor: conductor)
        case .studio: HUDView(conductor: conductor)
        }
    }
}

/// Tells the floating strip which window is the conversation, in either look.
private struct ConsoleWindowReference: NSViewRepresentable {
    final class Reference: NSView {
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let window { SessionPillController.console = window }
        }
    }
    func makeNSView(context: Context) -> Reference { Reference() }
    func updateNSView(_ nsView: Reference, context: Context) {}
}
