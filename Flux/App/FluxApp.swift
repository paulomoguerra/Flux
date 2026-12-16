import SwiftUI

struct FluxApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    private let conductor = Conductor.shared

    init() {
        Neon.registerFonts()
    }

    var body: some Scene {
        Window("Flux", id: "console") {
            ThemedConsole(conductor: conductor)
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 980, height: 680)
        .commands {
            CommandGroup(replacing: .newItem) {}
            CommandMenu("Control") {
                Button("Stop") { conductor.stopEverything() }
                    .keyboardShortcut(".", modifiers: .command)
                Toggle("Always On", isOn: Binding(get: { conductor.conversing }, set: { _ in conductor.toggleConversation() }))
                Button("Clear Conversation") { conductor.clearConversation() }
                    .keyboardShortcut("k", modifiers: .command)
                Divider()
                AnswerWithMenu(settings: conductor.settings)
                Toggle("Keep Warm", isOn: conductor.warmBinding)
            }
        }

        Settings {
            SettingsView(conductor: conductor)
        }

        MenuBarExtra {
            MenuBarContent(conductor: conductor)
        } label: {
            Image(systemName: conductor.phase.symbol)
                .accessibilityLabel("Flux: \(conductor.phase.title)")
        }
    }
}

private struct MenuBarContent: View {
    let conductor: Conductor
    @Environment(\.openWindow) private var openWindow
    @Environment(\.openSettings) private var openSettings

    var body: some View {
        Text("Flux: \(conductor.phase.title)")
        Divider()
        Button("Open Flux") {
            openWindow(id: "console")
            NSApp.activate()
        }
        Toggle("Always On", isOn: Binding(get: { conductor.conversing }, set: { _ in conductor.toggleConversation() }))
        Button("Stop") { conductor.stopEverything() }
            .disabled(!conductor.phase.isBusy)
        AnswerWithMenu(settings: conductor.settings)
        Toggle("Keep Warm", isOn: conductor.warmBinding)
        Divider()
        Button("Settings…") {
            openSettings()
            NSApp.activate()
        }
        Button("Quit Flux") { NSApp.terminate(nil) }
            .keyboardShortcut("q")
    }
}

struct AnswerWithMenu: View {
    @Bindable var settings: AppSettings

    var body: some View {
        Menu("Claude Code") {
            ForEach(ClaudeModel.allCases, id: \.self) { model in
                Button { settings.claudeModel = model; settings.select(.claudeCode) } label: {
                    label(model.title, selected: settings.primaryProvider == .claudeCode && settings.claudeModel == model)
                }
            }
        }
        Menu("Codex") {
            ForEach(CodexModel.allCases, id: \.self) { model in
                Button { settings.codexModel = model; settings.select(.codex) } label: {
                    label(model.title, selected: settings.primaryProvider == .codex && settings.codexModel == model)
                }
            }
        }
        if settings.cloudFirst {
            Picker(settings.spokenLanguage == .portuguese ? "Raciocínio" : "Reasoning", selection: $settings.modelEffort) {
                ForEach(ModelEffort.allCases, id: \.self) { Text($0.title).tag($0) }
            }
        }
        Button { settings.select(.local) } label: {
            label(settings.fastModelName, selected: settings.primaryProvider == .local)
        }
    }

    @ViewBuilder private func label(_ title: String, selected: Bool) -> some View {
        if selected { Label(title, systemImage: "checkmark") } else { Text(title) }
    }
}
