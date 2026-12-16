import SwiftUI

struct DictionaryPreferences: View {
    @Bindable var settings: AppSettings
    var embedded = false
    @State private var spelling = ""
    @State private var heardAs = ""
    @State private var filter = ""
    @State private var editing: UUID?
    @State private var error: String?
    @FocusState private var focusWord: Bool

    private var pt: Bool { settings.spokenLanguage == .portuguese }

    private var words: [VoiceDictionary.Entry] {
        settings.dictionary.entries.filter { entry in
            filter.isEmpty || entry.forms.contains { $0.localizedStandardContains(filter) }
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 5) {
                Text(pt ? "Dicionário pessoal" : "Personal dictionary").font(.system(size: embedded ? 24 : 16, weight: .semibold))
                Text(pt ? "Adicione nomes, lugares e termos técnicos para comandos de voz e ditado. O dicionário fica salvo neste Mac." : "Add names, places and technical terms for voice commands and dictation. Your dictionary is saved on this Mac.")
                    .foregroundStyle(Ink.secondary).fixedSize(horizontal: false, vertical: true)
            }
            HStack(alignment: .bottom, spacing: 10) {
                VStack(alignment: .leading, spacing: 5) {
                    Text(pt ? "Palavra ou expressão" : "Word or phrase").fontWeight(.medium)
                    TextField("Skybook", text: $spelling).focused($focusWord).accessibilityLabel(pt ? "Palavra ou expressão" : "Word or phrase")
                }
                VStack(alignment: .leading, spacing: 5) {
                    Text(pt ? "Como o Flux ouve (opcional)" : "Heard as (optional)").fontWeight(.medium).lineLimit(1).minimumScaleFactor(0.8)
                    TextField("sky book", text: $heardAs).accessibilityLabel(pt ? "Como o Flux ouve" : "Heard as")
                }
                if editing != nil {
                    Button(pt ? "Cancelar" : "Cancel") { reset() }.controlSize(.regular)
                }
                Button(editing == nil ? (pt ? "Adicionar" : "Add") : (pt ? "Salvar" : "Save"), action: save)
                    .buttonStyle(.borderedProminent)
                    .disabled(spelling.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            .textFieldStyle(.roundedBorder)
            .controlSize(.large)
            .onSubmit(save)
            if let error { Text(error).foregroundStyle(Ink.warning).font(.callout) }
            Divider()
            HStack {
                let count = settings.dictionary.entries.count
                Text(pt ? (count == 1 ? "1 palavra" : "\(count) palavras") : (count == 1 ? "1 entry" : "\(count) entries")).font(.headline)
                Spacer()
                if count > 0 {
                    HStack(spacing: 5) {
                        Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                        TextField(pt ? "Buscar palavra" : "Find a word", text: $filter).textFieldStyle(.plain)
                        if !filter.isEmpty {
                            Button { filter = "" } label: { Image(systemName: "xmark.circle.fill") }
                                .buttonStyle(.plain).accessibilityLabel(pt ? "Limpar busca" : "Clear filter")
                        }
                    }
                    .padding(.horizontal, 8).frame(width: 190, height: 26)
                    .background(Ink.raised, in: .rect(cornerRadius: 7))
                    .overlay { RoundedRectangle(cornerRadius: 7).strokeBorder(Ink.rule) }
                }
            }
            if words.isEmpty {
                ContentUnavailableView {
                    Label(filter.isEmpty ? (pt ? "Adicione sua primeira palavra" : "Add your first word") : (pt ? "Nenhuma palavra encontrada" : "No matching words"), systemImage: filter.isEmpty ? "book.closed" : "magnifyingglass")
                } description: {
                    Text(filter.isEmpty
                         ? (pt ? "Se o Flux escrever “sky book”, cadastre “Skybook” e preencha o segundo campo com “sky book”." : "If Flux writes “sky book”, add “Skybook” and enter “sky book” under Heard as.")
                         : (pt ? "Tente outra grafia." : "Try another spelling."))
                }
            } else {
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(words) { entry in
                            HStack(spacing: 10) {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(entry.spelling).fontWeight(.medium).textSelection(.enabled)
                                    if !entry.heardAs.isEmpty {
                                        Text(pt ? "O Flux ouve “\(entry.heardAs)”" : "Heard as “\(entry.heardAs)”").font(.callout).foregroundStyle(Ink.secondary)
                                    }
                                }
                                Spacer()
                                Button {
                                    editing = entry.id
                                    spelling = entry.spelling
                                    heardAs = entry.heardAs
                                    error = nil
                                    focusWord = true
                                } label: { Image(systemName: "pencil") }
                                    .help(pt ? "Editar \(entry.spelling)" : "Edit \(entry.spelling)").accessibilityLabel(pt ? "Editar \(entry.spelling)" : "Edit \(entry.spelling)")
                                Button {
                                    if editing == entry.id { reset() }
                                    settings.dictionary.remove(entry.id)
                                    if settings.dictionary.entries.isEmpty { filter = "" }
                                    error = nil
                                } label: { Image(systemName: "trash") }
                                    .help(pt ? "Remover \(entry.spelling)" : "Remove \(entry.spelling)").accessibilityLabel(pt ? "Remover \(entry.spelling)" : "Remove \(entry.spelling)")
                            }
                            .buttonStyle(ToolButton())
                            .padding(.horizontal, 10).padding(.vertical, 7)
                            Divider().padding(.horizontal, 12)
                        }
                    }
                }
                .background(Ink.raised, in: .rect(cornerRadius: 12))
            }
        }
        .padding(embedded ? 26 : 22)
        .frame(height: embedded ? 568 : 438)
        .background(Ink.paper)
    }

    private func save() {
        do {
            try settings.dictionary.save(spelling: spelling, heardAs: heardAs, editing: editing)
            reset()
            filter = ""
            focusWord = true
        } catch let problem as VoiceDictionary.Problem where pt {
            switch problem {
            case .empty: error = "Digite uma palavra ou expressão."
            case .duplicate(let word): error = "“\(word)” já está no dicionário."
            case .invalid: error = "Use uma linha com até 100 caracteres e inclua uma letra ou um número."
            }
        } catch { self.error = error.localizedDescription }
    }

    private func reset() {
        editing = nil
        spelling = ""
        heardAs = ""
        error = nil
    }
}
