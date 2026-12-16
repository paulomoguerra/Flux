import CoreText
import SwiftUI

/// The Neon look in one place: a dark grid world lit by neon, with amber time-circuit readouts.
enum Neon {
    static let void = Color(hex: 0x04070C)
    static let panel = Color(hex: 0x08111C)
    static let panelRaised = Color(hex: 0x0C1826)
    static let line = Color(hex: 0x1B4A5C)

    static let cyan = Color(hex: 0x5FE9FF)
    static let amber = Color(hex: 0xFFA630)
    static let orange = Color(hex: 0xFF6B1A)
    static let red = Color(hex: 0xFF4D63)
    static let green = Color(hex: 0x5CFF9A)

    static let text = Color(hex: 0xD9F6FF)
    static let textDim = Color(hex: 0x7FA9BA)

    static func color(for phase: Phase) -> Color {
        switch phase {
        case .idle, .listening, .transcribing, .speaking: cyan
        case .thinking, .delegating: amber
        case .acting: orange
        case .confirming: red
        }
    }

    static func display(_ size: CGFloat, weight: Font.Weight = .bold) -> Font {
        Font.custom("Orbitron", size: size).weight(weight)
    }

    static func mono(_ size: CGFloat) -> Font {
        Font.custom("Share Tech Mono", size: size)
    }

    static func segment(_ size: CGFloat) -> Font {
        Font.custom("DSEG14 Classic", size: size)
    }

    static func registerFonts() {
        let urls = (Bundle.main.urls(forResourcesWithExtension: "ttf", subdirectory: nil) ?? [])
            + (Bundle.main.urls(forResourcesWithExtension: "ttf", subdirectory: "Fonts") ?? [])
        for url in urls {
            CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil)
        }
    }
}

extension Color {
    init(hex: UInt32) {
        self.init(
            .sRGB,
            red: Double((hex >> 16) & 0xFF) / 255,
            green: Double((hex >> 8) & 0xFF) / 255,
            blue: Double(hex & 0xFF) / 255)
    }
}

/// A rectangle with two opposite corners cut off, the panel shape used everywhere.
struct ChamferedRectangle: InsettableShape {
    var cut: CGFloat = 12
    var inset: CGFloat = 0

    func path(in rect: CGRect) -> Path {
        let r = rect.insetBy(dx: inset, dy: inset)
        let c = min(cut, min(r.width, r.height) / 2)
        var path = Path()
        path.move(to: CGPoint(x: r.minX + c, y: r.minY))
        path.addLine(to: CGPoint(x: r.maxX, y: r.minY))
        path.addLine(to: CGPoint(x: r.maxX, y: r.maxY - c))
        path.addLine(to: CGPoint(x: r.maxX - c, y: r.maxY))
        path.addLine(to: CGPoint(x: r.minX, y: r.maxY))
        path.addLine(to: CGPoint(x: r.minX, y: r.minY + c))
        path.closeSubpath()
        return path
    }

    func inset(by amount: CGFloat) -> ChamferedRectangle {
        ChamferedRectangle(cut: cut, inset: inset + amount)
    }
}

extension View {
    /// Dark panel with a thin lit edge.
    func neonPanel(_ color: Color = Neon.cyan, cut: CGFloat = 12, fill: Color = Neon.panel) -> some View {
        background(ChamferedRectangle(cut: cut).fill(fill))
            .overlay(ChamferedRectangle(cut: cut).strokeBorder(color.opacity(0.38), lineWidth: 1))
    }

    func glow(_ color: Color, radius: CGFloat = 6) -> some View {
        shadow(color: color.opacity(0.75), radius: radius)
    }
}

/// Small spaced-out caps label, used for every caption.
struct PlateLabel: View {
    let text: String
    var color: Color = Neon.textDim

    var body: some View {
        Text(text)
            .font(Neon.display(10, weight: .semibold))
            .tracking(1.8)
            .foregroundStyle(color)
            .lineLimit(1)
    }
}

struct NeonButtonStyle: ButtonStyle {
    var color: Color = Neon.cyan
    var filled = false
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(Neon.display(11, weight: .bold))
            .tracking(1.6)
            .foregroundStyle(filled ? Neon.void : color)
            .padding(.horizontal, 14)
            .frame(minHeight: 28)
            .background(ChamferedRectangle(cut: 7).fill(filled ? color : color.opacity(configuration.isPressed ? 0.28 : 0.10)))
            .overlay(ChamferedRectangle(cut: 7).strokeBorder(color.opacity(0.8), lineWidth: 1))
            .opacity(isEnabled ? 1 : 0.4)
            .contentShape(Rectangle())
    }
}

/// The on/off switch drawn as a lit track.
struct NeonToggleStyle: ToggleStyle {
    var color: Color = Neon.cyan

    func makeBody(configuration: Configuration) -> some View {
        Button {
            configuration.isOn.toggle()
        } label: {
            HStack(spacing: 10) {
                configuration.label
                ZStack(alignment: configuration.isOn ? .trailing : .leading) {
                    Capsule()
                        .fill(configuration.isOn ? color.opacity(0.22) : Neon.panelRaised)
                        .overlay(Capsule().strokeBorder(configuration.isOn ? color : Neon.line, lineWidth: 1))
                        .frame(width: 44, height: 22)
                    Circle()
                        .fill(configuration.isOn ? color : Neon.textDim)
                        .frame(width: 14, height: 14)
                        .padding(.horizontal, 4)
                        .shadow(color: configuration.isOn ? color.opacity(0.9) : .clear, radius: 5)
                }
                .animation(.easeOut(duration: 0.16), value: configuration.isOn)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(.isToggle)
        .accessibilityValue(configuration.isOn ? "On" : "Off")
    }
}

/// A display in the style of a dashboard time circuit: caption plate above, lit segments below.
struct SegmentReadout: View {
    let caption: String
    let value: String
    var color: Color = Neon.amber
    var digits = 10

    private var padded: String {
        let cleaned = value.uppercased().map { $0 == " " ? "!" : $0 }
        let text = String(cleaned.prefix(digits))
        return text + String(repeating: "!", count: max(0, digits - text.count))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            PlateLabel(text: caption)
            ZStack(alignment: .leading) {
                Text(String(repeating: "~", count: digits))
                    .foregroundStyle(color.opacity(0.09))
                Text(padded)
                    .foregroundStyle(color)
                    .shadow(color: color.opacity(0.7), radius: 2.5)
            }
            .font(Neon.segment(18))
            .lineLimit(1)
            .fixedSize()
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 3).fill(Color.black))
            .overlay(RoundedRectangle(cornerRadius: 3).strokeBorder(Neon.line, lineWidth: 1))
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(caption): \(value)")
    }
}
