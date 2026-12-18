import AppKit
import Observation

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private let conductor = Conductor.shared
    private lazy var pill = SessionPillController(conductor: conductor)
    private lazy var reply = FloatingTextController(conductor: conductor)
    private var registered: (shortcut: TalkShortcut, paused: Bool, escape: Bool, session: Bool)?

    func applicationDidFinishLaunching(_ notification: Notification) {
        // The XCTest host launches the app too. It starts nothing: no pill, no observers, no models, and no files outside its own profile.
        guard !Paths.isUnderTest else { return }
        #if DEBUG
        if Toolbox.hidesItself {
            // A pinned test copy stays out of sight, so nobody takes it for the real Flux.
            NSApp.setActivationPolicy(.accessory)
            DispatchQueue.main.async { NSApp.windows.filter { $0.styleMask.contains(.titled) }.forEach { $0.orderOut(nil) } }
        }
        #endif
        conductor.start()
        registerHotkeys()
        observeCodex()
        observe()
        pill.update()
        reply.start()
        #if DEBUG
        replayLaunchCommands()
        #endif
        for name in [NSApplication.didBecomeActiveNotification, NSApplication.didResignActiveNotification,
                     NSWindow.didBecomeKeyNotification, NSWindow.didResignKeyNotification,
                     NSWindow.didMiniaturizeNotification, NSWindow.willCloseNotification] {
            NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in
                    self?.pill.update()
                    self?.reply.update()
                    if name == NSApplication.didBecomeActiveNotification { InputWatch.shared.refresh() }
                }
            }
        }
    }

    #if DEBUG
    /// Debug builds only. `--say "text"` on the command line sends commands after launch, a few seconds apart,
    /// so the whole app can be exercised without a microphone. `--converse` starts a hands-free conversation.
    private func replayLaunchCommands() {
        let arguments = CommandLine.arguments
        // A test reads this output from a file; a line held back would be lost when it ends.
        setlinebuf(stdout)
        if arguments.contains("--converse") {
            Task {
                try? await Task.sleep(for: .seconds(2))
                conductor.startConversation()
            }
        }
        // `--hold 3,4.5`: holds the talk key that many seconds for each file in FLUX_MIC_FILES.
        if let at = arguments.firstIndex(of: "--hold"), at + 1 < arguments.count {
            let lengths = arguments[at + 1].split(separator: ",").compactMap { Double($0) }
            Task {
                try? await Task.sleep(for: .seconds(2.5))
                for length in lengths {
                    conductor.talkPressed()
                    try? await Task.sleep(for: .seconds(length))
                    print(String(format: "RELEASED %.3f", Date().timeIntervalSince1970))
                    fflush(stdout)
                    conductor.talkReleased()
                    try? await Task.sleep(for: .seconds(3.5))
                }
            }
        }
        let commands = arguments.indices.filter { arguments[$0] == "--say" && $0 + 1 < arguments.count }.map { arguments[$0 + 1] }
        guard !commands.isEmpty else { return }
        Task {
            for command in commands {
                try? await Task.sleep(for: .seconds(4))
                while conductor.phase.isBusy { try? await Task.sleep(for: .milliseconds(200)) }
                conductor.submit(command)
            }
        }
    }
    #endif

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    func applicationWillTerminate(_ notification: Notification) {
        conductor.stopEverything()
        conductor.releaseModelsForQuit()
        Diagnostics.record(.shutdown, .ok)
        Diagnostics.finish()
    }

    private func observeCodex() {
        withObservationTracking {
            _ = conductor.settings.primaryProvider
            _ = conductor.settings.codexModel
            _ = conductor.settings.claudeModel
            _ = conductor.settings.modelEffort
            _ = conductor.settings.appleData
            _ = conductor.settings.shareContext
            _ = conductor.settings.taskMemory
            _ = conductor.settings.workspacePath
        } onChange: { [weak self] in
            Task { @MainActor in
                self?.conductor.prepareCodex()
                self?.observeCodex()
            }
        }
    }

    /// Re-runs whenever the phase or a setting the HUD or the hot keys depend on changes.
    private func observe() {
        withObservationTracking {
            _ = conductor.phase
            _ = conductor.feedback
            _ = conductor.settings.showHUD
            _ = conductor.settings.persistentPill
            _ = conductor.settings.talkShortcut
            _ = conductor.settings.recordingShortcut
            _ = conductor.conversing
            _ = conductor.watching
        } onChange: { [weak self] in
            Task { @MainActor in
                self?.pill.update()
                self?.registerHotkeys()
                self?.observe()
            }
        }
    }

    /// The talk shortcut is a Carbon hot key when it can be one, and goes through the event watcher otherwise.
    private func registerHotkeys() {
        #if DEBUG
        // A pinned test copy must not react to keys meant for the real Flux.
        if Toolbox.onlyApp != nil { return }
        #endif
        let settings = conductor.settings
        let wanted = (shortcut: settings.talkShortcut, paused: settings.recordingShortcut, escape: (conductor.conversing || conductor.watching) && !settings.talkShortcut.isEscape, session: conductor.conversing)
        if let registered, registered == wanted { return }
        registered = wanted

        // Both go first: a key still held by one would be refused to the other, or never reach the shortcut recorder.
        Hotkeys.shared.unregister(id: 1)
        Hotkeys.shared.unregister(id: 2)
        Hotkeys.shared.unregister(id: 3)
        if !wanted.paused, case .keys(let keyCode, let modifiers) = wanted.shortcut {
            Hotkeys.shared.register(
                id: 1, keyCode: keyCode, modifiers: modifiers,
                down: { [weak self] in self?.conductor.talkPressed() },
                up: { [weak self] in self?.conductor.talkReleased() })
        }
        let watch = InputWatch.shared
        if wanted.shortcut.needsInputMonitoring {
            watch.onTalkDown = { [weak self] in self?.conductor.modifierPressed() }
            watch.onTalkUp = { [weak self] in self?.conductor.modifierReleased() }
        } else {
            watch.onTalkDown = { [weak self] in self?.conductor.talkPressed() }
            watch.onTalkUp = { [weak self] in self?.conductor.talkReleased() }
        }
        watch.onTalkCancel = { [weak self] in self?.conductor.talkCancelled() }
        watch.onEscapeTwice = { [weak self] in self?.stop() }
        watch.onHandsOn = { [weak self] in self?.conductor.userTookOver() }
        watch.watchHands = conductor.conversing
        if !wanted.paused, conductor.conversing, wanted.shortcut != .keys(keyCode: HotkeyChoice.type.keyCode, modifiers: HotkeyChoice.type.modifiers) {
            Hotkeys.shared.register(id: 3, keyCode: HotkeyChoice.type.keyCode, modifiers: HotkeyChoice.type.modifiers,
                                    down: { [weak self] in self?.conductor.typing.toggle() })
        }
        watch.configure(shortcut: wanted.paused ? nil : wanted.shortcut, watchEscape: wanted.escape)

        guard !wanted.paused, !wanted.shortcut.replacesStop else { return }
        Hotkeys.shared.register(
            id: 2, keyCode: HotkeyChoice.stop.keyCode, modifiers: HotkeyChoice.stop.modifiers,
            down: { [weak self] in self?.stop() })
    }

    private func stop() {
        reply.dismiss()
        conductor.stopEverything()
    }
}
