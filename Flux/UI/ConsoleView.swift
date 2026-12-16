import SwiftUI

struct ConsoleView: View {
    let conductor: Conductor

    var body: some View {
        GeometryReader { geometry in
            HStack(spacing: 0) {
                VoicePanel(conductor: conductor)
                    .frame(width: min(406, max(276, geometry.size.width * 0.345)))
                    .background(Ink.night)
                Conversation(conductor: conductor)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Ink.paper)
            }
        }
        .ignoresSafeArea(.container, edges: .top)
        .frame(minWidth: 780, minHeight: 548)
        .background(WindowReference())
    }
}

/// The Settings window can be frontmost while the conversation is in the background.
private struct WindowReference: NSViewRepresentable {
    final class Reference: NSView {
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let window { SessionPillController.console = window }
        }
    }
    func makeNSView(context: Context) -> Reference { Reference() }
    func updateNSView(_ nsView: Reference, context: Context) {}
}

private struct VoicePanel: View {
    let conductor: Conductor
    private var pt: Bool { conductor.inPortuguese }
    /// Nothing to stop at rest, so the button steps back.
    private var stoppable: Bool { conductor.phase.isBusy || conductor.conversing }

    var body: some View {
        VStack(spacing: 0) {
            Text("Flux")
                .font(.system(size: 23, weight: .semibold, design: .rounded))
                .tracking(-0.6)
                .frame(height: 68)
                .frame(maxWidth: .infinity)
                .gesture(WindowDragGesture())
            Spacer(minLength: 0)
            FluxCore(conductor: conductor)
                .aspectRatio(1, contentMode: .fit)
                .frame(maxWidth: 300, maxHeight: 300)
                .layoutPriority(-1)
                .padding(.horizontal, 12)
                .background {
                    RadialGradient(colors: [Color(rgb: 0x393051), Ink.night.opacity(0)], center: .center,
                                   startRadius: 0, endRadius: 193)
                        .frame(width: 392, height: 392)
                }
            VStack(spacing: 8) {
                Text(conductor.phase.title(pt: pt))
                    .font(.system(size: 26, weight: .semibold))
                    .tracking(-0.5)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                    .padding(.horizontal, 20)
                    .foregroundStyle(conductor.phase.question == nil ? .white : Ink.amber)
                instruction
                    .font(.system(size: 13))
                    .foregroundStyle(Ink.mist)
                    // Always two lines tall, so the buttons below hold still between states.
                    .frame(height: 46, alignment: .top)
            }
            .padding(.top, 14)
            .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 10) {
                TalkControl(conductor: conductor)
                Button {
                    conductor.stopEverything()
                } label: {
                    Image(systemName: "stop.fill")
                        .font(.system(size: 14, weight: .medium))
                        .frame(width: 46, height: 46)
                }
                .buttonStyle(SurfaceButton(fill: .white.opacity(stoppable ? 0.18 : 0.07),
                                           foreground: stoppable ? .white : Ink.mist.opacity(0.55)))
                .disabled(!stoppable)
                .accessibilityLabel(pt ? "Parar tudo" : "Stop everything")
                .help(pt ? "Parar tudo (⌘.)" : "Stop everything (⌘.)")
            }
            .frame(maxWidth: .infinity)
            .padding(.top, 14)
            .padding(.horizontal, 24)
            Spacer(minLength: 14)
            VStack(alignment: .leading, spacing: 8) {
                Text(pt ? "Responder com" : "Answer with")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(Ink.mist)
                    .accessibilityHidden(true)
                FirstBrainPicker(settings: conductor.settings)
                if conductor.settings.hasModelsToLoad {
                    HStack {
                        Text(pt ? "Manter carregado" : "Keep warm").font(.system(size: 13, weight: .medium))
                            .accessibilityHidden(true)
                        Spacer()
                        Toggle(pt ? "Manter carregado" : "Keep warm", isOn: conductor.warmBinding)
                            .labelsHidden()
                            .toggleStyle(.switch)
                            .controlSize(.small)
                            .tint(Color(rgb: 0x8967CF))
                    }
                    .padding(.top, 4)
                    .help(pt ? "Mantém o modelo rápido e as vozes na memória, para responder mais depressa."
                             : "Keep the fast model and voices in memory for quicker replies.")
                }
                Text(conductor.loadSummary)
                    .font(.system(size: 12).monospacedDigit())
                    .foregroundStyle(Ink.mist)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, 24)
            .padding(.bottom, 24)
            .fixedSize(horizontal: false, vertical: true)
        }
        .clipped()
        .foregroundStyle(.white)
        .environment(\.colorScheme, .dark)
    }

    @ViewBuilder private var instruction: some View {
        switch conductor.phase {
        case .listening where !conductor.hearing.isEmpty:
            Text(conductor.hearing).lineLimit(2).truncationMode(.head).multilineTextAlignment(.center).padding(.horizontal)
        case .listening:
            LevelMeter(value: conductor.micLevel, title: conductor.conversing ? (pt ? "Pode falar" : "Speak when ready") : (pt ? "Solte para enviar" : "Release to send"))
        case .speaking:
            LevelMeter(value: conductor.voiceLevel, title: pt ? "Voz" : "Voice")
        case .acting(let detail):
            Text(detail).lineLimit(1).padding(.horizontal).help(detail)
        case .delegating:
            Text((pt ? "Com " : "Working with ") + conductor.settings.onDemandName).lineLimit(1).padding(.horizontal)
        case .confirming:
            Text(pt ? "Diga sim ou não, ou escolha ao lado" : "Say yes or no, or choose an answer")
        default:
            if conductor.conversing {
                Text(pt ? "Escuta contínua. Diga “tchau” para encerrar" : "Always on. Say “tchau” to end")
                    .multilineTextAlignment(.center).padding(.horizontal, 20)
            } else {
                VStack(spacing: 5) {
                    HStack(spacing: 6) {
                        Text(pt ? "Segure" : "Hold")
                        Text(conductor.settings.talkShortcut.title)
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 7)
                            .frame(height: 22)
                            .background(.white.opacity(0.1), in: .rect(cornerRadius: 6))
                            .overlay { RoundedRectangle(cornerRadius: 6).strokeBorder(.white.opacity(0.18)) }
                        Text(pt ? "para falar" : "to talk")
                    }
                    Text(pt ? "Um toque liga a escuta contínua" : "Tap it to stay always on")
                        .font(.system(size: 12))
                }
            }
        }
    }
}

private struct LevelMeter: View {
    let value: Float
    let title: String

    var body: some View {
        HStack(spacing: 9) {
            Text(title)
            HStack(spacing: 2) {
                ForEach(0..<16, id: \.self) { index in
                    Capsule()
                        .fill(Float(index) < value * 16 ? Ink.lilac : Color.white.opacity(0.22))
                        .frame(width: 3, height: 12)
                }
            }
            .accessibilityHidden(true)
        }
    }
}

private struct TalkControl: View {
    let conductor: Conductor
    @GestureState private var pressed = false
    @State private var handsFree = false
    private var pt: Bool { conductor.inPortuguese }

    var body: some View {
        let listening = conductor.phase == .listening
        // In a session the press ends it, except while Flux works: then it only cuts Flux off.
        let interrupts = conductor.conversing && !listening && conductor.phase.isBusy
        let title = interrupts ? (pt ? "Interromper" : "Interrupt")
            : conductor.conversing ? (pt ? "Encerrar escuta" : "End always on")
            : listening ? (pt ? "Solte para enviar" : "Release to send") : (pt ? "Segure para falar" : "Hold to talk")
        Label(title, systemImage: listening ? "waveform" : "mic.fill")
            .font(.system(size: 15, weight: .semibold))
            .lineLimit(1)
            .minimumScaleFactor(0.85)
            .frame(maxWidth: .infinity, minHeight: 46)
            .foregroundStyle(Ink.night)
            .background(listening || pressed ? Ink.lilac : .white, in: .rect(cornerRadius: 12))
            .contentShape(.rect(cornerRadius: 12))
            .gesture(DragGesture(minimumDistance: 0).updating($pressed) { _, state, _ in state = true })
            .onChange(of: pressed) {
                if pressed { conductor.talkPressed() } else { conductor.talkReleased() }
            }
            .onDisappear { if pressed || handsFree { conductor.talkReleased() } }
            .onChange(of: listening) { if !listening { handsFree = false } }
            .accessibilityElement(children: .ignore)
            .accessibilityAddTraits(.isButton)
            .accessibilityLabel(conductor.conversing ? title : listening ? (pt ? "Terminar de falar" : "Finish talking") : (pt ? "Começar a falar" : "Start talking"))
            .accessibilityHint(conductor.conversing ? "" : pt ? "Ative de novo para enviar o comando de voz." : "Activate again to send your voice command.")
            .accessibilityAction {
                if conductor.conversing {
                    conductor.talkPressed()
                } else if listening {
                    conductor.talkReleased()
                } else {
                    conductor.talkPressed()
                    handsFree = conductor.phase == .listening
                }
            }
    }
}

/// Who answers first: the fast local model, or the on-demand brain for everything.
struct FirstBrainPicker: View {
    let settings: AppSettings

    var body: some View {
        HStack(spacing: 3) {
            choice(.local, "Local", settings.fastModelName)
            choice(.claudeCode, "Claude", settings.claudeModel.title)
            choice(.codex, "Codex", settings.codexModel.title)
        }
        .padding(3)
        .background(.white.opacity(0.07), in: .rect(cornerRadius: 10))
        .accessibilityElement(children: .contain)
        .accessibilityLabel(settings.spokenLanguage == .portuguese ? "Responder com" : "Answer with")
    }

    private func choice(_ brain: OnDemandBrain, _ name: String, _ help: String) -> some View {
        let chosen = settings.primaryProvider == brain
        return Button {
            settings.select(brain)
        } label: {
            Text(name)
                .font(.system(size: 13, weight: chosen ? .semibold : .regular))
                .foregroundStyle(chosen ? Ink.night : Ink.mist)
                .lineLimit(1)
                .frame(maxWidth: .infinity, minHeight: 28)
                .background(chosen ? Ink.lilac : .clear, in: .rect(cornerRadius: 8))
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(chosen ? .isSelected : [])
        .help(help)
    }
}
