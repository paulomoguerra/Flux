import SwiftUI
import AppKit

/// A practice window for Flux. Every click, keystroke and scroll is written to a log with its time, so a test can tell
/// whether the right thing happened and how long it took.
let log = FileHandle(forWritingAtPath: {
    let path = ProcessInfo.processInfo.environment["GYM_LOG"] ?? NSTemporaryDirectory() + "flux-gym.log"
    FileManager.default.createFile(atPath: path, contents: nil)
    return path
}())!
func note(_ event: String) { log.write(Data(String(format: "%.3f %@\n", Date().timeIntervalSince1970, event).utf8)) }

struct Gym: View {
    @State private var title = ""
    @State private var message = ""
    @State private var tab = "Entrada"
    @State private var starred = false
    @State private var panel = ""
    @State private var quality = "Automática"
    @State private var place = "Fototeca"

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                ForEach(["Entrada", "Enviados", "Arquivo"], id: \.self) { name in
                    Button(name) { tab = name; note("tab \(name)") }
                }
                Spacer()
                // No name on purpose: only someone looking at the picture can tell what it is.
                Image(systemName: starred ? "star.fill" : "star").font(.system(size: 22)).foregroundStyle(.orange)
                    .frame(width: 44, height: 44).contentShape(.rect).onTapGesture { starred.toggle(); note("star \(starred)") }.accessibilityHidden(true)
                Image(systemName: "trash").font(.system(size: 22)).foregroundStyle(.red)
                    .frame(width: 44, height: 44).contentShape(.rect).onTapGesture { note("trash") }.accessibilityHidden(true)
            }
            TextField("Título", text: $title).onChange(of: title) { note("title \(title)") }.accessibilityLabel("Título")
            TextField("Mensagem", text: $message).onChange(of: message) { note("message \(message)") }.accessibilityLabel("Mensagem")
            HStack {
                Button("Salvar") { note("press Salvar") }
                Button("Descartar rascunho") { note("press Descartar") }
                Button("Enviar") { note("press Enviar"); message = "" }
                Button("Anexar") { note("press Anexar") }
            }
            // Like a video player: the setting hides two presses deep, and each one only exists after the one before.
            HStack {
                Button("Configurações") { panel = panel.isEmpty ? "root" : ""; note("player settings") }
                if panel == "root" {
                    Button("Velocidade  Normal") { note("speed") }
                    Button("Qualidade  \(quality)") { panel = "quality"; note("player quality") }
                } else if panel == "quality" {
                    ForEach(["1080p HD", "720p", "480p", "Automática"], id: \.self) { q in Button(q) { quality = q; panel = ""; note("quality \(q)") } }
                }
            }
            // Like the sidebar in Photos: rows with no name of their own, only a text inside.
            List(["Fototeca", "Fixadas", "Favoritos", "Vistos Recentemente", "Mapa"], id: \.self, selection: Binding(get: { place }, set: { if let new = $0 as String? { place = new; note("place \(new)") } })) { Text($0) }
                .frame(height: 96)
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 6) {
                    ForEach(1...200, id: \.self) { Text("\(tab) \($0)").frame(maxWidth: .infinity, alignment: .leading).padding(6).background(.gray.opacity(0.12)) }
                }
            }
            .onScrollGeometryChange(for: Double.self) { $0.contentOffset.y } action: { _, y in note(String(format: "scroll %.0f", y)) }
        }
        .padding(18)
        .frame(width: 620, height: 640)
        .onAppear { note("ready") }
    }
}

/// Controls whose names are not the ones people say: repeated in every row, long, described by a picture. GYM=clicks opens this one.
struct Clicks: View {
    @State private var last = "Nada ainda"
    @State private var hovering = false
    private func hit(_ what: String) { last = "Feito: \(what)"; note("press \(what)") }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Documentos").font(.title2)
            HStack {
                Button("Novo") { hit("novo") }.accessibilityLabel("Criar novo documento em branco")
                Button { hit("filtros") } label: { Image(systemName: "line.3.horizontal.decrease.circle") }.accessibilityLabel("Abrir painel de filtros, 3 ativos")
                Button { hit("ajustes") } label: { Image(systemName: "gearshape") }.accessibilityLabel("Preferências")
                Button { hit("tema") } label: { Image(systemName: "moon") }.accessibilityLabel("Alternar aparência")
                Button("Publicar tudo") { hit("publicar") }
            }
            ForEach(["Relatório de vendas", "Contrato da loja", "Planilha de custos"], id: \.self) { name in
                HStack {
                    Text(name).frame(width: 200, alignment: .leading)
                    Button("Baixar") { hit("baixar \(name)") }
                    Button("Compartilhar") { hit("compartilhar \(name)") }
                }
            }
            HStack {
                Button("Workspaces") { hit("workspaces") }
                Button("Pull requests") { hit("pulls") }
                Button("Página 2") { hit("pagina 2") }
                Button("Página 3") { hit("pagina 3") }
                Button("Reproduzir") { hit("reproduzir") }
            }
            HStack(spacing: 18) {
                // Only a picture: nothing tells the Mac that there is an X here.
                Image(systemName: "xmark.circle.fill").font(.system(size: 30)).foregroundStyle(.red).frame(width: 44, height: 44).contentShape(.rect)
                    .onTapGesture { hit("x") }.accessibilityHidden(true)
                Text("Foto da praia").padding(10).background(.blue.opacity(0.15)).contextMenu {
                    Button("Copiar imagem") { hit("copiar imagem") }
                    Button("Apagar imagem") { hit("apagar imagem") }
                }
                // Its button exists only while the pointer is over it.
                HStack { Text("Promoção"); if hovering { Button("Dispensar") { hit("dispensar") } } }
                    .frame(width: 200, height: 44).background(.yellow.opacity(0.2)).onHover { hovering = $0; note("hover \($0)") }
            }
            Text(last)
            Spacer()
        }
        .padding(18).frame(width: 620, height: 470).onAppear { note("ready") }
    }
}

/// Like WhatsApp: the send button exists only while something is written, and the header says who the conversation is with.
/// GYM=chat opens this one. GYM=deaf does too, with a send button that ignores presses.
struct Chat: View {
    static let people = ["Murilo Campos", "Wendie Campos", "Ana Souza", "Ana Prado", "Tia Celina"]
    /// Found only by searching, as in a long list.
    static let others = ["Roberto Lima", "Murilo Encanador"]
    @State private var searching = false
    @State private var query = ""
    @FocusState private var focus: String?
    private var shown: [String] { searching && !query.isEmpty ? (Self.people + Self.others).filter { $0.localizedCaseInsensitiveContains(query) } : Self.people }
    @State private var open: String
    init(mode: String) {
        self.mode = mode
        _open = State(initialValue: mode == "group" ? "Clube do Livro" : "Ana Souza")
    }
    @State private var text = ""
    @State private var sent: [String] = []
    @State private var playing = false
    @State private var changed = false
    let mode: String

    private func send() {
        guard !text.isEmpty else { return }
        note("sent \(open): \(text)")
        sent.append("Sua mensagem, \(text), Enviada para \(open)")
        text = ""
    }

    var body: some View {
        HStack(alignment: .top) {
            VStack(alignment: .leading) {
                Text("Conversas")
                if searching {
                    TextField("Pesquisar", text: $query).focused($focus, equals: "search").accessibilityHidden(true).onChange(of: query) { note("search \(query)") }
                    Button("x") { searching = false; query = ""; note("search closed") }.accessibilityLabel("\u{200E}Fechar pesquisa")
                }
                ForEach(shown, id: \.self) { name in Button(name) { open = name; note("chat \(name)") }.accessibilityLabel(name == "Wendie Campos" ? "\(name), \u{200E}2 mensagens não lidas" : name).accessibilityValue("Mensagem de \(name), olá (até 97%)\n\nlinha dois") }
            }.frame(width: 190)
            VStack(alignment: .leading) {
                HStack { Button(open) {}; Button("Ligar") { note("called \(open)") }.accessibilityLabel("Iniciar ligação de voz com \(open)") }
                if mode == "notes" || mode == "empty-notes" {
                    VStack {
                        if mode == "notes" {
                            Button("Antigo") { note("wrong old") }
                                .accessibilityLabel("Mensagem de voz, Duração: 11 segundos, ontem às 18:45")
                                .accessibilityIdentifier("WAMessageBubbleTableViewCell")
                            Button("Recebido") { playing = true; note("play received") }
                                .accessibilityLabel("Mensagem de voz, Duração: 30 segundos, ontem às 20:28")
                                .accessibilityIdentifier("WAMessageBubbleTableViewCell")
                        }
                        Button("Enviado") { note("wrong outgoing") }
                            .accessibilityLabel("Sua mensagem de voz, Duração: 7 segundos, ontem às 20:29")
                            .accessibilityIdentifier("WAMessageBubbleTableViewCell")
                        if playing { Button("Pausar áudio") { note("wrong pause") } }
                    }.frame(width: 320, height: 215)
                    .accessibilityElement(children: .contain)
                    .accessibilityLabel("Mensagens na conversa com \(open)")
                    .accessibilityIdentifier("ChatMessagesTableView")
                    .accessibilityAction(.default) { note("wrong container") }
                }
                ForEach(sent, id: \.self) { Text($0) }
                Spacer()
                HStack {
                    TextField("", text: $text).accessibilityLabel("Compor mensagem").accessibilityIdentifier("ChatBar_ComposerTextView").onSubmit(send)
                        .onChange(of: text) { if ["group", "notes", "empty-notes", "context", "edit-changed", "edit-switched"].contains(mode) { note("draft \(open): \(text)") }
                            if mode.hasPrefix("edit-") && text.hasSuffix("?") && !changed {
                                changed = true
                                DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(190)) {
                                    if mode == "edit-switched" { open = "Ana Prado"; note("switched") }
                                    else { text += " Alterado"; note("changed") }
                                }
                            } }
                    if text.isEmpty { Button("Mic") { note("voice") }.accessibilityLabel("Mensagem de voz").accessibilityIdentifier("ChatBar_VoiceMessageButton") }
                    else {
                        Button("➤") {
                            switch mode {
                            case "deaf": note("deaf press")
                            case "switched": open = "Ana Prado"; text = ""; note("switched")
                            case "changed": text += " agora"; note("changed")
                            default: send()
                            }
                        }.accessibilityLabel("Enviar")
                    }
                }
            }
        }
        .padding(18).frame(width: 620, height: 640).onAppear { note("ready") }
        .onReceive(NotificationCenter.default.publisher(for: .init("search"))) { _ in searching = true; DispatchQueue.main.async { focus = "search" } }
    }
}

/// Like a build: it writes for a few seconds and then stops. GYM=watch-busy also offers a button to stop it, as chats with an AI do.
struct Work: View {
    let mode: String
    @State private var steps = 0

    var body: some View {
        VStack(spacing: 14) {
            ForEach(0..<max(1, steps), id: \.self) { Text("Etapa \($0)") }
            if mode == "watch-busy", steps < 12 { Button("Parar") { note("press Parar") } }
            if steps >= 12 { Text("Versão aprovada") }
            Button("Publicar") { note("press Publicar") }
        }
        .frame(width: 420, height: 560)
        .onAppear { note("ready") }
        .task {
            while steps < 12 { try? await Task.sleep(for: .seconds(1)); steps += 1 }
            note("finished")
        }
    }
}

/// Playing an ordinary video vs. one whose controls hide or ignore a click.
struct PlayerFixture: View {
    let mode: String
    @State private var full = false

    var body: some View {
        VStack(spacing: 18) {
            Text("YouTube Video Player")
            Button("Open full screen") { note("wrong open") }
            Button("Close") { note("wrong close") }
            if !full || mode != "player-hidden" {
                Button(full ? "Exit full screen (f)" : "Full screen (f)") {
                    if full, mode == "player-deaf" { note("ignored exit"); return }
                    full.toggle()
                    note(full ? "entered" : "exited")
                }
            }
            Button("Arquivo") { note("tab Arquivo") }
        }
        .frame(width: 420, height: 300)
        .accessibilityElement(children: .contain).accessibilityLabel("YouTube Video Player")
        .onAppear { note("ready") }
        .onReceive(NotificationCenter.default.publisher(for: .init("escape-player"))) { _ in
            if full { full = false; note("exited by escape") }
        }
    }
}

/// Accessibility-compatible chat input for a desktop assistant.
final class AssistantChat: NSTextView {
    var mode = ""
    var submit: NSButton?

    @objc func sendMessage(_ sender: NSButton) {
        guard sender === submit, !string.isEmpty else { note("wrong control"); return }
        note("submitted " + string)
        if mode != "t3-deaf" {
            string = ""
            sender.isEnabled = false
        }
    }

    @objc func trapPress(_ sender: NSButton) { note("wrong control") }

    override func didChangeText() {
        super.didChangeText()
        note("assistant draft " + string)
        submit?.isEnabled = !string.isEmpty && mode != "t3-disabled"
        if mode == "t3-changed" || mode == "t3-switched" {
            DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(180)) { [weak self] in
                guard let self else { return }
                if self.mode == "t3-switched" { self.setAccessibilityLabel("Message Other thread") }
                else { self.string += " (edited)" }
                note("draft changed")
            }
        }
    }

    override func insertNewline(_ sender: Any?) { note("wrong send") }
}

/// A separate list, message history and input, as in the native WhatsApp split view.
struct ScrollChat: View {
    @State private var draft = ""
    @State private var atEnd = false

    var body: some View {
        HStack(spacing: 0) {
            ScrollView {
                VStack {
                    ForEach(1...45, id: \.self) { index in
                        Button("Conversa \(index)") { note("wrong chat") }.frame(height: 40)
                    }
                }.frame(maxWidth: .infinity)
            }
            .frame(width: 170)
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Lista de conversas")
            .accessibilityAction(.default) { note("wrong list press") }
            .accessibilityIdentifier("ChatListView_TableView")
            .onScrollGeometryChange(for: Double.self) { $0.contentOffset.y } action: { _, y in
                note("sidebar \(Int(y))")
            }
            Divider()
            VStack {
                Text("Ana Souza")
                ScrollViewReader { proxy in
                    ScrollView {
                        VStack(alignment: .leading, spacing: 0) {
                            ForEach(1...50, id: \.self) { index in
                                Button("Mensagem \(index)") { note("wrong message click") }
                                    .frame(height: 60).id(index)
                            }
                        }.frame(maxWidth: .infinity)
                    }
                    .accessibilityElement(children: .contain)
                    .accessibilityAction(.default) { note("wrong history press") }
                    .accessibilityLabel("Mensagens na conversa com Ana Souza")
                    .accessibilityIdentifier("ChatMessagesTableView")
                    .onScrollGeometryChange(for: Double.self) { $0.contentOffset.y } action: { _, y in
                        note("messages \(Int(y))")
                        atEnd = y >= 2550
                    }
                    .overlay(alignment: .bottomTrailing) {
                        if !atEnd {
                            Button("↓") {
                                note("jump")
                                proxy.scrollTo(50, anchor: .bottom)
                            }.accessibilityLabel("Ir para a mensagem mais recente").padding(10)
                        }
                    }
                }
                TextField("Compor mensagem", text: $draft)
                    .accessibilityIdentifier("ChatBar_ComposerTextView")
                    .onChange(of: draft) { note("wrong typing") }
            }.padding(10)
        }
        .frame(width: 620, height: 510)
        .onAppear { note("ready") }
    }
}

final class Delegate: NSObject, NSApplicationDelegate {
    var window: NSWindow?
    func applicationDidFinishLaunching(_ notification: Notification) {
        NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: nil, queue: .main) { _ in note("closed") }
        let window = NSWindow(contentRect: NSRect(x: 60, y: 80, width: 620, height: 520), styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window.title = "Flux Gym"
        note("pid \(getpid())")
        let mode = ProcessInfo.processInfo.environment["GYM"] ?? ""
        if mode.hasPrefix("t3") || mode == "openbot" {
            let input = AssistantChat(frame: NSRect(x: 20, y: 40, width: 560, height: 280))
            input.isRichText = false
            input.setAccessibilityLabel(mode.hasPrefix("t3") ? "Message Practice" : "Escreva para Assistente")
            input.setAccessibilityElement(true)
            window.contentView?.addSubview(input)
            if mode.hasPrefix("t3") {
                input.mode = mode
                func button(_ label: String, x: CGFloat, action: Selector) -> NSButton {
                    let b = NSButton(title: "", target: input, action: action)
                    b.image = NSImage(systemSymbolName: "arrow.up", accessibilityDescription: nil)
                    b.setAccessibilityLabel(label)
                    b.frame = NSRect(x: x, y: 3, width: 36, height: 32)
                    window.contentView?.addSubview(b)
                    return b
                }
                _ = button("Start voice input", x: 490, action: #selector(AssistantChat.trapPress(_:)))
                let name = ["t3-queue":"Queue message", "t3-steer":"Steer message", "t3-busy":"Stop generation", "t3-symbol":"Dispatch"][mode] ?? "Submit message"
                input.submit = button(name, x: 540, action: #selector(AssistantChat.sendMessage(_:)))
                input.submit?.isEnabled = false
                if mode == "t3-typed" {
                    input.string = "Confere o log do build"
                    input.submit?.isEnabled = true
                }
            }
            note("ready")
        } else if mode == "chat-scroll" {
            window.contentView = NSHostingView(rootView: ScrollChat())
        } else if mode.hasPrefix("watch") {
            window.contentView = NSHostingView(rootView: Work(mode: mode))
        } else if mode.hasPrefix("player") {
            window.title = "Practice - YouTube"
            window.contentView = NSHostingView(rootView: PlayerFixture(mode: mode))
        } else {
            window.contentView = mode.isEmpty ? NSHostingView(rootView: Gym()) : mode == "clicks" ? NSHostingView(rootView: Clicks()) : NSHostingView(rootView: Chat(mode: mode))
        }
        window.orderFrontRegardless()
        let bar = NSMenu()
        for (name, items) in [("Flux Gym", ["Sobre"]), ("Arquivo", ["Nova nota", "Exportar como PDF", "Imprimir"] + (ProcessInfo.processInfo.environment["GYM"]?.isEmpty == false ? ["\u{200E}Pesquisar"] : [])), ("Visualizar", ["Ordenar", "Modo foco", "Aumentar texto", "Mostrar comentários"])] {
            let top = NSMenuItem(), menu = NSMenu(title: name)
            for title in items {
                let item = NSMenuItem(title: title, action: #selector(picked(_:)), keyEquivalent: "")
                item.target = self
                if title == "Ordenar" {
                    let sub = NSMenu(title: title)
                    for title in ["Por nome", "Por data", "Por tamanho"] { let leaf = NSMenuItem(title: title, action: #selector(picked(_:)), keyEquivalent: ""); leaf.target = self; sub.addItem(leaf) }
                    item.submenu = sub
                }
                menu.addItem(item)
            }
            top.submenu = menu
            top.title = name
            bar.addItem(top)
        }
        NSApp.mainMenu = bar
        self.window = window
        NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            if mode.hasPrefix("player"), event.keyCode == 53 {
                NotificationCenter.default.post(name: .init("escape-player"), object: nil)
                return nil
            }
            note("key \(event.modifierFlags.contains(.command) ? "cmd+" : "")\(event.charactersIgnoringModifiers ?? "")")
            return event
        }
    }
    @objc func picked(_ item: NSMenuItem) {
        note("menu \(item.title)")
        if item.title.hasSuffix("Pesquisar") { NotificationCenter.default.post(name: .init("search"), object: nil) }
    }
    func applicationDidBecomeActive(_ notification: Notification) { note("active") }
}
let app = NSApplication.shared
let delegate = Delegate()
app.delegate = delegate
app.setActivationPolicy(.regular)
app.run()
