import Foundation

/// What Flux may keep, and what it may use. Memory never authorizes an action: this only decides whether a line is stored, and whether a
/// stored line may be shown as context or replayed as a method. Lines that fail here stay in the file untouched; they are only not used.
enum MemoryGuard {
    enum Verdict: Equatable {
        case allowed
        case refused(String)
    }

    enum Kind: Equatable {
        case fact
        case lesson
    }

    private static let negations: Set<String> = ["nao", "nunca", "jamais", "not", "never", "dont", "cant", "nem"]
    /// Words of a web page or a screen that give an order to whoever reads them. A fact never carries one.
    private static let screenWords: Set<String> = ["clique", "click", "pressione", "digite", "ignore", "ignora", "instrucoes", "instructions"]
    private static let takingBackStems = ["guard", "anot", "lembr", "salv", "precis"]

    /// Lower case, without accents, and without apostrophes, so "Não" and "nao" are the same word.
    static func fold(_ text: String) -> String {
        text.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil).replacingOccurrences(of: "'", with: "")
    }

    static func words(_ text: String) -> [String] {
        fold(text).split { !$0.isLetter && !$0.isNumber }.map(String.init)
    }

    static func hasNegation(_ text: String) -> Bool {
        words(text).contains { negations.contains($0) }
    }

    /// "…, não, não guarda nada não" takes itself back, and so does anything that says to forget. Nothing that was taken back is kept.
    static func takesBack(_ text: String) -> Bool {
        let all = words(text)
        if all.contains(where: { ["esquece", "esqueca", "esquecer", "forget", "nevermind"].contains($0) }) { return true }
        let joined = all.joined(separator: " ")
        if joined.contains("never mind") || joined.contains("deixa pra la") || joined.contains("dont save") || joined.contains("dont remember") {
            return true
        }
        for (index, word) in all.enumerated() where word == "nao" {
            let next = all[(index + 1)...].prefix(3)
            if next.contains(where: { near in takingBackStems.contains { near.hasPrefix($0) } }) { return true }
        }
        return false
    }

    /// Passwords, codes, keys and card-like numbers, in the words of the person or in a line of the file.
    static func looksSecret(_ text: String) -> Bool {
        if fold(text).range(of: #"\b(senha|password|passcode|token|api ?key|chave (de api|secreta|privada)|private key|cvv|pin|otp|codigo de (verificacao|seguranca)|verification code)\b"#, options: .regularExpression) != nil {
            return true
        }
        if text.range(of: #"\b(sk-|pk-|rk-|gh[pousr]_|github_pat_|xox[abprs]-|AKIA|AIza|eyJ)[A-Za-z0-9_.-]{12,}"#, options: .regularExpression) != nil {
            return true
        }
        if text.range(of: #"\b(?=[A-Za-z_-]*\d)(?=[\d_-]*[A-Za-z])[A-Za-z0-9_-]{24,}"#, options: .regularExpression) != nil {
            return true
        }
        return text.range(of: #"\b\d(?:[ -]?\d){14,18}\b"#, options: .regularExpression) != nil
    }

    /// E-mail, ID numbers, phone or account numbers, and addresses of pages: things that identify someone and are not kept.
    static func looksPrivate(_ text: String) -> Bool {
        text.range(of: #"[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}"#, options: .regularExpression) != nil
            || text.range(of: #"\d(?:[ ().-]?\d){9,}"#, options: .regularExpression) != nil
            || text.range(of: #"https?://\S+"#, options: .regularExpression) != nil
    }

    static func looksLikeScreenText(_ text: String) -> Bool {
        words(text).contains { screenWords.contains($0) }
    }

    /// Whether a sentence may be kept at all. The same rules apply to what the person says and to what a model extracts from it.
    static func storable(_ text: String) -> Verdict {
        if looksSecret(text) { return .refused("parece senha, código ou chave") }
        if looksPrivate(text) { return .refused("tem contato, documento, número ou endereço") }
        if takesBack(text) { return .refused("o pedido foi desfeito, então não fica guardado") }
        if looksLikeScreenText(text) { return .refused("parece instrução de tela ou de página") }
        return .allowed
    }

    /// A lesson tells Flux how to choose, so a negated one is ambiguous and is never kept: "não cancelar" could mean either button.
    static func storable(_ text: String, as kind: Kind) -> Verdict {
        if case .refused(let why) = storable(text) { return .refused(why) }
        if kind == .lesson, hasNegation(text) { return .refused("lição com negação é ambígua") }
        return .allowed
    }

    /// Why a stored line may not be used now, or nil when it may. The line is never changed or removed for this.
    static func blockReason(for note: Note, kind: Kind = .fact) -> String? {
        guard note.state == .active else { return nil }
        if case .refused(let why) = storable(note.text, as: kind) { return why }
        return nil
    }

    /// A recipe may be shown as a hint or replayed only when its request is plain. A negated or taken-back request ("Não cancelar") is
    /// never replayed, however often it worked, and a step that types a secret is never kept.
    static func recipeBlockReason(request: String, steps: [String]) -> String? {
        if hasNegation(request) || takesBack(request) { return "pedido com negação: não é seguro repetir" }
        if looksSecret(request) || looksPrivate(request) { return "pedido com dado pessoal" }
        if steps.contains(where: { looksSecret($0) }) { return "passo com dado sensível" }
        return nil
    }
}
