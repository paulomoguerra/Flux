import AppKit
import SwiftUI
import Testing
@testable import Flux

@Suite struct GuideTests {
    @Test func followUpNeedsTheSameControl() async {
        let attach = Screen.Control(row: 2, role: "Button", label: "Anexar", frame: CGRect(x: 25, y: 10, width: 42, height: 23))
        let send = Screen.Control(row: 2, role: "Button", label: "Enviar")
        let moved = Screen.Control(row: 8, role: "Button", label: "Anexar")
        let page = Screen(controls: [send, moved])
        #expect(page.refreshed(attach) == moved)
        #expect(Screen(controls: [send]).refreshed(attach) == nil)
        #expect(Screen(controls: [moved, moved]).refreshed(attach) == nil)
        #expect(Screen(controls: [.init(row: 2, role: "Button", label: "Anexar", isEnabled: false)]).refreshed(attach) == nil)
        #expect(Guide.pressPrevious("clica nele") && Guide.pressPrevious("click it"))
        #expect(!Guide.pressPrevious("não clica nele") && !Guide.pressPrevious("clica nele e envia"))
        #expect(await SystemBrain.way(to: "botao de anexar", question: "onde fica o botão de anexar?", screen: page) == [moved])
    }

    @Test func aDirectionInAStatementIsNotAPress() {
        let heard = QuickCommand.read("Tudo bem, vou lá para cima.") { _ in nil }
        #expect(heard.commands.isEmpty)
        #expect(SystemBrain.obviousRoute(heard.rest) == .question)
        #expect(SystemBrain.obviousRoute("vou lá para cima") == .question)
    }

    @Test(arguments: [
        ("Onde fica o Bluetooth?", "bluetooth"), ("Flux, me mostra onde tá o botão de anexar", "botao de anexar"), ("cadê o menu de formatação?", "menu de formatacao"),
        ("Como eu chego em Data e Hora?", "data e hora"), ("onde eu clico pra salvar?", "salvar"), ("como eu mudo o idioma?", "idioma"), ("where is the save button?", "save button"),
        ("quem mora em Paris?", nil), ("abre o Safari", nil), ("onde você nasceu", nil), ("como vai você?", nil),
    ] as [(String, String?)])
    func questionsAboutAPlace(asked: String, target: String?) { #expect(Guide.target(in: asked) == target) }

    @Test(arguments: [("clica na estrela amarela", "estrela amarela"), ("aperta o ícone de engrenagem", "icone de engrenagem"), ("frita um ovo", nil), ("abre a porta", nil)] as [(String, String?)])
    func onlyPressesAreLookedForOnAPicture(order: String, target: String?) { #expect(Guide.visualTarget(in: order) == target) }

    @Test func aPointIsReadOnlyWhenItIsOne() {
        #expect(Eyes.point(in: "[845, 128]") == CGPoint(x: 0.845, y: 0.128))
        #expect(Eyes.point(in: "I cannot find it") == nil)
        #expect(Eyes.point(in: "[1200, 50]") == nil)
        #expect(Eyes.point(in: "[1, 2, 3]") == nil)
    }

    @Test(arguments: [(CGRect(x: 300, y: 10, width: 50, height: 20), CGRect(x: 0, y: 10, width: 50, height: 20)), (CGRect(x: 0, y: 300, width: 50, height: 20), CGRect(x: 0, y: 0, width: 50, height: 20)),
                      (CGRect(x: 0, y: 0, width: 50, height: 20), CGRect(x: 200, y: 60, width: 50, height: 20))])
    func theArrowEndsJustOutsideTheNextRing(from: CGRect, to: CGRect) {
        let end = MarkLayer.arrow(from: from, to: to).currentPoint ?? .zero
        let distance = max(max(to.minX - end.x, end.x - to.maxX), max(to.minY - end.y, end.y - to.maxY))
        #expect(distance > 0 && distance < 16)
    }

    /// Set TEST_RUNNER_FLUX_PICTURE=/path.png to look at the marks.
    @MainActor @Test(.enabled(if: ProcessInfo.processInfo.environment["FLUX_PICTURE"] != nil))
    func picture() throws {
        func scene(_ dark: Bool) -> some View {
            ZStack(alignment: .topLeading) {
                Color(dark ? NSColor(white: 0.16, alpha: 1) : NSColor(white: 0.98, alpha: 1))
                MarkLayer(marks: [Mark(frame: CGRect(x: 40, y: 150, width: 130, height: 28), label: "Geral"), Mark(frame: CGRect(x: 260, y: 60, width: 300, height: 34), label: "Data e Hora")], size: CGSize(width: 620, height: 300), finished: true)
                MarkLayer(marks: [Mark(frame: CGRect(x: 570, y: 250, width: 36, height: 36), label: "lixeira")], size: CGSize(width: 620, height: 300), finished: true)
            }.frame(width: 620, height: 300)
        }
        let renderer = ImageRenderer(content: HStack(spacing: 0) { scene(false); scene(true) })
        renderer.scale = 2
        let image = try #require(renderer.cgImage)
        try NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: ProcessInfo.processInfo.environment["FLUX_PICTURE"]!))
    }
}
