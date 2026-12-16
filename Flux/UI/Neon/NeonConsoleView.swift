import SwiftUI

/// The Neon main window: the core on the left, the conversation on the right, readouts along the bottom.
struct NeonConsoleView: View {
    @Bindable var conductor: Conductor
    @Environment(\.openSettings) private var openSettings
    @State private var draft = ""
    @FocusState private var inputFocused: Bool

    private var settings: AppSettings { conductor.settings }
    private var phase: Phase { conductor.phase }
    private var level: Float { phase == .listening ? conductor.micLevel : conductor.voiceLevel }

    var body: some View {
        VStack(spacing: 0) {
            header
            HStack(spacing: 16) {
                corePanel
                    .frame(width: 320)
                VStack(spacing: 12) {
                    NeonTranscript(entries: conductor.transcript, talkKey: settings.talkShortcut.title)
                    if case .confirming(let question) = phase {
                        NeonConfirmBar(question: question) { conductor.answerConfirmation($0) }
                    }
                }
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 14)
            readouts
                .padding(.horizontal, 20)
            inputRow
                .padding(.horizontal, 20)
                .padding(.vertical, 14)
        }
        .ignoresSafeArea(.container, edges: .top)
        .frame(minWidth: 880, minHeight: 600)
        .background(Neon.void.ignoresSafeArea())
        .preferredColorScheme(.dark)
    }

    // MARK: - Header

    private var header: some View {
        HStack(spacing: 14) {
            Text("FLUX")
                .font(Neon.display(22, weight: .black))
                .tracking(8)
                .foregroundStyle(Neon.cyan)
                .glow(Neon.cyan, radius: 8)
            NeonPhaseChip(phase: phase)
            Spacer()
            if settings.hasModelsToLoad { Toggle(isOn: Binding(get: { settings.keepWarm }, set: { conductor.setKeepWarm($0) })) {
                VStack(alignment: .trailing, spacing: 2) {
                    PlateLabel(text: "KEEP WARM", color: settings.keepWarm ? Neon.amber : Neon.textDim)
                    Text(warmCaption)
                        .font(Neon.mono(11))
                        .foregroundStyle(Neon.textDim)
                }
            }
            .toggleStyle(NeonToggleStyle(color: Neon.amber))
            .help("Keep the fast brain and the voice models loaded in memory, so Flux answers at once. Off frees the memory after \(settings.coldMinutes) idle minutes.") }

            Button {
                openSettings()
            } label: {
                Image(systemName: "gearshape")
                    .font(.system(size: 14, weight: .semibold))
                    .frame(width: 28, height: 28)
            }
            .buttonStyle(NeonButtonStyle())
            .help("Settings")
            .accessibilityLabel("Settings")
        }
        .padding(.horizontal, 20)
        .padding(.bottom, 12)
        .frame(height: 76, alignment: .bottom)
    }

    private var warmCaption: String {
        if conductor.isWarming { return "loading models…" }
        let bytes = conductor.status.loadedBytes
        if bytes > 0, conductor.status.fastModelLoaded || conductor.status.speechLoaded {
            let size = String(format: "%.1f GB", Double(bytes) / 1_073_741_824)
            return settings.keepWarm ? "\(size) kept in memory" : "\(size) in memory until idle"
        }
        return settings.keepWarm ? "models stay in memory" : "frees memory when idle"
    }

    // MARK: - Core

    private var corePanel: some View {
        VStack(spacing: 0) {
            ZStack {
                GridFloor(active: phase.isBusy, color: Neon.color(for: phase))
                    .frame(height: 150)
                    .frame(maxHeight: .infinity, alignment: .bottom)
                NeonCore(phase: phase, level: level)
                    .frame(width: 236, height: 236)
                    .padding(.top, 12)
                    .frame(maxHeight: .infinity, alignment: .top)
            }
            VStack(spacing: 10) {
                Text(coreHint)
                    .font(Neon.mono(12))
                    .foregroundStyle(Neon.textDim)
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
                    .frame(height: 32)
                HStack(spacing: 10) {
                    Button(conductor.conversing ? "END" : phase == .listening ? "RELEASE" : "TALK") {
                        if conductor.conversing {
                            conductor.endConversation("Always on ended.")
                        } else {
                            phase == .listening ? conductor.talkReleased() : conductor.talkPressed()
                        }
                    }
                    .buttonStyle(NeonButtonStyle(color: Neon.cyan, filled: phase == .listening))
                    .help("Click to start talking, click again to send. Or hold \(settings.talkShortcut.title) anywhere; tap it to turn on always on.")

                    Button("STOP") { conductor.stopEverything() }
                        .buttonStyle(NeonButtonStyle(color: Neon.red))
                        .disabled(!phase.isBusy)
                        .help("Stop talking and acting (\(HotkeyChoice.stop.title))")
                }
            }
            .padding(.bottom, 16)
        }
        .frame(maxHeight: .infinity)
        .neonPanel(Neon.color(for: phase))
    }

    private var coreHint: String {
        switch phase {
        case .idle: conductor.conversing ? "Always on. Say “tchau” to end." : "Hold \(settings.talkShortcut.title) and speak, or tap it for always on"
        case .listening where !conductor.hearing.isEmpty: conductor.hearing
        case .listening: conductor.conversing ? "Listening. Speak when you are ready." : "Listening. Release when you are done."
        case .transcribing: "Decoding your voice"
        case .thinking: "Thinking"
        case .acting(let what): what
        case .delegating(let brain): "\(brain) is working on it"
        case .speaking: "Hold \(settings.talkShortcut.title) to interrupt"
        case .confirming: "Say yes or no"
        }
    }

    // MARK: - Readouts

    private var readouts: some View {
        HStack(spacing: 12) {
            SegmentReadout(caption: settings.firstBrain == .fast ? "FAST BRAIN · FIRST" : "FAST BRAIN", value: brainName, color: Neon.green, digits: 11)
                .onTapGesture { settings.firstBrain = .fast }
                .help("Click to answer first with \(settings.fastModelName)")
            SegmentReadout(caption: "MEMORY", value: memoryText, color: Neon.amber, digits: 11)
            SegmentReadout(caption: "RESPONSE", value: responseText, color: Neon.red, digits: 8)
            SegmentReadout(caption: settings.firstBrain == .onDemand ? "ON-DEMAND · FIRST" : "ON-DEMAND BRAIN", value: settings.onDemand == .local ? "LOCAL" : settings.onDemandName.uppercased(), color: Neon.cyan, digits: 9)
                .onTapGesture { settings.firstBrain = .onDemand }
                .help("Click to answer first with \(settings.onDemandName)")
        }
    }

    private var brainName: String {
        if settings.usesSystemBrain { return "MACOS" }
        let base = settings.fastModel.split(separator: ":").first.map(String.init) ?? settings.fastModel
        let tag = settings.fastModel.split(separator: ":").dropFirst().first?.split(separator: "-").first.map(String.init) ?? ""
        return "\(base) \(tag)"
    }

    private var memoryText: String {
        if !settings.hasModelsToLoad { return SystemBrain.isAvailable ? "IN MACOS" : "NO MODEL" }
        guard settings.usesSystemBrain || conductor.status.ollamaUp else { return "OFFLINE" }
        guard conductor.status.fastModelInstalled else { return "NO MODEL" }
        guard conductor.status.fastModelLoaded || conductor.status.speechLoaded else { return "COLD" }
        let gigabytes = Double(conductor.status.loadedBytes) / 1_073_741_824
        return String(format: "%.1f GB %@", gigabytes, settings.keepWarm ? "WARM" : "USED")
    }

    private var responseText: String {
        guard let seconds = conductor.lastResponseSeconds else { return "--.-- S" }
        return String(format: "%05.2f S", min(seconds, 99.99))
    }

    // MARK: - Input

    private var inputRow: some View {
        HStack(spacing: 10) {
            Text("›")
                .font(Neon.mono(16))
                .foregroundStyle(Neon.cyan)
            ClaudeDictationButton(conductor: conductor, draft: $draft)
            TextField("", text: $draft, prompt: Text("Type a command instead of speaking").foregroundStyle(Neon.textDim))
                .textFieldStyle(.plain)
                .font(Neon.mono(14))
                .foregroundStyle(Neon.text)
                .focused($inputFocused)
                .onSubmit(send)
                .accessibilityLabel("Command")
            Button("SEND", action: send)
                .buttonStyle(NeonButtonStyle())
                .disabled(draft.trimmingCharacters(in: .whitespaces).isEmpty)
                .keyboardShortcut(.defaultAction)
        }
        .padding(.leading, 14)
        .padding(.trailing, 8)
        .frame(height: 44)
        .neonPanel(inputFocused ? Neon.cyan : Neon.line, cut: 9)
    }

    private func send() {
        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        draft = ""
        conductor.submit(text)
    }
}

struct NeonPhaseChip: View {
    let phase: Phase

    var body: some View {
        HStack(spacing: 7) {
            Circle()
                .fill(Neon.color(for: phase))
                .frame(width: 7, height: 7)
                .glow(Neon.color(for: phase), radius: 4)
            PlateLabel(text: phase.label, color: Neon.color(for: phase))
        }
        .padding(.horizontal, 10)
        .frame(height: 24)
        .background(ChamferedRectangle(cut: 6).fill(Neon.color(for: phase).opacity(0.08)))
        .overlay(ChamferedRectangle(cut: 6).strokeBorder(Neon.color(for: phase).opacity(0.5), lineWidth: 1))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Status: \(phase.label.capitalized)")
    }
}

struct NeonConfirmBar: View {
    let question: String
    let answer: (Bool) -> Void

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(Neon.red)
                .accessibilityHidden(true)
            Text(question)
                .font(Neon.mono(13))
                .foregroundStyle(Neon.text)
                .lineLimit(3)
                .frame(maxWidth: .infinity, alignment: .leading)
            NeonDecision(question: question, answer: answer)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .neonPanel(Neon.red, cut: 9, fill: Neon.red.opacity(0.08))
    }
}

/// No, and a Yes that takes two separate presses, so approval can never happen by a slip or a double-click.
struct NeonDecision: View {
    let question: String
    let answer: (Bool) -> Void
    var stacked = false
    @State private var armed = false
    @State private var armedAt = Date.distantPast

    var body: some View {
        let layout = stacked ? AnyLayout(VStackLayout(spacing: 6)) : AnyLayout(HStackLayout(spacing: 10))
        layout {
            // In the floating strip the two buttons are stacked, so they share one width.
            Button {
                answer(false)
            } label: {
                Text("NO").frame(minWidth: stacked ? 112 : nil)
            }
            .buttonStyle(NeonButtonStyle(color: Neon.textDim))
            .keyboardShortcut(.cancelAction)
            Button {
                if !armed {
                    armed = true
                    armedAt = Date()
                } else if Date().timeIntervalSince(armedAt) > 0.45 {
                    answer(true)
                }
            } label: {
                Text(armed ? "CONFIRM YES" : "YES…").frame(minWidth: stacked ? 112 : nil)
            }
            .buttonStyle(NeonButtonStyle(color: Neon.red, filled: armed))
            .help(armed ? "Approve this action" : "Needs a second press to confirm")
        }
        .onChange(of: question) { _, _ in armed = false }
    }
}

struct NeonTranscript: View {
    let entries: [TranscriptEntry]
    let talkKey: String

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                if entries.isEmpty {
                    NeonEmptyTranscript(talkKey: talkKey)
                        .frame(maxWidth: .infinity)
                        .padding(.top, 70)
                } else {
                    LazyVStack(alignment: .leading, spacing: 10) {
                        ForEach(entries) { entry in
                            NeonTranscriptRow(entry: entry).id(entry.id)
                        }
                    }
                    .padding(16)
                }
            }
            .onChange(of: entries.last?.id) { _, last in
                guard let last else { return }
                withAnimation(.easeOut(duration: 0.15)) { proxy.scrollTo(last, anchor: .bottom) }
            }
            .onChange(of: entries.last?.text) { _, _ in
                if let last = entries.last?.id { proxy.scrollTo(last, anchor: .bottom) }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .neonPanel(Neon.line)
    }
}

struct NeonTranscriptRow: View {
    let entry: TranscriptEntry

    private var tag: (text: String, color: Color) {
        switch entry.kind {
        case .user: ("YOU", Neon.cyan)
        case .flux: ("FLUX", Neon.text)
        case .action: ("ACT", Neon.orange)
        case .system: ("SYS", Neon.textDim)
        case .alert: ("ASK", Neon.red)
        }
    }

    private var bodyColor: Color {
        switch entry.kind {
        case .user: Neon.cyan
        case .flux: Neon.text
        case .action: Neon.orange.opacity(0.9)
        case .system: Neon.textDim
        case .alert: Neon.red
        }
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            PlateLabel(text: tag.text, color: tag.color.opacity(0.85))
                .frame(width: 40, alignment: .leading)
            Text(entry.text)
                .font(Neon.mono(entry.kind == .action || entry.kind == .system ? 12.5 : 14))
                .foregroundStyle(bodyColor)
                .textSelection(.enabled)
                .lineSpacing(3)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        // Read as one item, speaker first: "You: open the calculator".
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(spokenTag): \(entry.text)")
    }

    private var spokenTag: String {
        switch entry.kind {
        case .user: "You"
        case .flux: "Flux"
        case .action: "Action"
        case .system: "Note"
        case .alert: "Question"
        }
    }
}

struct NeonEmptyTranscript: View {
    let talkKey: String

    var body: some View {
        VStack(spacing: 14) {
            PlateLabel(text: "READY WHEN YOU ARE", color: Neon.cyan)
            Text("Hold \(talkKey) anywhere on your Mac and speak.\nRelease to send. Portuguese or English.")
                .font(Neon.mono(13))
                .foregroundStyle(Neon.textDim)
                .multilineTextAlignment(.center)
                .lineSpacing(4)
            VStack(alignment: .leading, spacing: 6) {
                ForEach(["“Abre o Safari e pesquisa a previsão do tempo”", "“What's on my screen?”", "“Clica em Novo Documento”"], id: \.self) { example in
                    Text(example)
                        .font(Neon.mono(12.5))
                        .foregroundStyle(Neon.text.opacity(0.8))
                }
            }
            .padding(.top, 6)
        }
    }
}
