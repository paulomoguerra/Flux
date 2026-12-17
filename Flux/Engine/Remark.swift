import Foundation

/// "Boa", "isso aí", "hahaha": a reaction to what Flux did. There is nothing to do and nothing to answer, so no brain is asked.
enum Remark {
    private static let reactions: Set<String> = [
        "boa", "isso", "isso ai", "isso mesmo", "aeee", "show", "top", "legal", "massa", "maneiro", "bacana", "perfeito", "otimo", "excelente", "muito bom", "mandou bem",
        "ficou bom", "ficou otimo", "ficou legal", "ficou perfeito", "arrasou", "gostei", "adorei", "ta bom", "ta otimo", "beleza", "blz", "certo", "entendi", "saquei", "ok", "okay",
        "valeu", "obrigado", "obrigada", "brigado", "brigada", "muito obrigado", "muito obrigada", "nossa", "caramba", "uau", "eita", "que legal", "que massa", "que doideira", "haha", "kkk", "hum", "hmm", "aham", "uhum",
        "nice", "cool", "great", "good", "good job", "perfect", "awesome", "yeah", "yep", "thanks", "thank you", "got it", "wow", "right", "love it",
    ]

    /// Only when the whole sentence is made of reactions. "Boa, agora fecha" has an order in it.
    static func isOne(_ text: String) -> Bool {
        guard !text.contains("?") else { return false }
        var rest = QuickCommand.normal(text)
            .replacingOccurrences(of: #"\b(?:ha){2,}h?\b|\b(?:he){2,}\b|\bk{3,}\b|\b(?:rs){1,}\b"#, with: "haha", options: .regularExpression)
            .replacingOccurrences(of: #"[,.!;…]+"#, with: " ", options: .regularExpression)
            .split(separator: " ").map(String.init).filter { $0 != "flux" }
        guard !rest.isEmpty, rest.count <= 8 else { return false }
        while !rest.isEmpty {
            guard let size = (1...min(3, rest.count)).last(where: { reactions.contains(rest[..<$0].joined(separator: " ")) }) else { return false }
            rest.removeFirst(size)
        }
        return true
    }
}
