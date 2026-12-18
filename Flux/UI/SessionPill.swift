import AppKit
import SwiftUI

/// Text on the pill follows the request, even when a memory or tool notice lands after a reply.
struct PillText: Equatable {
    let heading: String
    let body: String
    var isReply = false
    var isError = false

    static func display(phase: Phase, hearing: String, request: String, stream: String,
                        feedback: TranscriptEntry?, muted: Bool, session: Bool, pt: Bool) -> Self {
        if phase.question != nil { return .init(heading: pt ? "Confirmar" : "Confirm", body: "") }
        if !hearing.isEmpty { return .init(heading: pt ? "Ouvindo" : "Listening", body: hearing) }
        if !stream.isEmpty { return .init(heading: "Flux", body: stream, isReply: true) }
        switch phase {
        case .thinking: return .init(heading: pt ? "Pensando" : "Thinking", body: request)
        case .acting(let detail): return .init(heading: pt ? "Executando" : "Working", body: localized(detail, pt))
        case .delegating(let name): return .init(heading: name, body: request)
        case .transcribing: return .init(heading: pt ? "Transcrevendo" : "Transcribing", body: "")
        default: break
        }
        if let feedback {
            let error = feedback.kind == .alert
            return .init(heading: error ? (pt ? "Atenção" : "Attention") : "Flux",
                         body: feedback.text, isReply: true, isError: error)
        }
        if phase == .speaking { return .init(heading: pt ? "Falando" : "Speaking", body: "") }
        // The resting pill must never suggest that the microphone is open.
        if !session, phase == .idle { return .init(heading: pt ? "Pronto" : "Ready", body: "") }
        if muted { return .init(heading: pt ? "Microfone mudo" : "Muted", body: "") }
        if !session { return .init(heading: pt ? "Ouvindo" : "Listening", body: pt ? "Solte para enviar" : "Release to send") }
        return .init(heading: pt ? "Ouvindo" : "Listening", body: "")
    }

    private static let directly = [
        "checking the calendar": "Vendo o calendário", "adding to the calendar": "Marcando no calendário", "checking reminders": "Vendo os lembretes",
        "creating a reminder": "Criando um lembrete", "ticking off a reminder": "Concluindo um lembrete", "looking in Notes": "Procurando nas notas",
        "writing a note": "Escrevendo uma nota", "preparing an e-mail": "Preparando um e-mail", "reading a page": "Lendo uma página",
    ]

    private static func localized(_ detail: String, _ pt: Bool) -> String {
        guard pt else { return detail }
        let verbs = ["open": "Abrindo", "press": "Clicando em", "type": "Digitando", "keys": "Teclas",
                     "quit": "Fechando", "volume": "Volume", "menu": "Menu", "shortcut": "Atalho"]
        if detail == "scroll down" { return "Rolando para baixo" }
        if detail == "scroll up" { return "Rolando para cima" }
        if let direct = directly[detail] { return direct }
        let parts = detail.split(separator: " ", maxSplits: 1)
        guard parts.count == 2, let verb = verbs[String(parts[0])] else { return detail }
        return "\(verb) \(parts[1])"
    }
}

/// How much the pill has to say. At rest it is only a handle and the way to start listening.
enum PillStage: Equatable {
    case rest, reply, active

    static func of(phase: Phase, session: Bool, hasReply: Bool) -> Self {
        session || phase.isBusy ? .active : hasReply ? .reply : .rest
    }

    /// Long enough to read the answer before the pill shrinks back.
    static func readingTime(_ text: String) -> Double { min(45, max(12, Double(text.count) / 15)) }
}

struct SessionPill: View {
    let conductor: Conductor
    let focusField: () -> Void
    let moved: (Bool) -> Void
    let resetPosition: () -> Void
    let dismiss: () -> Void
    let resized: (CGSize) -> Void
    @State private var draft = ""
    /// Opened by hand while Flux rests. The saved preference is about work in progress, and would keep the resting pill large.
    @State private var openAtRest = false
    @State private var dictionaryOpen = false
    @State private var hiddenReply: UUID?
    @FocusState private var fieldFocused: Bool

    private var session: Bool { conductor.conversing }
    private var pt: Bool { conductor.settings.spokenLanguage.isPortuguese }
    private var neon: Bool { conductor.settings.look == .neon }
    private var accent: Color { neon ? Neon.cyan : Ink.lilac }
    private var working: Bool { conductor.phase.isBusy && conductor.phase != .listening }
    private var showField: Bool { session && conductor.typing }
    /// True while Flux is teaching an automation: the pill shows the count, and the only action on it discards that teaching.
    private var teaching: Bool { conductor.automations.isTeaching }

    private var freshReply: TranscriptEntry? { hiddenReply == conductor.feedback?.id || floating ? nil : conductor.feedback }
    /// The compact pill says what Flux is doing; the answer is written near the pointer (FloatingText).
    private var floating: Bool { !conductor.settings.expandedPill && conductor.feedback.map(FloatingReply.floats) ?? true }
    private var stage: PillStage { .of(phase: conductor.phase, session: session, hasReply: freshReply != nil) }
    private var expanded: Bool { openAtRest || (stage != .rest && conductor.settings.expandedPill) }

    private func setExpanded(_ open: Bool) {
        if stage == .active {
            conductor.settings.expandedPill = open
            openAtRest = false
        } else {
            openAtRest = open
            if !open { hiddenReply = conductor.feedback?.id }
        }
    }

    private var message: PillText {
        .display(phase: conductor.phase, hearing: conductor.hearing, request: conductor.spokenRequest,
                 stream: expanded ? conductor.liveReply : "", feedback: expanded ? conductor.feedback : freshReply,
                 muted: conductor.micMuted, session: session, pt: pt)
    }

    var body: some View {
        let message = message
        let question = conductor.phase.question
        let stage = stage
        let open = expanded || showField || question != nil
        let small = stage == .rest && !open
        let shape = RoundedRectangle(cornerRadius: open ? 18 : 22, style: .continuous)
        VStack(alignment: .leading, spacing: 0) {
            Group {
                if stage == .rest { restBar } else { bar(message) }
            }
            .frame(height: small ? 36 : 44)
            .padding(.leading, small ? 8 : 10)
            .padding(.trailing, small ? 5 : 8)
            if let question {
                Approval(conductor: conductor, question: question, compact: true)
                    .id(question).padding([.horizontal, .bottom], 6)
            } else if expanded {
                detail(message)
            }
            if showField { field.padding([.horizontal, .bottom], 8) }
        }
        .frame(width: open ? 374 : small ? nil : session ? 290 : 272)
        .background {
            shape.fill(neon ? Neon.panel : Ink.night)
            shape.fill(LinearGradient(colors: [accent.opacity(small ? 0.05 : 0.1), .clear], startPoint: .topLeading, endPoint: .trailing))
        }
        .overlay { shape.strokeBorder(neon ? Neon.cyan.opacity(0.42) : Color.white.opacity(0.18)) }
        .environment(\.colorScheme, .dark)
        .fixedSize()
        .onGeometryChange(for: CGSize.self) { $0.size } action: { resized($0) }
        .popover(isPresented: $dictionaryOpen, arrowEdge: .bottom) {
            DictionaryPreferences(settings: conductor.settings)
                .frame(width: 520)
                .tint(Ink.accent)
        }
        .task(id: conductor.feedback?.id) {
            guard let reply = conductor.feedback, !reply.stays else { return }
            // Counted from the reply, so a pill brought back later does not open on an old answer.
            let left = PillStage.readingTime(reply.text) - Date().timeIntervalSince(reply.time)
            do { try await Task.sleep(for: .seconds(max(0, left))) } catch { return }
            hiddenReply = reply.id
        }
        .onChange(of: session) {
            openAtRest = false
            draft = ""
        }
    }

    /// Microphone off. The symbol is the handle, and "Listen" is the only thing that opens the microphone.
    private var restBar: some View {
        HStack(spacing: 3) {
            HStack(spacing: 9) {
                ThemedHUD(conductor: conductor)
                    .frame(width: 24, height: 24)
                if expanded {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(pt ? "Pronto" : "Ready")
                            .font(neon ? Neon.mono(13) : .system(size: 13, weight: .semibold))
                        Text(pt ? "Microfone desligado" : "Microphone off")
                            .font(.system(size: 11)).foregroundStyle(Ink.mist)
                    }
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .padding(.trailing, 5)
            .frame(maxHeight: .infinity)
            .contentShape(.rect)
            .overlay { PillGrip(moved: moved).accessibilityHidden(true) }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(pt ? "Flux pronto, microfone desligado" : "Flux ready, microphone off")
            .help(pt ? "Arraste para mover" : "Drag to move")
            if teaching { teachingChip }
            Button { conductor.startConversation() } label: {
                HStack(spacing: 5) {
                    Image(systemName: "mic").font(.system(size: 12, weight: .semibold))
                    Text(pt ? "Ouvir" : "Listen").font(.system(size: 12.5, weight: .semibold))
                }
                .padding(.horizontal, 10)
                .frame(height: 26)
            }
            .buttonStyle(PillButton(accent: accent, tinted: true))
            .disabled(conductor.voiceOwner.settingUp)
            .accessibilityLabel(pt ? "Iniciar escuta contínua" : "Start always on")
            .help(pt ? "Iniciar escuta contínua. O microfone está desligado." : "Start always on. The microphone is off.")
            icon(expanded ? "chevron.up" : "chevron.down", expanded ? (pt ? "Recolher" : "Collapse") : (pt ? "Expandir" : "Expand"),
                 quiet: true) { setExpanded(!expanded) }
            if expanded { options }
            // While Flux is teaching, the indicator stays: it ends with the teaching, not with a click on the handle.
            if !teaching { icon("xmark", pt ? "Ocultar até o próximo uso" : "Hide until next use", quiet: true, action: dismiss) }
        }
    }

    private var closeLabel: String {
        if session { return pt ? "Encerrar sessão" : "End session" }
        if conductor.phase.isBusy { return pt ? "Parar" : "Stop" }
        return pt ? "Fechar resposta" : "Close reply"
    }

    private func bar(_ message: PillText) -> some View {
        HStack(spacing: 3) {
            HStack(spacing: 9) {
                ThemedHUD(conductor: conductor)
                    .frame(width: 25, height: 25)
                    .accessibilityHidden(true)
                if conductor.settings.onlyMyVoice {
                    Image(systemName: "person.wave.2.fill")
                        .font(.system(size: 12)).foregroundStyle(accent)
                        .accessibilityLabel(pt ? "Somente minha voz" : "Only my voice")
                }
                caption(message)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(maxHeight: .infinity)
            .contentShape(.rect)
            .overlay { PillGrip(moved: moved).accessibilityHidden(true) }
            .accessibilityElement(children: .combine)
            .help(pt ? "Arraste para mover" : "Drag to move")
            if teaching { teachingChip }
            if conductor.phase.question == nil {
                icon(expanded ? "chevron.up" : "chevron.down", expanded ? (pt ? "Recolher texto" : "Collapse text") : (pt ? "Mostrar texto completo" : "Show full text")) {
                    setExpanded(!expanded)
                }
            }
            if session {
                icon(conductor.micMuted ? "mic.slash.fill" : "mic.fill",
                     conductor.micMuted ? (pt ? "Ativar microfone" : "Unmute microphone") : (pt ? "Silenciar" : "Mute microphone"),
                     highlighted: conductor.micMuted) { conductor.micMuted.toggle() }
                icon("keyboard", (pt ? "Digitar" : "Type") + " (\(HotkeyChoice.type.title))", highlighted: showField) {
                    conductor.typing.toggle()
                }
            }
            if working {
                icon("stop.fill", pt ? "Parar tarefa" : "Stop task", warning: true) { conductor.interrupt() }
            } else if session {
                options
            }
            icon("xmark", closeLabel) {
                if session { conductor.endConversation("Always on ended.") }
                else if conductor.phase.isBusy { conductor.stopEverything() }
                else if conductor.settings.persistentPill { setExpanded(false) }
                else { dismiss() }
            }
        }
    }

    /// Give a longer answer both lines in the compact pill, keeping the full text one click away.
    @ViewBuilder
    private func caption(_ message: PillText) -> some View {
        let label = Text(message.heading)
            .font(neon ? Neon.mono(13) : .system(size: message.body.isEmpty || expanded ? 13 : 10.5, weight: .semibold))
            .foregroundStyle(message.isError ? Ink.amber : message.body.isEmpty || expanded ? .white : accent)
            .lineLimit(1)
        let content = Text(message.body)
            .font(.system(size: 12.5, weight: .medium))
            .foregroundStyle(message.isError ? Ink.amber : .white)
        if expanded || message.body.isEmpty {
            label
        } else if message.isReply && conductor.liveReply.isEmpty {
            ViewThatFits(in: .horizontal) {
                VStack(alignment: .leading, spacing: 1) {
                    label
                    content.lineLimit(1)
                }
                .fixedSize(horizontal: true, vertical: false)
                content.lineLimit(2)
            }
        } else {
            VStack(alignment: .leading, spacing: 1) {
                label
                content.lineLimit(1)
                    .truncationMode(conductor.hearing.isEmpty && conductor.liveReply.isEmpty ? .tail : .head)
            }
        }
    }

    private func detail(_ message: PillText) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Divider().overlay(.white.opacity(0.12))
            if stage == .rest && conductor.feedback == nil && conductor.spokenRequest.isEmpty {
                Text(pt ? "Segure \(conductor.settings.talkShortcut.title) para falar, ou clique em Ouvir para deixar a escuta contínua."
                     : "Hold \(conductor.settings.talkShortcut.title) to talk, or click Listen to stay always on.")
                    .font(.system(size: 13)).lineSpacing(2).foregroundStyle(Ink.mist)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                ViewThatFits(in: .vertical) {
                    fullText(message).fixedSize(horizontal: false, vertical: true)
                    ScrollView { fullText(message) }
                        .defaultScrollAnchor(.bottom, for: .sizeChanges)
                }
                .frame(maxHeight: 222, alignment: .topLeading)
            }
        }
        .padding(.horizontal, 13).padding(.bottom, 12)
    }

    private func fullText(_ message: PillText) -> some View {
        let request = conductor.hearing.isEmpty ? conductor.spokenRequest : conductor.hearing
        return VStack(alignment: .leading, spacing: 9) {
            if !request.isEmpty && conductor.phase != .transcribing {
                Text(request)
                    .font(.system(size: 13))
                    .padding(.horizontal, 11).padding(.vertical, 7)
                    .background(accent.opacity(0.15), in: .rect(cornerRadius: 12))
                    .frame(maxWidth: .infinity, alignment: .trailing)
                    .accessibilityLabel((pt ? "Você. " : "You. ") + request)
            }
            if !message.body.isEmpty && (message.isReply || message.body != request) {
                Text(message.body)
                    .font(.system(size: 14))
                    .lineSpacing(3)
                    .foregroundStyle(message.isError ? Ink.amber : .white)
                    .accessibilityLabel(message.heading + ". " + message.body)
            } else if request.isEmpty || conductor.phase == .transcribing {
                Text(message.body.isEmpty ? (pt ? "Seu pedido aparece aqui." : "Your request appears here.") : message.body)
                    .font(.system(size: 13)).foregroundStyle(Ink.mist)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .textSelection(.enabled)
    }

    private func submit() {
        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        draft = ""
        conductor.submit(text)
    }

    private var field: some View {
        HStack(spacing: 6) {
            TextField(pt ? "Digite um pedido" : "Type a request", text: $draft)
                .textFieldStyle(.plain)
                .font(.system(size: 14))
                .focused($fieldFocused)
                .onSubmit(submit)
                .onExitCommand { conductor.typing = false }
                .onAppear { focusField(); fieldFocused = true }
            ClaudeDictationButton(conductor: conductor, draft: $draft, pill: true)
            icon("arrow.up", pt ? "Enviar pedido" : "Submit request", highlighted: true, action: submit)
                .disabled(draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
        .padding(.leading, 11).padding(.trailing, 4).frame(height: 34)
        .background(.white.opacity(0.09), in: .rect(cornerRadius: 11))
    }

    private var options: some View {
        Menu {
            if conductor.feedback != nil {
                Button(pt ? "Última resposta" : "Last reply") { setExpanded(true) }
            }
            AnswerWithMenu(settings: conductor.settings)
            Toggle(pt ? "Manter texto expandido" : "Keep text expanded", isOn: Bindable(conductor.settings).expandedPill)
            Toggle(pt ? "Manter disponível em repouso" : "Keep available at rest", isOn: Bindable(conductor.settings).persistentPill)
            Button(pt ? "Dicionário…" : "Dictionary…") { dictionaryOpen = true }
            Button(pt ? "Voltar ao topo" : "Reset position", action: resetPosition)
            if !InputWatch.hasInputMonitoring {
                Button(pt ? "Permitir Esc duas vezes para parar…" : "Allow Esc Twice to Stop…") { InputWatch.requestInputMonitoring() }
            }
            Divider()
            Button(pt ? "Como ensinar" : "How to teach") { conductor.teachingHelp() }
            Button(pt ? "Abrir Flux" : "Open Flux") {
                NSApp.activate()
                SessionPillController.console?.makeKeyAndOrderFront(nil)
            }
            if session {
                Button(pt ? "Encerrar sessão" : "End Always On") { conductor.endConversation("Always on ended.") }
            }
        } label: {
            Image(systemName: "ellipsis").font(.system(size: 13, weight: .bold)).frame(width: 26, height: 26)
        }
        .menuStyle(.button).menuIndicator(.hidden)
        .buttonStyle(PillButton(accent: accent))
        .fixedSize()
        .accessibilityLabel(pt ? "Mais opções" : "More options")
        .help(pt ? "Mais opções" : "More options")
    }

    /// Teaching in progress: the count of steps so far, and one click discards only the teaching. Nothing is saved by it.
    private var teachingChip: some View {
        let count = conductor.automations.teachingStepCount
        let steps = pt ? (count == 1 ? "1 passo" : "\(count) passos") : (count == 1 ? "1 step" : "\(count) steps")
        return Button { conductor.discardTeaching() } label: {
            HStack(spacing: 5) {
                Circle().fill(Ink.amber).frame(width: 6, height: 6)
                Text(pt ? "Ensinando" : "Teaching")
                    .font(.system(size: 12, weight: .semibold))
                Text(steps)
                    .font(.system(size: 11.5)).foregroundStyle(Ink.mist)
            }
            .lineLimit(1)
            .padding(.horizontal, 9)
            .frame(height: 26)
        }
        .buttonStyle(PillButton(accent: accent, tinted: true))
        .fixedSize()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(pt ? "Ensinando, \(steps)" : "Teaching, \(steps)")
        .accessibilityHint(pt ? "Descarta só o ensino. Nada é guardado." : "Discards only the teaching. Nothing is saved.")
        .help(pt ? "Ensino em andamento: \(steps). Clique para descartar só o ensino. Para guardar, diga “terminei de ensinar”."
                 : "Teaching in progress: \(steps). Click to discard only the teaching. To keep it, say “done teaching”.")
    }

    private func icon(_ symbol: String, _ label: String, highlighted: Bool = false, warning: Bool = false,
                      quiet: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 12, weight: .semibold))
                .frame(width: 26, height: 26)
        }
        .buttonStyle(PillButton(accent: accent, selected: highlighted, warning: warning, quiet: quiet))
        .accessibilityLabel(label)
        .help(label)
    }
}

private struct PillButton: ButtonStyle {
    let accent: Color
    var selected = false
    var warning = false
    /// A soft accent for the one action that matters at rest.
    var tinted = false
    /// No surface until the pointer arrives.
    var quiet = false
    @State private var hovering = false
    @Environment(\.isEnabled) private var enabled

    private var foreground: Color {
        if selected { return Ink.night }
        if warning { return Color(rgb: 0xFFB0A6) }
        if tinted { return accent }
        return quiet && !hovering ? Ink.mist : .white
    }

    private var surface: Color {
        if selected { return accent }
        if tinted { return accent.opacity(hovering ? 0.28 : 0.17) }
        return .white.opacity(hovering ? 0.17 : quiet ? 0 : 0.065)
    }

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(foreground)
            .background(surface, in: .capsule)
            .contentShape(.capsule)
            .opacity(!enabled ? 0.35 : configuration.isPressed ? 0.64 : 1)
            .onHover { hovering = $0 }
    }
}
