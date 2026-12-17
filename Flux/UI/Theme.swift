import SwiftUI

extension Color {
    init(rgb: Int) {
        self.init(.sRGB, red: Double(rgb >> 16) / 255,
                  green: Double((rgb >> 8) & 255) / 255, blue: Double(rgb & 255) / 255)
    }

    static func adaptive(_ light: Int, _ dark: Int) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            NSColor(Color(rgb: appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light))
        })
    }
}

enum Ink {
    static let night = Color(rgb: 0x191827)
    static let mist = Color(rgb: 0xCAC8DF)
    static let lilac = Color(rgb: 0xD2C4FF)
    static let paper = Color.adaptive(0xFAF9F6, 0x24232F)
    static let raised = Color.adaptive(0xFFFFFF, 0x302E3C)
    static let text = Color.adaptive(0x242231, 0xFAF8FF)
    static let secondary = Color.adaptive(0x615F6D, 0xC3C0D2)
    static let accent = Color.adaptive(0x6345AA, 0xCFBAFF)
    static let rule = Color.adaptive(0xDFDDE1, 0x454350)
    static let amber = Color(rgb: 0xFFD194)
    /// Behind what the user said, in the conversation.
    static let bubble = Color.adaptive(0xEBE5F8, 0x3B3453)
    /// Filled controls: white text reads on it in both appearances.
    static let action = Color(rgb: 0x6248A5)
    static let warning = Color.adaptive(0x875017, 0xFFD194)
}

extension Phase {
    var title: String {
        switch self {
        case .idle: "Ready"
        case .listening: "Listening"
        case .transcribing: "Transcribing"
        case .thinking: "Thinking"
        case .acting: "Using your Mac"
        case .delegating: "Working on a job"
        case .speaking: "Speaking"
        case .confirming: "Needs approval"
        }
    }

    func title(pt: Bool) -> String {
        guard pt else { return title }
        return switch self {
        case .idle: "Pronto"
        case .listening: "Ouvindo"
        case .transcribing: "Transcrevendo"
        case .thinking: "Pensando"
        case .acting: "Usando o Mac"
        case .delegating: "Trabalhando"
        case .speaking: "Falando"
        case .confirming: "Preciso do seu ok"
        }
    }

    var question: String? {
        if case .confirming(let question) = self { return question }
        return nil
    }

    var symbol: String {
        switch self {
        case .idle: "waveform"
        case .listening: "mic.fill"
        case .transcribing: "text.quote"
        case .thinking: "ellipsis.circle"
        case .acting: "cursorarrow.click"
        case .delegating: "arrow.up.forward.circle"
        case .speaking: "speaker.wave.2.fill"
        case .confirming: "hand.raised.fill"
        }
    }
}

extension BrainStatus {
    func memory(pt: Bool) -> String {
        guard loadedBytes > 0 else {
            if fastModelLoaded || speechLoaded { return pt ? "Medindo a memória…" : "Measuring memory…" }
            return pt ? "0 B em uso" : "0 B in use"
        }
        return loadedBytes.formatted(.byteCount(style: .memory, allowedUnits: [.mb, .gb])) + (pt ? " em uso" : " in use")
    }
}

extension Conductor {
    var warmBinding: Binding<Bool> {
        Binding(get: { self.settings.keepWarm }, set: { self.setKeepWarm($0) })
    }

    /// The interface follows the language the user speaks to Flux.
    var inPortuguese: Bool { settings.spokenLanguage.isPortuguese }

    var loadSummary: String {
        let pt = inPortuguese
        if !settings.hasModelsToLoad {
            return settings.modelsInUse(pt: pt) ?? SystemBrain.problem
                ?? (pt ? "Ouve e pensa com os modelos do macOS. Nada para carregar."
                       : "Listens and thinks with the models in macOS. Nothing to load.")
        }
        // Only the voice is ours to load; the brain is elsewhere.
        if settings.structuredDecisions || settings.usesSystemBrain {
            let state = if isWarming { pt ? "Carregando a voz…" : "Loading speech…" }
                else if status.speechLoaded { pt ? "Reconhecimento de voz carregado" : "Speech loaded" }
                else { pt ? "A voz carrega quando você falar" : "Speech loads when you talk" }
            return status.speechLoaded ? state + " · " + status.memory(pt: pt) : state
        }
        let state = if isWarming { pt ? "Carregando…" : "Loading…" }
            else if status.fastModelLoaded { pt ? "Modelo rápido carregado" : "Fast model loaded" }
            else { pt ? "Modelo rápido descarregado" : "Fast model unloaded" }
        return state + " · " + status.memory(pt: pt)
    }

    var idleInterval: String {
        let minutes = settings.coldMinutes
        return minutes == 1 ? "1 minute" : "\(minutes) minutes"
    }
}

struct SurfaceButton: ButtonStyle {
    var fill: Color = .white.opacity(0.09)
    var foreground: Color = .white
    var radius: CGFloat = 12

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(foreground)
            .background(fill, in: .rect(cornerRadius: radius))
            .contentShape(.rect(cornerRadius: radius))
            .opacity(configuration.isPressed ? 0.68 : 1)
    }
}

struct ToolButton: ButtonStyle {
    @State private var hovering = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 15, weight: .medium))
            .foregroundStyle(Ink.secondary)
            .frame(width: 32, height: 32)
            .background(Ink.text.opacity(configuration.isPressed ? 0.14 : hovering ? 0.07 : 0), in: .rect(cornerRadius: 8))
            .contentShape(.rect)
            .onHover { hovering = $0 }
    }
}
