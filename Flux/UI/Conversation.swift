import SwiftUI

struct Conversation: View {
    let conductor: Conductor
    @State private var draft = ""
    @FocusState private var composing: Bool
    @Environment(\.openSettings) private var openSettings
    private var pt: Bool { conductor.inPortuguese }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Text(pt ? "Conversa" : "Conversation").font(.system(size: 16, weight: .semibold))
                Spacer()
                if !conductor.transcript.isEmpty {
                    Button(pt ? "Limpar conversa" : "Clear conversation", systemImage: "trash") { conductor.clearConversation() }
                        .help(pt ? "Limpar conversa (⌘K)" : "Clear conversation (⌘K)")
                }
                Button(pt ? "Ajustes" : "Settings", systemImage: "gearshape") { openSettings() }
                    .help(pt ? "Ajustes (⌘,)" : "Settings (⌘,)")
            }
            .buttonStyle(ToolButton())
            .labelStyle(.iconOnly)
            .padding(.leading, 28)
            .padding(.trailing, 20)
            .frame(height: 68)
            .background { Color.clear.contentShape(.rect).gesture(WindowDragGesture()) }
            Rectangle().fill(Ink.rule).frame(height: 1)
            if conductor.transcript.isEmpty {
                Starters(pt: pt) { example in
                    draft = example
                    composing = true
                }
                .padding(.horizontal, 38)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                Transcript(conductor: conductor)
            }
            VStack(spacing: 12) {
                if let question = conductor.phase.question {
                    Approval(conductor: conductor, question: question)
                        .id(question)
                } else {
                    composer
                }
                ModelReadout(conductor: conductor)
            }
            .frame(maxWidth: Transcript.column)
            .padding(.horizontal, 28)
            .padding(.bottom, 20)
            .padding(.top, 12)
        }
        .foregroundStyle(Ink.text)
    }

    private var composer: some View {
        HStack(alignment: .bottom, spacing: 12) {
            TextField(pt ? "Escreva um pedido" : "Type a command", text: $draft,
                      prompt: Text(pt ? "Escreva um pedido…" : "Type a command…").foregroundStyle(Ink.secondary),
                      axis: .vertical)
                .textFieldStyle(.plain)
                .font(.system(size: 15))
                .lineLimit(1...4)
                .padding(.vertical, 8)
                .focused($composing)
                .onSubmit(send)
            ClaudeDictationButton(conductor: conductor, draft: $draft)
            Button(action: send) {
                Image(systemName: "arrow.up")
                    .font(.system(size: 16, weight: .semibold))
                    .frame(width: 34, height: 34)
                    .contentShape(.circle)
            }
                .accessibilityLabel(pt ? "Enviar pedido" : "Send command")
                .buttonStyle(.plain)
                .foregroundStyle(canSend ? .white : Ink.secondary)
                .background(canSend ? Ink.action : Ink.text.opacity(0.08), in: .circle)
                .disabled(!canSend)
                .help(pt ? "Enviar pedido (Return)" : "Send command (Return)")
        }
        .padding(.leading, 16)
        .padding(.trailing, 9)
        .padding(.vertical, 9)
        .background(Ink.raised, in: .rect(cornerRadius: 18))
        .overlay { RoundedRectangle(cornerRadius: 18).strokeBorder(composing ? Ink.accent : Ink.rule, lineWidth: composing ? 1.5 : 1) }
        .shadow(color: .black.opacity(0.05), radius: 8, y: 3)
    }

    private var canSend: Bool {
        !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && (conductor.phase != .listening || conductor.conversing) && conductor.phase.question == nil
    }

    private func send() {
        guard canSend else { return }
        conductor.submit(draft)
        draft = ""
    }
}

private struct Starters: View {
    let pt: Bool
    let choose: (String) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(pt ? "Como posso ajudar?" : "How can I help?")
                .font(.system(size: 30, weight: .semibold))
                .tracking(-0.7)
            Text(pt ? "Fale ou escreva, em português ou inglês." : "Speak or type in English or Portuguese.")
                .font(.system(size: 14))
                .foregroundStyle(Ink.secondary)
                .padding(.top, 9)
                .padding(.bottom, 28)
            example("macwindow", pt ? "O que está na minha tela?" : "What’s on my screen?")
            rule
            example("square.grid.2x2", pt ? "Abre a Calculadora" : "Open Calculator")
            rule
            example("globe.americas", pt ? "Qual é a capital da França?" : "What is the capital of France?")
        }
        .frame(maxWidth: 428, alignment: .leading)
    }

    private var rule: some View {
        Rectangle().fill(Ink.rule).frame(height: 1)
    }

    private func example(_ symbol: String, _ example: String) -> some View {
        Button { choose(example) } label: {
            HStack(spacing: 12) {
                Image(systemName: symbol).frame(width: 20).foregroundStyle(Ink.accent)
                Text(example).multilineTextAlignment(.leading)
                Spacer(minLength: 8)
                Image(systemName: "arrow.down.left").font(.system(size: 12)).foregroundStyle(Ink.secondary)
            }
            .font(.system(size: 14, weight: .medium))
            .frame(minHeight: 51)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel((pt ? "Inserir pedido, " : "Insert command, ") + example)
        .help(pt ? "Coloca este exemplo no campo de texto" : "Put this example in the command field")
    }
}

private struct ModelReadout: View {
    let conductor: Conductor
    private var pt: Bool { conductor.inPortuguese }

    var body: some View {
        HStack(spacing: 16) {
            if conductor.settings.firstBrain == .onDemand {
                item("arrow.up.forward.circle", pt ? "Responde com" : "Answers with", conductor.settings.onDemandName)
            } else {
                item("cpu", pt ? "Modelo rápido" : "Fast model",
                     conductor.settings.usesSystemBrain ? (pt ? "Modelo do macOS" : "Model in macOS") : conductor.settings.fastModel)
                item("arrow.up.forward.circle", pt ? "Sob demanda" : "On demand", conductor.settings.onDemandName)
            }
            Spacer(minLength: 0)
            if let seconds = conductor.lastResponseSeconds {
                item("timer", pt ? "Última resposta" : "Last response", seconds.formatted(.number.precision(.fractionLength(2))) + " s")
                    .fixedSize()
                    .help(pt ? "Da sua última palavra até a resposta" : "From your last word to the reply")
            }
        }
        .font(.system(size: 12).monospacedDigit())
        .foregroundStyle(Ink.secondary)
        .padding(.horizontal, 4)
    }

    private func item(_ symbol: String, _ title: String, _ value: String) -> some View {
        HStack(spacing: 6) {
            Image(systemName: symbol)
            Text(value).lineLimit(1).truncationMode(.middle)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityAddTraits(.isStaticText)
        .accessibilityLabel("\(title), \(value)")
        .help("\(title) · \(value)")
    }
}

private struct Transcript: View {
    /// One column for the conversation and the composer, so both edges line up.
    static let column: CGFloat = 720
    let conductor: Conductor
    @State private var following = true

    // The active question already has a dedicated panel. Keep earlier identical
    // questions in the history and put this one back once it has an answer.
    private var visibleEntries: ArraySlice<TranscriptEntry> {
        let entries = conductor.transcript
        if let last = entries.last, last.kind == .alert, last.text == conductor.phase.question {
            return entries.dropLast()
        }
        return entries[...]
    }

    var body: some View {
        ScrollViewReader { scroll in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(visibleEntries) { entry in
                        EntryRow(entry: entry, pt: conductor.inPortuguese)
                    }
                    Color.clear.frame(height: 1).id("end")
                }
                .padding(.top, 14)
                .frame(maxWidth: Self.column)
                .padding(.horizontal, 28)
                .frame(maxWidth: .infinity)
            }
            .defaultScrollAnchor(.bottom, for: .initialOffset)
            .onScrollPhaseChange { _, phase, context in
                if phase == .idle {
                    following = context.geometry.visibleRect.maxY >= context.geometry.contentSize.height - 30
                } else if phase == .interacting { following = false }
            }
            .onChange(of: conductor.transcript.last) {
                if following || conductor.transcript.last?.kind == .user {
                    scroll.scrollTo("end", anchor: .bottom)
                }
            }
            .overlay(alignment: .bottom) {
                if !following {
                    Button(conductor.inPortuguese ? "Mais recentes" : "Latest", systemImage: "arrow.down") {
                        following = true
                        scroll.scrollTo("end", anchor: .bottom)
                    }
                    .controlSize(.large)
                }
            }
        }
    }
}

/// What was said reads as a conversation: the user on the right, Flux across the column. What Flux did stays small
/// between them, so a long run of actions does not bury the answer.
private struct EntryRow: View {
    let entry: TranscriptEntry
    let pt: Bool

    private var content: String {
        guard entry.kind == .action else { return entry.text }
        let parts = entry.text.components(separatedBy: "  ")
        let verbs = pt
            ? ["open_app": "Abrir", "find": "Procurar", "press": "Clicar em", "type_text": "Digitar",
               "press_keys": "Teclas", "menu": "Menu", "open_url": "Abrir link",
               "look": "Ler a tela", "quit_app": "Fechar", "delegate": "Iniciar tarefa"]
            : ["open_app": "Open", "find": "Find", "press": "Press control", "type_text": "Type",
               "press_keys": "Press keys", "menu": "Choose menu item", "open_url": "Open link",
               "look": "Read screen", "quit_app": "Quit", "delegate": "Start job"]
        guard let verb = verbs[parts[0]] else { return entry.text }
        return ([verb] + parts.dropFirst()).joined(separator: " ")
    }

    var body: some View {
        switch entry.kind {
        case .user:
            VStack(alignment: .trailing, spacing: 4) {
                words
                    .padding(.horizontal, 14)
                    .padding(.vertical, 9)
                    .background(Ink.bubble, in: .rect(cornerRadius: 16))
                    .accessibilityLabel((pt ? "Você. " : "You. ") + content)
                time
            }
            .frame(maxWidth: .infinity, alignment: .trailing)
            .padding(.leading, 56)
            .padding(.vertical, 10)
        case .flux:
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 7) {
                    Text("Flux").font(.system(size: 13, weight: .semibold)).foregroundStyle(Ink.accent)
                        .accessibilityHidden(true)
                    time
                }
                words
                    .accessibilityLabel("Flux. " + content)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.trailing, 32)
            .padding(.vertical, 10)
        case .action:
            event("cursorarrow.click", pt ? "Ação" : "Action", Ink.secondary)
        case .system:
            event("info.circle", pt ? "Nota" : "Note", Ink.secondary)
        case .alert:
            event("exclamationmark.triangle.fill", pt ? "Atenção" : "Attention", Ink.warning)
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(Ink.warning.opacity(0.1), in: .rect(cornerRadius: 12))
                .padding(.vertical, 8)
        }
    }

    private var words: some View {
        Text(content)
            .font(.system(size: 15))
            .lineSpacing(4)
            .foregroundStyle(Ink.text)
            .fixedSize(horizontal: false, vertical: true)
            .textSelection(.enabled)
    }

    private func event(_ symbol: String, _ title: String, _ color: Color) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: symbol)
                .font(.system(size: 12))
                .frame(width: 16)
                .accessibilityLabel(title)
            Text(content)
                .font(.system(size: 13))
                .lineSpacing(2)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
            Spacer(minLength: 8)
            time
        }
        .foregroundStyle(color)
        .padding(.vertical, 4)
    }

    private var time: some View {
        Text(entry.time, style: .time)
            .font(.system(size: 11).monospacedDigit())
            .foregroundStyle(Ink.secondary)
            .fixedSize()
    }
}
