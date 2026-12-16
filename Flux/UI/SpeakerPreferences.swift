import SwiftUI

struct SpeakerPreferences: View {
    let conductor: Conductor
    let pt: Bool
    @State private var showSession = false
    @State private var confirmErase = false
    private var owner: VoiceOwner { conductor.voiceOwner }

    var body: some View {
        @Bindable var settings = conductor.settings
        Section {
            HStack {
                Label(pt ? "Somente minha voz" : "Only my voice", systemImage: "person.wave.2.fill")
                Spacer()
                if owner.hasProfile || settings.onlyMyVoice {
                    Toggle(pt ? "Somente minha voz" : "Only my voice", isOn: Binding(
                        get: { settings.onlyMyVoice },
                        set: { enabled in
                            guard !enabled || owner.hasProfile else { return }
                            conductor.stopEverything()
                            settings.onlyMyVoice = enabled
                        }
                    )).labelsHidden()
                } else {
                    Button(pt ? "Cadastrar minha voz…" : "Set up my voice…") { open(test: false) }
                        .buttonStyle(.borderedProminent)
                }
            }
            if owner.hasProfile {
                Picker(pt ? "Filtro" : "Filter", selection: $settings.strictVoice) {
                    Text(pt ? "Rigoroso" : "Strict").tag(true)
                    Text(pt ? "Flexível" : "Flexible").tag(false)
                }.pickerStyle(.segmented)
                HStack {
                    Button(pt ? "Testar minha voz…" : "Test my voice…") { open(test: true) }
                    Button(pt ? "Refazer cadastro…" : "Re-enroll…") { open(test: false) }
                    Spacer()
                    Button(pt ? "Apagar perfil" : "Delete profile", role: .destructive) { confirmErase = true }
                        .confirmationDialog(pt ? "Apagar o perfil e desligar o filtro?" : "Delete the profile and turn off filtering?", isPresented: $confirmErase) {
                            Button(pt ? "Apagar perfil" : "Delete profile", role: .destructive) {
                                conductor.stopEverything()
                                owner.erase(settings: settings)
                            }
                        }
                }
            } else if settings.onlyMyVoice {
                Text(pt ? "O perfil está indisponível. Os comandos de voz estão bloqueados." : "Profile unavailable. Voice commands are blocked.").foregroundStyle(.orange)
                Button(pt ? "Refazer cadastro…" : "Re-enroll…") { open(test: false) }
            }
            if !showSession && !owner.problem.isEmpty {
                Text(owner.problem).foregroundStyle(.orange)
            }
        } header: {
            Text(pt ? "Reconhecimento do falante" : "Speaker verification")
        } footer: {
            Text(pt ? "O Flux compara cada fala no Mac antes de transcrever. O modo rigoroso pode ignorar falas curtas. Ruído, vozes sobrepostas e gravações podem enganar o filtro. Use o atalho para falar em locais barulhentos." :
                 "Flux checks each utterance on this Mac before transcription. Strict mode can reject short commands. Noise, overlapping voices and recordings can fool the filter. Use push-to-talk in noisy places.")
                .font(.callout).foregroundStyle(Ink.secondary).fixedSize(horizontal: false, vertical: true)
        }
        .onAppear { owner.restore() }
        .sheet(isPresented: $showSession, onDismiss: { owner.close() }) {
            VoiceSetup(conductor: conductor, pt: pt)
        }
    }

    private func open(test: Bool) {
        conductor.stopEverything()
        owner.begin(test: test)
        showSession = true
    }
}

private struct VoiceSetup: View {
    let conductor: Conductor
    let pt: Bool
    @Environment(\.dismiss) private var dismiss
    private var owner: VoiceOwner { conductor.voiceOwner }
    private var phrase: String {
        let phrases = pt ? ["Abra a janela e confira meus compromissos de amanhã.",
                            "Quero ouvir a última mensagem depois do almoço.",
                            "Role a página até encontrar o texto que eu pedi."] :
                           ["Open the window and check my plans for tomorrow.",
                            "I'd like to hear the latest message after lunch.",
                            "Scroll down until you find the text I asked for."]
        return phrases[min(2, owner.reads)]
    }

    private var instruction: String {
        switch owner.stage {
        case .preparing: return pt ? "Preparando o modelo local…" : "Preparing the local model…"
        case .recording: return pt ? "Fale agora · \(owner.remaining) s" : "Speak now · \(owner.remaining) s"
        case .analyzing: return pt ? "Comparando a voz…" : "Checking voice…"
        case .matched: return pt ? "Sua voz foi reconhecida." : "Your voice matched."
        case .rejected: return pt ? "A voz não combinou com o perfil." : "Voice did not match."
        case .saved: return pt ? "Filtro ativado. Use o atalho para começar." : "Filter enabled. Use the shortcut to start."
        case .failed: return owner.problem
        case .ready:
            return owner.testing ? (pt ? "Fale um comando para testar. Nada será executado." : "Speak a test command. No action will run.") :
                (pt ? "Em um lugar silencioso, leia cada frase em voz natural." : "In a quiet place, read each sentence naturally.")
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 17) {
            HStack {
                Label(owner.testing ? (pt ? "Teste de voz" : "Voice test") : (pt ? "Minha voz" : "My voice"), systemImage: "person.wave.2.fill")
                    .font(.title2.bold())
                Spacer()
                if !owner.testing { Text("\(min(3, owner.reads + 1)) / 3").foregroundStyle(.secondary).monospacedDigit() }
            }
            if !owner.testing && owner.stage != .saved {
                HStack(spacing: 5) {
                    ForEach(0..<3, id: \.self) { n in
                        Capsule().fill(n < owner.reads ? Ink.accent : n == owner.reads ? Ink.accent.opacity(0.44) : Color.secondary.opacity(0.2)).frame(height: 4)
                    }
                }
                Text(phrase).font(.system(size: 21, weight: .medium))
                    .frame(maxWidth: .infinity, minHeight: 80, alignment: .leading)
            }
            Label(instruction, systemImage: owner.stage == .recording ? "mic.fill" : owner.stage == .saved || owner.stage == .matched ? "checkmark.circle.fill" : "waveform")
                .foregroundStyle(owner.stage == .failed || owner.stage == .rejected ? Color.orange : Color.primary)
                .fixedSize(horizontal: false, vertical: true)
            if owner.stage == .recording { ProgressView(value: Double(owner.level)).tint(Ink.accent) }
            if owner.stage == .preparing || owner.stage == .analyzing { ProgressView().controlSize(.small) }
            Text(pt ? "A escuta normal fica desligada durante o cadastro e o teste. O áudio é descartado. Só o perfil numérico fica nas Chaves deste Mac. O modelo local ocupa cerca de 42 MB." : "Regular listening is off during setup and testing. Audio is discarded. Only the numeric profile is kept in this Mac’s Keychain. The local model takes about 42 MB.")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            HStack {
                Button(owner.stage == .saved ? (pt ? "Concluir" : "Done") : (pt ? "Fechar" : "Close")) {
                    owner.close()
                    dismiss()
                }.keyboardShortcut(.cancelAction)
                Spacer()
                if owner.stage != .saved {
                    Button(owner.testing ? (pt ? "Gravar teste" : "Record test") : (pt ? "Gravar frase" : "Record sentence")) {
                        owner.record(engine: conductor.speechEngine, settings: conductor.settings, pt: pt)
                    }.buttonStyle(.borderedProminent).disabled(owner.busy)
                }
            }
        }
        .padding(26).frame(width: 440)
        .onChange(of: owner.settingUp) { if !owner.settingUp { dismiss() } }
        .onDisappear { owner.close() }
    }
}
