import SwiftUI

private enum PreferencesPane: String, CaseIterable, Identifiable {
    case models, voice, dictionary, controls, memory, access, system
    var id: Self { self }

    var symbol: String {
        switch self {
        case .models: "cpu"
        case .voice: "waveform"
        case .dictionary: "book.closed"
        case .controls: "keyboard"
        case .memory: "brain"
        case .access: "lock.shield"
        case .system: "stethoscope"
        }
    }

    func name(_ pt: Bool) -> String {
        switch self {
        case .models: pt ? "Modelos" : "Models"
        case .voice: pt ? "Voz e escuta" : "Voice"
        case .dictionary: pt ? "Dicionário" : "Dictionary"
        case .controls: pt ? "Controles" : "Controls"
        case .memory: pt ? "Memória" : "Memory"
        case .access: pt ? "Privacidade" : "Privacy"
        case .system: pt ? "Diagnóstico" : "Diagnostics"
        }
    }

    func subtitle(_ pt: Bool) -> String {
        switch self {
        case .models: pt ? "Escolha quem interpreta seus pedidos e decide como agir." : "Choose who interprets requests and decides how to act."
        case .voice: pt ? "A escuta contínua é local. O ditado opcional do Claude Code usa a nuvem." : "Always-on speech stays local. Optional Claude Code dictation uses the cloud."
        case .dictionary: ""
        case .controls: pt ? "Personalize os atalhos e a aparência do Flux." : "Customize shortcuts and the look of Flux."
        case .memory: pt ? "Escolha o que o Flux guarda neste Mac." : "Choose what Flux remembers on this Mac."
        case .access: pt ? "Controle o contexto compartilhado e o acesso aos arquivos." : "Control shared context and file access."
        case .system: pt ? "Confira os componentes e as permissões do Flux." : "Check Flux components and permissions."
        }
    }
}

struct SettingsView: View {
    let conductor: Conductor
    @State private var pane: PreferencesPane = .models
    @State private var report: SystemsReport?
    @State private var checking = false

    private var settings: AppSettings { conductor.settings }
    private var pt: Bool { settings.spokenLanguage.isPortuguese }

    var body: some View {
        HStack(spacing: 0) {
            sidebar
            VStack(alignment: .leading, spacing: 0) {
                if pane == .dictionary {
                    DictionaryPreferences(settings: settings, embedded: true)
                } else {
                    HStack {
                        Text(pane.name(pt)).font(.system(size: 24, weight: .semibold)).tracking(-0.6)
                        Spacer()
                        if pane == .system {
                            Button { Task { await refresh() } } label: {
                                Label(pt ? "Verificar" : "Refresh", systemImage: "arrow.clockwise")
                            }.disabled(checking)
                        }
                    }
                    .padding(.horizontal, 26).padding(.top, 23)
                    Text(pane.subtitle(pt)).font(.system(size: 13)).foregroundStyle(Ink.secondary)
                        .padding(.horizontal, 26).padding(.top, 4).padding(.bottom, 3)
                    Group {
                        switch pane {
                        case .models: ModelsPane(conductor: conductor, report: report, pt: pt)
                        case .voice: VoicePane(conductor: conductor, pt: pt)
                        case .controls: ControlsPane(settings: settings, pt: pt)
                        case .memory: MemoryPane(conductor: conductor, pt: pt)
                        case .access: PrivacyPane(settings: settings, pt: pt)
                        case .system: DiagnosticsPane(conductor: conductor, report: report, pt: pt)
                        case .dictionary: EmptyView()
                        }
                    }
                    .formStyle(.grouped)
                    .scrollContentBackground(.hidden)
                    .toggleStyle(.switch)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .foregroundStyle(Ink.text)
            .background(Ink.paper)
        }
        .frame(width: 782, height: 610)
        .navigationTitle(pt ? "Ajustes do Flux" : "Flux Settings")
        .tint(Ink.accent)
        .task { await refresh() }
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 10) {
                Canvas { context, size in
                    Silk.draw(in: &context, size: size, time: 1.2, level: 0, moving: false, compact: false, approval: false)
                }.frame(width: 33, height: 33)
                Text("Flux").font(.system(size: 21, weight: .semibold)).tracking(-0.6)
            }.padding(.leading, 7).padding(.bottom, 22)
            ForEach(PreferencesPane.allCases) { item in
                if item == .access {
                    Divider().overlay(.white.opacity(0.13)).padding(.vertical, 11).padding(.horizontal, 9)
                }
                Button { pane = item } label: {
                    HStack(spacing: 11) {
                        Image(systemName: item.symbol)
                            .frame(width: 19)
                            .font(.system(size: 14, weight: .medium))
                            .foregroundStyle(pane == item ? Ink.night : Ink.lilac)
                        Text(item.name(pt)).font(.system(size: 13, weight: pane == item ? .semibold : .medium))
                        Spacer(minLength: 0)
                    }
                    .foregroundStyle(pane == item ? Ink.night : .white)
                    .padding(.horizontal, 11).frame(height: 35)
                    .background(pane == item ? Ink.lilac : .clear, in: .rect(cornerRadius: 9))
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(pane == item ? .isSelected : [])
            }
            Spacer()
            VStack(alignment: .leading, spacing: 5) {
                Label(settings.cloudFirst ? (pt ? "Na nuvem" : "Cloud") : (pt ? "Neste Mac" : "On this Mac"),
                      systemImage: settings.cloudFirst ? "cloud" : "desktopcomputer")
                    .font(.system(size: 11, weight: .medium)).foregroundStyle(Ink.mist)
                Text(settings.primaryName + (settings.cloudFirst ? " · \(settings.modelEffort.title)" : ""))
                    .font(.system(size: 14, weight: .semibold))
                    .lineLimit(2).truncationMode(.middle)
            }.padding(.horizontal, 10).padding(.bottom, 3)
        }
        .padding(.horizontal, 13).padding(.vertical, 22)
        .frame(width: 192)
        .foregroundStyle(.white)
        .background(LinearGradient(colors: [Color(rgb: 0x27243D), Ink.night], startPoint: .topLeading, endPoint: .bottomTrailing))
    }

    private func refresh() async {
        guard !checking else { return }
        checking = true
        defer { checking = false }
        report = await conductor.systemsReport()
    }
}

private struct Hint: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View {
        Text(text).font(.system(size: 12)).foregroundStyle(Ink.secondary).fixedSize(horizontal: false, vertical: true)
    }
}

private struct ModelsPane: View {
    let conductor: Conductor
    let report: SystemsReport?
    let pt: Bool
    @State private var editingKey = false
    @State private var hasKey = DecisionsKey.installed
    private var settings: AppSettings { conductor.settings }

    var body: some View {
        @Bindable var settings = conductor.settings
        Form {
            Section {
                Picker(pt ? "Provedor" : "Provider", selection: Binding(get: { settings.primaryProvider }, set: { settings.select($0) })) {
                    Label("Codex", systemImage: "command").tag(OnDemandBrain.codex)
                    Label("Claude Code", systemImage: "sun.max.fill").tag(OnDemandBrain.claudeCode)
                    Label("Local", systemImage: "desktopcomputer").tag(OnDemandBrain.local)
                }.pickerStyle(.segmented).labelsHidden()
                if settings.primaryProvider == .claudeCode {
                    Picker(pt ? "Modelo" : "Model", selection: $settings.claudeModel) {
                        ForEach(ClaudeModel.allCases, id: \.self) { Text($0.title).tag($0) }
                    }
                } else if settings.primaryProvider == .codex {
                    Picker(pt ? "Modelo" : "Model", selection: $settings.codexModel) {
                        ForEach(CodexModel.allCases, id: \.self) { Text($0.title).tag($0) }
                    }
                }
            } header: {
                HStack {
                    Text(pt ? "Modelo principal" : "Primary model")
                    Spacer()
                    if settings.primaryProvider == .claudeCode {
                        switch conductor.claude.state {
                        case .authenticated: Label(pt ? "Conta conectada" : "Signed in", systemImage: "person.crop.circle.badge.checkmark")
                        case .ready: Label(pt ? "Claude pronto" : "Claude ready", systemImage: "checkmark.circle.fill").foregroundStyle(Ink.accent)
                        case .checking: Text(pt ? "Verificando…" : "Checking…")
                        default: Button(pt ? "Reconectar Claude" : "Reconnect Claude") { conductor.prepareCodex() }
                        }
                    } else if settings.primaryProvider == .codex {
                        switch conductor.codex.state {
                        case .ready, .busy:
                            Label(pt ? "Codex pronto" : "Codex ready", systemImage: "checkmark.circle.fill").foregroundStyle(Ink.accent)
                        case .connecting: Text(pt ? "Conectando…" : "Connecting…")
                        case .failed:
                            Button(pt ? "Reconectar Codex" : "Reconnect Codex") { conductor.prepareCodex() }
                        case .off: EmptyView()
                        }
                    }
                }
            } footer: {
                if settings.terraDecides {
                    Hint(settings.fastDecisions
                         ? (pt ? "O Luna resolve ações simples. O Terra usa sua assinatura do ChatGPT para os demais pedidos." : "Luna handles simple actions. Terra uses your ChatGPT subscription for everything else.")
                         : (pt ? "O Terra interpreta pedidos pela assinatura do ChatGPT. O Mac transcreve e executa." : "Terra interprets requests through ChatGPT. Your Mac transcribes and executes."))
                } else if settings.primaryProvider == .codex {
                    Hint(pt ? "O Codex usa a assinatura do ChatGPT. O modelo escolhido fica preparado para o próximo pedido." : "Codex uses your ChatGPT subscription. Your chosen model stays ready for the next request.")
                } else if settings.primaryProvider == .claudeCode {
                    if conductor.claude.state == .loginRequired {
                        Hint(pt ? "No Terminal, execute claude auth login. Volte aqui e clique em Reconectar Claude." : "Run claude auth login in Terminal, then reconnect here.")
                    } else {
                        Hint(pt ? "O Claude Code usa a assinatura da Anthropic. As ações passam pelos controles do Flux." : "Claude Code uses your Anthropic subscription. Flux checks actions on this Mac.")
                    }
                } else {
                    Hint(pt ? "Comandos conhecidos rodam no Mac sem esperar pelo modelo." : "Known commands stay on the Mac and skip the model.")
                }
            }
            Section {
                Toggle(pt ? "Navegação instantânea" : "Instant navigation", isOn: $settings.instantNavigation)
            } footer: {
                Hint(pt ? "Rolagem e atalhos diretos do navegador podem rodar no Mac sem esperar pela nuvem. Diga “mais um pouco” para continuar uma rolagem confirmada." : "Direct scrolling and browser shortcuts can run on this Mac without waiting for a cloud response. Say “a little more” after a verified scroll.")
            }
            if settings.cloudFirst {
                Section {
                    Picker(pt ? "Raciocínio" : "Reasoning", selection: $settings.modelEffort) {
                        ForEach(ModelEffort.allCases, id: \.self) { Text($0.title).tag($0) }
                    }.pickerStyle(.segmented)
                    if settings.terraDecides {
                        Toggle(pt ? "Decisões rápidas com Luna" : "Fast decisions with Luna", isOn: $settings.fastDecisions)
                            .disabled(!hasKey)
                        HStack {
                            Text(conductor.decisionStatus ?? (hasKey ? (pt ? "Chave salva no Mac" : "Key stored on this Mac") : (pt ? "API não configurada" : "API not configured")))
                                .font(.callout).foregroundStyle(Ink.secondary)
                            Spacer()
                            Button(hasKey ? (pt ? "Trocar chave…" : "Replace key…") : (pt ? "Adicionar chave…" : "Add key…")) { editingKey = true }
                        }
                    }
                } footer: {
                    if settings.terraDecides {
                        Hint(pt ? "A Decisions API tem cobrança separada. Recebe o pedido em texto e, para cliques por nome, os nomes dos controles candidatos." : "The Decisions API is billed separately. It receives request text and matching control labels for named clicks.")
                    }
                }
            }
            if !settings.cloudFirst || settings.hasModelsToLoad { localOptions }
        }
        .sheet(isPresented: $editingKey) {
            DecisionsKeyEditor(pt: pt) {
                hasKey = true
                settings.fastDecisions = true
                conductor.resetDecisions()
            }
        }
    }

    @ViewBuilder private var localOptions: some View {
        @Bindable var settings = conductor.settings
        Section(pt ? "Neste Mac" : "On this Mac") {
            if !settings.cloudFirst { modelPicker(pt ? "Modelo local" : "Local model", $settings.fastModel, system: true) }
            if settings.firstBrain == .fast || settings.onDemand == .local {
                Picker(pt ? "Para tarefas maiores" : "For larger tasks", selection: $settings.onDemand) {
                    Text("Claude Code · \(settings.claudeModel.title)").tag(OnDemandBrain.claudeCode)
                    Text("Codex · \(settings.codexModel.name)").tag(OnDemandBrain.codex)
                    Text("Ollama").tag(OnDemandBrain.local)
                }
                if settings.onDemand == .local {
                    modelPicker(pt ? "Modelo do Ollama" : "Ollama model", $settings.localHeavyModel, system: false)
                }
                if !settings.usesSystemBrain {
                    Toggle(pt ? "Confirmar antes de delegar" : "Ask before delegation", isOn: $settings.askBeforeDelegating)
                }
            }
            if settings.hasModelsToLoad {
                Toggle(pt ? "Manter modelos carregados" : "Keep models loaded", isOn: conductor.warmBinding)
                if !settings.keepWarm {
                    Stepper(pt ? "Liberar memória após \(settings.coldMinutes) min" : "Free memory after \(settings.coldMinutes) min",
                            value: $settings.coldMinutes, in: 1...60)
                }
            }
            if !settings.cloudFirst, settings.usesSystemBrain, let problem = SystemBrain.problem { Hint(problem) }
        }
    }

    private func modelPicker(_ title: String, _ selection: Binding<String>, system: Bool) -> some View {
        let current = selection.wrappedValue
        let models = report?.installedModels ?? []
        return Picker(title, selection: selection) {
            if system { Text("macOS").tag(SystemBrain.modelID) }
            ForEach(models.contains(current) || current == SystemBrain.modelID ? models : [current] + models, id: \.self) { Text($0).tag($0) }
        }
    }
}

private struct DecisionsKeyEditor: View {
    let pt: Bool
    let saved: () -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var key = ""
    @State private var error = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("OpenAI Decisions API").font(.title2.weight(.semibold))
            Hint(pt ? "Só o Luna usa esta chave. Ela fica salva no Chaves do macOS. O Terra usa sua assinatura do ChatGPT." : "Only Luna uses this key, stored in macOS Keychain. Terra uses your ChatGPT subscription.")
            SecureField(pt ? "Chave da API" : "API key", text: $key).textFieldStyle(.roundedBorder)
            if error { Text(pt ? "Verifique a chave e o acesso ao Chaves." : "Check the key and Keychain access.").foregroundStyle(Ink.warning) }
            HStack {
                Link(pt ? "Gerar chave" : "Create key", destination: URL(string: "https://platform.openai.com/api-keys")!)
                Spacer()
                Button(pt ? "Cancelar" : "Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button(pt ? "Salvar" : "Save") {
                    do {
                        try DecisionsKey.save(Data(key.utf8))
                        key = ""
                        saved()
                        dismiss()
                    } catch { self.error = true }
                }.keyboardShortcut(.defaultAction).disabled(key.isEmpty)
            }
        }.frame(width: 390).padding(24)
    }
}

private struct VoicePane: View {
    let conductor: Conductor
    let pt: Bool

    var body: some View {
        @Bindable var settings = conductor.settings
        Form {
            Section {
                Picker(pt ? "Idioma da fala" : "Spoken language", selection: $settings.spokenLanguage) {
                    Text("Português").tag(SpokenLanguage.portuguese)
                    Text("English").tag(SpokenLanguage.english)
                    Text(pt ? "Português e inglês" : "Portuguese and English").tag(SpokenLanguage.both)
                }
                Picker(pt ? "Reconhecimento" : "Speech recognition", selection: $settings.recognizer) {
                    ForEach(SpeechRecognizer.allCases) {
                        Text(pt && $0 == .apple ? "macOS em tempo real" : $0.title).tag($0)
                    }
                }
            } header: {
                Text(pt ? "Entrada de voz" : "Voice input")
            } footer: {
                Hint(settings.hearsTwice
                     ? (pt ? "Para quem fala os dois juntos. A pílula mostra a transcrição enquanto você fala e, no fim da frase, o Whisper ouve de novo no Mac e acerta as palavras em inglês. Ocupa cerca de 1,6 GB de memória enquanto você usa e baixa 1,5 GB na primeira vez." : "For mixing the two. Live transcription appears in the pill, and at the end of each sentence Whisper hears it again on this Mac and gets the other language right. It takes about 1.6 GB of memory while in use and downloads 1.5 GB the first time.")
                     : settings.hearsLive
                     ? (pt ? "A pílula mostra a transcrição enquanto você fala. Use o dicionário para melhorar nomes e expressões." : "Live transcription appears in the pill. Use the dictionary to improve names and phrases.")
                     : (pt ? "A transcrição começa quando você termina de falar." : "Transcription begins when you finish speaking."))
            }
            SpeakerPreferences(conductor: conductor, pt: pt)
            Section("Claude Code · Voice") {
                Label(pt ? "Ditar no Terminal" : "Dictate in Terminal", systemImage: "waveform.badge.mic")
                Hint(pt ? "Abra o teclado na pílula e clique no ícone de onda. Segure Espaço no Claude Code e pressione Return ao terminar. O áudio vai para a Anthropic. Revise o texto no Flux antes de enviar." : "Open the keyboard in the pill and click the waveform. Hold Space in Claude Code and press Return when done. Audio goes to Anthropic. Review the text in Flux before submitting.")
            }
            Section {
                Toggle(pt ? "Ler as respostas em voz alta" : "Read replies aloud", isOn: $settings.speakReplies)
                if settings.speakReplies {
                    voice(pt ? "Português" : "Portuguese", .pt, VoiceChoice.portuguese, $settings.voicePT)
                    voice(pt ? "Inglês" : "English", .en, VoiceChoice.english, $settings.voiceEN)
                }
            } header: {
                Text(pt ? "Respostas" : "Replies")
            } footer: {
                Hint(pt ? "A resposta aparece em texto. Quando o Flux fala, o microfone pausa para evitar eco." : "Replies appear as text. The microphone pauses while Flux speaks to prevent echoes.")
            }
        }
    }

    private func voice(_ title: String, _ language: Lang, _ voices: [VoiceChoice], _ choice: Binding<String>) -> some View {
        LabeledContent(title) {
            Picker(title, selection: choice) {
                ForEach(voices) { Text($0.title).tag($0.id) }
            }.labelsHidden().frame(width: 150)
            Button(pt ? "Ouvir" : "Test", systemImage: "play.fill") { conductor.testVoice(language) }
        }
    }
}

private struct MemoryPane: View {
    let conductor: Conductor
    let pt: Bool
    @State private var confirmingErase = false
    @State private var confirmingReset = false
    /// What the last "Zerar" said, kept on screen so the person sees where the archive is.
    @State private var resetMessage: String?

    var body: some View {
        @Bindable var settings = conductor.settings
        let mind = conductor.mind
        Form {
            if let problem = mind.lastError {
                // The last memory change did not happen as asked. The text names files only, never what was written.
                Section {
                    Text(problem.message(pt: pt)).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true)
                } header: { Text(pt ? "Aviso da memória" : "Memory notice") }
            }
            Section {
                Toggle(pt ? "Lembrar tarefas recentes" : "Remember recent tasks", isOn: $settings.taskMemory)
                    .onChange(of: settings.taskMemory) { if !settings.taskMemory { conductor.clearTasks() } }
                if settings.taskMemory, !mind.tasks.records.isEmpty {
                    DisclosureGroup(pt ? "Últimas tarefas" : "Recent tasks") {
                        ForEach(mind.tasks.records.reversed()) { item in
                            VStack(alignment: .leading, spacing: 4) {
                                Text(item.request).lineLimit(2)
                                Hint(item.result)
                            }
                        }
                    }
                    Button(pt ? "Limpar tarefas" : "Clear tasks", role: .destructive) { conductor.clearTasks() }
                }
            } header: { Text(pt ? "Memória do agente" : "Agent memory") } footer: {
                Hint(pt ? "Guarda até 20 tarefas por 12 horas. Sem diário, ficam só nesta sessão. Diga “onde paramos?” ou “em qual conversa estou?”. Edições de rascunho valem por 3 minutos na mesma conversa." : "Remembers up to 20 tasks for 12 hours. With journaling off they stay in this session. Ask “where did we stop?” or “how did you do that?”")
            }
            Section {
                Toggle(pt ? "Lembrar o que conto sobre mim" : "Remember what I share about myself", isOn: $settings.rememberThings)
                    .onChange(of: settings.rememberThings) { if !settings.rememberThings { conductor.dropUnnoticed() } }
                if mind.facts.isEmpty {
                    if settings.rememberThings { Hint(pt ? "Diga “lembra que…” para guardar uma informação." : "Say “remember that…” to save something.") }
                } else {
                    ForEach(mind.facts) { fact in
                        HStack(alignment: .firstTextBaseline) {
                            Text(fact.text).fixedSize(horizontal: false, vertical: true)
                            Spacer()
                            Button { mind.forget(id: fact.id) } label: { Image(systemName: "xmark.circle") }
                                .buttonStyle(.borderless)
                                .accessibilityLabel((pt ? "Esquecer " : "Forget ") + fact.text)
                        }
                    }
                    Button(pt ? "Apagar todas as lembranças…" : "Forget everything…", role: .destructive) {
                        confirmingErase = true
                    }
                    .confirmationDialog(pt ? "Apagar todas as lembranças?" : "Forget everything?", isPresented: $confirmingErase) {
                        Button(pt ? "Apagar tudo" : "Erase everything", role: .destructive) { conductor.forgetEverything() }
                        Button(pt ? "Cancelar" : "Cancel", role: .cancel) {}
                    } message: {
                        Text(pt ? "Apaga as linhas de Me.md, Preferences.md, Learnings.md e Projects/, e as tarefas recentes. Esta ação é irreversível."
                                : "Erases the lines in Me.md, Preferences.md, Learnings.md and Projects/, and the recent tasks. This cannot be undone.")
                    }
                }
            } header: { Text(pt ? "Sobre você" : "About you") }
            Section {
                Button(pt ? "Zerar o que aprendi…" : "Reset what I learned…") { confirmingReset = true }
                    .confirmationDialog(pt ? "Zerar o que aprendi?" : "Reset what I learned?", isPresented: $confirmingReset,
                                        titleVisibility: .visible) {
                        Button(pt ? "Zerar" : "Reset") { resetMessage = mind.resetLearning(pt: pt) }
                        Button(pt ? "Cancelar" : "Cancel", role: .cancel) {}
                    } message: {
                        Text(pt ? "Preferências, lições e notas de projeto saem daqui e vão para uma pasta em Archive/, com a data. Você pode lê-las ou copiá-las de volta à mão. Nada é apagado."
                                : "Preferences, lessons and project notes move to a folder in Archive/, named by date. You can read them or copy them back by hand. Nothing is deleted.")
                    }
                if let message = resetMessage { Hint(message) }
                Hint(pt ? "Archive/ guarda o que foi zerado: Preferences.md, Learnings.md e a pasta Projects/. Me.md, Soul.md, Agents.md, o diário e as rotinas aprendidas não entram nela."
                        : "Archive/ keeps what was reset: Preferences.md, Learnings.md and the Projects/ folder. Me.md, Soul.md, Agents.md, the journal and learned routines are not in it.")
            } header: { Text(pt ? "Zerar o que aprendi" : "Reset what I learned") }
            Section {
                Toggle(pt ? "Aprender com tarefas concluídas" : "Learn from completed tasks", isOn: $settings.learnSkills)
                Toggle(pt ? "Registrar os apps que uso" : "Track which apps I use", isOn: $settings.trackActivity)
                Toggle(pt ? "Manter um diário de conversas" : "Keep a conversation journal", isOn: $settings.keepJournal).onChange(of: settings.keepJournal) { if !settings.keepJournal { conductor.clearTasks() } }
            } header: { Text(pt ? "Histórico local" : "Local history") } footer: {
                Hint(pt ? "Flux aprendeu \(mind.recipeCount) rotinas em \(mind.skilledApps) apps. Diga “aprende isso” para guardar passos que deram certo ou “não funcionou” para corrigir a última rotina." : "Flux has learned \(mind.recipeCount) routines in \(mind.skilledApps) apps. Say “learn this” to save steps or “that didn't work” to correct the last routine.")
            }
            Section {
                Toggle(pt ? "Acompanhar a janela em uso" : "Follow the window in use", isOn: $settings.liveAwareness)
            } header: { Text(pt ? "Acompanhamento ao vivo" : "Live follow-up") } footer: {
                Hint(pt ? "Desligado de fábrica. Ligado, o Flux percebe quando você troca de app e lê a janela e o campo em foco quando age, para não perder o fio. O acompanhamento não grava a tela nem tira capturas. O que ele percebe entra só no pedido da vez e não fica guardado no diário nem na memória. Modelos na nuvem recebem isso só com “Incluir memórias e conversa recente” ligado. Apps privados (e-mail, senhas, bancos, conversas) mostram só o nome."
                    : "Off by default. When on, Flux notices when you switch apps, and reads the window and the focused field when it acts, so it keeps the thread. The follow-up does not record the screen or take screenshots. What it notices goes only into the current request and is not kept in the journal or in memory. Cloud models get it only with “Include memories and recent conversation” on. Private apps (mail, passwords, banks, chats) show only their name.")
            }
            Section(pt ? "Pasta de memória" : "Memory folder") {
                FolderRow(path: $settings.vaultPath, pt: pt) { mind.reloadVault() }
                Button(pt ? "Mostrar no Finder" : "Show in Finder") { mind.revealVault() }
            }
        }.onAppear { mind.refresh() }
    }
}

private struct FolderRow: View {
    @Binding var path: String
    let pt: Bool
    var changed: () -> Void = {}

    var body: some View {
        HStack {
            Image(systemName: "folder").foregroundStyle(Ink.accent)
            Text(path).lineLimit(1).truncationMode(.middle).help(path)
            Spacer()
            Button(pt ? "Escolher…" : "Choose…") {
                let panel = NSOpenPanel()
                panel.canChooseDirectories = true
                panel.canChooseFiles = false
                panel.canCreateDirectories = true
                panel.directoryURL = URL(fileURLWithPath: (path as NSString).expandingTildeInPath)
                if panel.runModal() == .OK, let url = panel.url {
                    path = (url.path as NSString).abbreviatingWithTildeInPath
                    changed()
                }
            }
        }
    }
}

private struct ControlsPane: View {
    @Bindable var settings: AppSettings
    let pt: Bool
    var body: some View {
        Form {
            Section {
                LabeledContent(pt ? "Segure para falar" : "Hold to talk") { ShortcutRecorder(settings: settings) }
                LabeledContent(pt ? "Digitar na pílula" : "Type in the pill") { Text(HotkeyChoice.type.title) }
                LabeledContent(pt ? "Parar tudo" : "Stop everything") {
                    Text(settings.talkShortcut.replacesStop ? "—" : HotkeyChoice.stop.title)
                }
            } header: { Text(pt ? "Atalhos" : "Shortcuts") } footer: {
                if settings.talkShortcut.needsInputMonitoring && !InputWatch.hasInputMonitoring {
                    Hint(pt ? "Permita o monitoramento de entrada em Ajustes do Sistema › Privacidade e Segurança." : "Allow Input Monitoring in System Settings › Privacy & Security.")
                } else {
                    Hint(settings.talkShortcut.sideEffect ?? (pt ? "Toque uma vez para iniciar ou encerrar a escuta contínua." : "Tap once to start or stop always on."))
                }
            }
            Section {
                Picker(pt ? "Tema" : "Look", selection: $settings.look) {
                    ForEach(Look.allCases) { Text($0.title).tag($0) }
                }.pickerStyle(.segmented)
                Toggle(pt ? "Mostrar a pílula sobre outros apps" : "Show the pill over other apps", isOn: $settings.showHUD)
                Toggle(pt ? "Manter a pílula visível em repouso" : "Keep the pill visible when idle", isOn: $settings.persistentPill)
                    .disabled(!settings.showHUD)
                Picker(pt ? "Pílula" : "Pill", selection: $settings.expandedPill) {
                    Text(pt ? "Compacta" : "Compact").tag(false)
                    Text(pt ? "Conversa" : "Conversation").tag(true)
                }.pickerStyle(.segmented)
                TextField(pt ? "Como o Flux chama você" : "What Flux calls you", text: $settings.userName)
            } header: { Text(pt ? "Aparência" : "Appearance") } footer: {
                Hint(pt ? "Na pílula compacta, a resposta aparece perto do cursor. Em Conversa, fica dentro da pílula. A pílula em repouso não liga o microfone. Arraste o símbolo ou o texto para movê-la." : "With the compact pill, answers appear near the pointer. With Conversation, they stay in the pill. The idle pill leaves the microphone off. Drag the symbol or text to move it.")
            }
        }
    }
}

private struct PrivacyPane: View {
    @Bindable var settings: AppSettings
    let pt: Bool

    var body: some View {
        Form {
            Section {
                Toggle(pt ? "Enviar dados de uso anônimos" : "Share anonymous usage data", isOn: $settings.shareTelemetry)
            } header: { Text(pt ? "Ajudar a melhorar o Flux" : "Help improve Flux") } footer: {
                Hint(pt ? "Opcional. Envia só quais recursos e ações o Flux usou, a IA escolhida, se deu certo, o código do erro, o tempo e as versões do Flux e do macOS. Nunca envia o que você diz ou escreve, nomes, telas ou arquivos. Os dados são apagados depois de 90 dias." : "Optional. Sends only which features and actions Flux used, the AI you chose, whether it worked, the error code, the time taken, and the Flux and macOS versions. It never sends what you say or write, names, screens or files. The data is deleted after 90 days.")
            }
            Section {
                Toggle(pt ? "Incluir memórias e conversa recente" : "Include memories and recent conversation", isOn: $settings.shareContext)
            } header: { Text(pt ? "Modelos na nuvem" : "Cloud models") } footer: {
                Hint(pt ? "O provedor recebe o pedido, o tipo de janela ativa e os resultados das ferramentas usadas, inclusive conteúdo da tela, do calendário, dos lembretes e das notas quando você pede algo sobre eles. Esta opção acrescenta seu nome, memórias relevantes, atividade, as últimas dez falas com o que o Flux fez em cada uma, e o nome da janela e dos botões que estão nela. De conversas, e-mail, bancos e senhas vai só o nome do app." : "The provider receives the request, active workspace type and tool results, including screen, calendar, reminder and note content when you ask about it. Turning this on adds your name, relevant memories, app activity, the last ten things said with what Flux did for each, and the name of the window and of the buttons in it. Of conversations, mail, banks and passwords only the app is named.")
            }
            AppleDataSection(settings: settings, pt: pt)
            Section {
                FolderRow(path: $settings.workspacePath, pt: pt)
                Toggle(pt ? "Permitir comandos de terminal no Claude Code" : "Allow shell commands in Claude Code", isOn: $settings.allowDelegateShell)
            } header: { Text(pt ? "Pasta de trabalho" : "Workspace") } footer: {
                Hint(pt ? "No modo Terra, o Codex usa as ferramentas do Flux com o terminal desativado. Outros modos do Codex usam workspace-write. Os comandos de terminal do Claude Code, quando habilitados, também podem alterar arquivos fora dela." : "Terra uses Flux tools with the shell disabled. Other Codex modes use workspace-write. Enabling Claude Code shell commands also allows changes outside it.")
            }
            Section {
                Label(pt ? "Escuta contínua" : "Always on", systemImage: "mic.fill").fontWeight(.medium)
                Hint(pt ? "Não é preciso dizer “Flux”. Uma pessoa por perto ou um vídeo também pode dar comandos, inclusive enviar e apagar. Silencie o microfone pela pílula quando precisar." : "No wake word is required. Nearby voices or a video can give commands, including sending or deleting. Use the microphone button on the pill to mute.")
            }
        }
    }
}

private struct AppleDataSection: View {
    @Bindable var settings: AppSettings
    let pt: Bool
    @State private var pasted: Bool?

    var body: some View {
        Section {
            Toggle(pt ? "Usar contatos, mensagens, fotos e outros pelo iMCP" : "Use contacts, messages, photos and more through iMCP", isOn: $settings.appleData)
            if settings.appleData {
                if AppleData.isInstalled {
                    HStack {
                        Button(pt ? "Abrir o iMCP" : "Open iMCP") { NSWorkspace.shared.open(URL(fileURLWithPath: AppleData.app)) }
                        Button(pt ? "Colar o código do iMCP" : "Paste the iMCP code") {
                            pasted = AppleKey.save(NSPasteboard.general.string(forType: .string) ?? "")
                            if pasted == true { AppleData.shared.reconnect() }
                        }
                    }
                    if let pasted { Hint(pasted ? (pt ? "Código guardado nas Chaves deste Mac." : "Code saved in this Mac's Keychain.") : (pt ? "O que foi copiado não é um código do iMCP." : "What was copied is not an iMCP code.")) }
                } else {
                    Button(pt ? "Baixar o iMCP" : "Get iMCP") { NSWorkspace.shared.open(URL(string: "https://iMCP.app/download")!) }
                }
            }
        } header: { Text(pt ? "Apps da Apple" : "Apple apps") } footer: {
            Hint(pt ? "Opcional. O iMCP é um app gratuito e de código aberto, e só entrega os serviços que você ligar nele. O que o Flux ler ali vai para o Codex ou o Claude responder." : "Optional. iMCP is a free, open source app that only gives out the services you turn on there. What Flux reads goes to Codex or Claude to answer.")
        }
    }
}

private struct DiagnosticsPane: View {
    let conductor: Conductor
    let report: SystemsReport?
    let pt: Bool
    private var settings: AppSettings { conductor.settings }
    var body: some View {
        Form {
            Section(pt ? "Permissões do Mac" : "Mac permissions") {
                HStack {
                    check(pt ? "Microfone" : "Microphone", conductor.micPermission == .authorized)
                    if conductor.micPermission != .authorized {
                        Button(pt ? "Permitir…" : "Allow…") { conductor.requestMicrophone() }
                    }
                }
                check("Cua Driver", report?.cuaInstalled)
                check(pt ? "Acessibilidade" : "Accessibility", report?.accessibility)
                check(pt ? "Gravação da tela" : "Screen recording", report?.screenRecording)
                if settings.talkShortcut.needsInputMonitoring {
                    HStack {
                        check(pt ? "Monitoramento de entrada" : "Input Monitoring", InputWatch.hasInputMonitoring)
                        if !InputWatch.hasInputMonitoring {
                            Button(pt ? "Permitir…" : "Allow…") { InputWatch.requestInputMonitoring() }
                        }
                    }
                }
                if let clash = report?.talkKeyClash {
                    Hint(pt ? "O atalho \(settings.talkShortcut.title) já está em uso por \(clash). Escolha outro em Controles." : "Shortcut \(settings.talkShortcut.title) is already used by \(clash). Change it under Controls.")
                }
            }
            Section(pt ? "Diagnóstico local" : "Local diagnostics") {
                Toggle(pt ? "Guardar registro técnico neste Mac" : "Keep a technical log on this Mac", isOn: Bindable(settings).keepDiagnostics)
                if settings.keepDiagnostics {
                    Button(pt ? "Mostrar registros no Finder" : "Show logs in Finder") {
                        NSWorkspace.shared.open(Diagnostics.directory)
                    }
                }
                Hint(pt ? "Etapas, tempos e códigos de erro ficam por 14 dias só neste Mac, sem mensagens, áudio ou imagens. Desligar apaga os registros. Para enviar dados de uso, veja Privacidade." : "Stages, timing and error codes stay on this Mac for 14 days, with no messages, audio or images. Turning it off deletes the logs. To share usage data, see Privacy.")
            }
            Section(pt ? "Componentes instalados" : "Installed components") {
                check("Codex", report?.codexInstalled, optional: settings.primaryProvider != .codex)
                check("Claude Code", report?.claudeInstalled, optional: settings.primaryProvider != .claudeCode)
                if settings.usesSystemBrain {
                    check("Apple Intelligence", SystemBrain.isAvailable, optional: settings.cloudFirst)
                    if let issue = SystemBrain.problem { Hint(issue) }
                } else {
                    check("Ollama", conductor.status.ollamaUp)
                    check(settings.fastModel, conductor.status.fastModelInstalled)
                }
                if !settings.hearsLive || settings.speakReplies {
                    check(pt ? "Modelos de voz carregados" : "Speech models loaded", conductor.status.speechLoaded, optional: true)
                }
                if settings.speakReplies { check("eSpeak NG", report?.espeakInstalled, optional: true) }
                if settings.onDemand == .local { check(settings.localHeavyModel, report?.installedModels.contains(settings.localHeavyModel)) }
            }
        }
    }

    private func check(_ title: String, _ ok: Bool?, optional: Bool = false) -> some View {
        HStack {
            Text(title).lineLimit(2)
            Spacer()
            let ready = ok == true
            let status = ok == nil ? (pt ? "Verificando" : "Checking") : ready ? (pt ? "Pronto" : "Ready") : optional ? (pt ? "Opcional" : "Optional") : (pt ? "Verificar" : "Check")
            Label(status, systemImage: ready ? "checkmark.circle.fill" : optional || ok == nil ? "minus.circle" : "exclamationmark.triangle.fill")
                .font(.callout).foregroundStyle(ready ? Ink.accent : optional ? Ink.secondary : Ink.warning)
        }
    }
}

/// Click, then press the key, combination, lone modifier or mouse button to hold for talking.
private struct ShortcutRecorder: View {
    @Bindable var settings: AppSettings
    @State private var recording = false
    @State private var monitor: Any?
    @State private var pendingModifier: UInt16?

    var body: some View {
        Button(recording ? "Press a key or button…" : settings.talkShortcut.title) {
            recording ? stop() : start()
        }
        .buttonStyle(.bordered)
        .help(recording ? "Click again to cancel." : "Click to choose another key, combination or mouse button.")
        .onDisappear { stop() }
        // Leaving the window gives the current shortcut back.
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didResignKeyNotification)) { _ in stop() }
    }

    private func start() {
        pendingModifier = nil
        recording = true
        settings.recordingShortcut = true
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .flagsChanged, .otherMouseDown, .systemDefined]) { event in
            handle(event) ? nil : event
        }
    }

    private func stop() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        recording = false
        settings.recordingShortcut = false
    }

    /// Returns true when the event was used.
    private func handle(_ event: NSEvent) -> Bool {
        switch event.type {
        case .otherMouseDown:
            choose(.mouse(button: event.buttonNumber))
        case .systemDefined:
            guard let media = TalkShortcut.mediaKey(subtype: event.subtype.rawValue, data1: event.data1), media.down else { return false }
            choose(.media(key: media.key))
        case .flagsChanged where event.keyCode == TalkShortcut.capsLock:
            choose(.modifier(keyCode: TalkShortcut.capsLock))
        case .flagsChanged:
            let held = [NSEvent.ModifierFlags.command, .option, .control, .shift, .function].filter { event.modifierFlags.contains($0) }.count
            if held == 1, pendingModifier == nil, TalkShortcut.modifierNames[event.keyCode] != nil {
                pendingModifier = event.keyCode
            } else if held == 0, let key = pendingModifier, key == event.keyCode {
                choose(.modifier(keyCode: key))
                return true
            } else if held != 1 {
                pendingModifier = nil
            }
            return false
        case .keyDown:
            pendingModifier = nil
            choose(.keys(keyCode: UInt32(event.keyCode), modifiers: TalkShortcut.carbonModifiers(event.modifierFlags)))
        default:
            return false
        }
        return true
    }

    private func choose(_ shortcut: TalkShortcut) {
        stop()
        settings.talkShortcut = shortcut
        if shortcut.needsInputMonitoring, !InputWatch.hasInputMonitoring {
            InputWatch.requestInputMonitoring()
        }
    }
}
