import CoreGraphics
import Foundation
import ImageIO
import Testing
@testable import Flux

@Suite struct ClickStabilityTests {
    @Test func visionTargetIsCheckedAndClickedAtTheSameRetinaPixel() throws {
        let pixels = CGSize(width: 400, height: 240)
        let window = CGRect(x: -300, y: 70, width: 200, height: 120)
        let target = try #require(ClickStability.Location(normalized: CGPoint(x: 0.75, y: 0.25), pixels: pixels, window: window))
        #expect(target.pixel == CGPoint(x: 300, y: 60))
        #expect(target.screen == CGPoint(x: -150, y: 100))
        let before = Canvas()
        var after = before
        after.fill(300, 60, 10, 10, (0, 0, 0))
        let changed = ClickStability.matches(before: try before.png(), after: try after.png(), point: target.pixel)
        #expect(!changed)
        #expect(ClickStability.Location(normalized: CGPoint(x: 1, y: 0.5), pixels: pixels, window: window) == nil)
    }

    private typealias Colour = (UInt8, UInt8, UInt8)

    /// Drawn byte by byte, the first row at the top, so that a picture read upside down cannot pass.
    private struct Canvas {
        let width: Int, height: Int
        private(set) var bytes: [UInt8]

        init(width: Int = 400, height: Int = 240, _ colour: Colour = (245, 245, 245)) {
            self.width = width
            self.height = height
            bytes = []
            for _ in 0..<width * height { bytes += [colour.0, colour.1, colour.2, 255] }
        }

        mutating func fill(_ x: Int, _ y: Int, _ w: Int, _ h: Int, _ colour: Colour) {
            for row in max(0, y)..<min(height, y + h) {
                for column in max(0, x)..<min(width, x + w) {
                    let start = (row * width + column) * 4
                    (bytes[start], bytes[start + 1], bytes[start + 2]) = colour
                }
            }
        }

        mutating func draw(_ art: [String], at x: Int, _ y: Int, scale: Int = 2, _ colours: [Character: Colour]) {
            for (row, line) in art.enumerated() {
                for (column, mark) in line.enumerated() {
                    if let colour = colours[mark] { fill(x + column * scale, y + row * scale, scale, scale, colour) }
                }
            }
        }

        /// Every channel drifts by up to `amount`, always in the same way.
        mutating func addNoise(_ amount: Int) {
            for index in bytes.indices where index % 4 != 3 {
                bytes[index] = UInt8(clamping: Int(bytes[index]) + (index * 7919 + index / 13) % (amount * 2 + 1) - amount)
            }
        }

        func png() throws -> Data {
            let provider = try #require(CGDataProvider(data: Data(bytes) as CFData))
            let space = try #require(CGColorSpace(name: CGColorSpace.sRGB))
            let image = try #require(CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4, space: space,
                                             bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                                             provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent))
            let data = NSMutableData()
            let file = try #require(CGImageDestinationCreateWithData(data as CFMutableData, "public.png" as CFString, 1, nil))
            CGImageDestinationAddImage(file, image, nil)
            try #require(CGImageDestinationFinalize(file))
            return data as Data
        }
    }

    private static let white: Colour = (255, 255, 255), black: Colour = (0, 0, 0), blue: Colour = (0, 110, 230)
    private static let click = CGPoint(x: 200, y: 120)

    /// The Mac's arrow: dark, with a white rim.
    private static let pointer = [
        "o",
        "oo",
        "o#o",
        "o##o",
        "o###o",
        "o####o",
        "o#####o",
        "o######o",
        "o#######o",
        "o########o",
        "o#########o",
        "o######ooooo",
        "o###o##o",
        "o##oo##o",
        "o#o  o##o",
        "oo   o##o",
        "o     o##o",
        "      o##o",
        "       oo",
    ]
    private static let seven = ["#####", "    #", "   # ", "  #  ", "  #  ", "  #  ", "  #  "]
    private static let one = ["  #  ", " ##  ", "  #  ", "  #  ", "  #  ", "  #  ", " ### "]
    private static let play = ["##      ", "####    ", "######  ", "########", "########", "######  ", "####    ", "##      "]
    private static let pause = ["###  ###", "###  ###", "###  ###", "###  ###", "###  ###", "###  ###", "###  ###", "###  ###"]

    /// A window with a button of 120 by 44 under the click.
    private static func window(_ button: Colour = blue) -> Canvas {
        var canvas = Canvas()
        canvas.fill(140, 98, 120, 44, button)
        canvas.fill(170, 114, 60, 4, white)
        canvas.fill(170, 124, 40, 4, white)
        return canvas
    }

    private static func matches(_ before: Canvas, _ after: Canvas, at point: CGPoint = click) throws -> Bool {
        ClickStability.matches(before: try before.png(), after: try after.png(), point: point)
    }

    // MARK: - Still the same

    @Test func sameWindowMatches() throws {
        #expect(try Self.matches(Self.window(), Self.window()))
    }

    @Test func lightNoiseIsIgnored() throws {
        var after = Self.window()
        after.addNoise(8)
        #expect(try Self.matches(Self.window(), after))
    }

    @Test func aFewSpecksAreIgnored() throws {
        var after = Self.window()
        for x in [165, 190, 215] { after.fill(x, 105, 1, 1, Self.black) }
        #expect(try Self.matches(Self.window(), after))
    }

    @Test func changesAwayFromTheTargetAreIgnored() throws {
        var after = Self.window()
        after.fill(0, 0, 400, 60, Self.black)
        after.fill(0, 190, 400, 50, Self.blue)
        after.fill(300, 0, 100, 240, Self.black)
        #expect(try Self.matches(Self.window(), after))
    }

    @Test(arguments: [(200, 120), (160, 100), (236, 110)])
    func thePointerIsIgnored(x: Int, y: Int) throws {
        var after = Self.window()
        after.draw(Self.pointer, at: x, y, ["#": Self.black, "o": Self.white])
        #expect(try Self.matches(Self.window(), after))
        #expect(try Self.matches(after, Self.window()))
    }

    /// Over white only the dark part of the pointer shows, and over black only its rim.
    @Test(arguments: [UInt8(20), 255])
    func thePointerIsIgnoredOverAnyBackground(grey: UInt8) throws {
        let before = Canvas((grey, grey, grey))
        var after = before
        after.draw(Self.pointer, at: 200, 120, ["#": Self.black, "o": Self.white])
        #expect(try Self.matches(before, after))
    }

    @Test func theTextCursorIsIgnored() throws {
        let before = Canvas(Self.white)
        var after = before
        after.fill(200, 104, 2, 32, Self.black)
        #expect(try Self.matches(before, after))
    }

    // MARK: - Changed

    @Test func anotherButtonIsRejected() throws {
        var after = Self.window()
        after.fill(170, 110, 60, 22, Self.blue)
        after.fill(176, 112, 10, 18, Self.white)
        after.fill(196, 112, 24, 6, Self.white)
        #expect(try !Self.matches(Self.window(), after))
    }

    @Test func aMissingButtonIsRejected() throws {
        #expect(try !Self.matches(Self.window(), Canvas()))
    }

    @Test func aMovedButtonIsRejected() throws {
        var after = Canvas()
        after.fill(140, 110, 120, 44, Self.blue)
        #expect(try !Self.matches(Self.window(), after))
    }

    @Test func anotherHueOfTheSameBrightnessIsRejected() throws {
        // Both are close to 100 in grey.
        #expect(try !Self.matches(Self.window((200, 80, 0)), Self.window((0, 130, 100))))
    }

    @Test func oneDigitIsRejected() throws {
        var before = Canvas(Self.white), after = Canvas(Self.white)
        before.draw(Self.one, at: 196, 113, ["#": Self.black])
        after.draw(Self.seven, at: 196, 113, ["#": Self.black])
        #expect(try !Self.matches(before, after))
    }

    @Test func playTurnedIntoPauseIsRejected() throws {
        var before = Canvas(Self.white), after = Canvas(Self.white)
        before.draw(Self.play, at: 188, 108, scale: 3, ["#": Self.black])
        after.draw(Self.pause, at: 188, 108, scale: 3, ["#": Self.black])
        #expect(try !Self.matches(before, after))
    }

    /// As big as the pointer, but not shaped like it.
    @Test func anIconThatAppearsIsRejected() throws {
        let before = Canvas(Self.white)
        var block = before, triangle = before
        block.fill(188, 102, 24, 36, Self.black)
        for row in 0..<36 { triangle.fill(188, 102 + row, 1 + 24 * min(row, 35 - row) / 17, 1, Self.black) }
        #expect(try !Self.matches(before, block))
        #expect(try !Self.matches(before, triangle))
    }

    @Test func thePointerDoesNotHideAnotherChange() throws {
        var after = Self.window((200, 40, 40))
        after.draw(Self.pointer, at: 200, 120, ["#": Self.black, "o": Self.white])
        #expect(try !Self.matches(Self.window(), after))
    }

    // MARK: - Places

    @Test func thePointCountsFromTheTop() throws {
        let before = Canvas()
        var after = before
        after.fill(190, 20, 20, 20, Self.black)
        #expect(try !Self.matches(before, after, at: CGPoint(x: 200, y: 30)))
        #expect(try Self.matches(before, after, at: CGPoint(x: 200, y: 210)))
    }

    @Test(arguments: [CGPoint(x: 0, y: 0), CGPoint(x: 399.5, y: 0), CGPoint(x: 0, y: 239.5), CGPoint(x: 399.5, y: 239.5)])
    func cornersWork(corner: CGPoint) throws {
        let before = Canvas()
        var after = before
        after.fill(Int(corner.x) - 10, Int(corner.y) - 10, 20, 20, Self.black)
        #expect(try Self.matches(before, before, at: corner))
        #expect(try !Self.matches(before, after, at: corner))
    }

    @Test(arguments: [CGPoint(x: -1, y: 10), CGPoint(x: 10, y: -1), CGPoint(x: 400, y: 10), CGPoint(x: 10, y: 240),
                      CGPoint(x: CGFloat.nan, y: 10), CGPoint(x: 10, y: CGFloat.infinity)])
    func aPointOutsideIsRejected(point: CGPoint) throws {
        #expect(try !Self.matches(Self.window(), Self.window(), at: point))
    }

    // MARK: - Bad pictures

    @Test func anotherSizeIsRejected() throws {
        #expect(try !Self.matches(Canvas(), Canvas(width: 401)))
        #expect(try !Self.matches(Canvas(), Canvas(height: 239)))
    }

    @Test func badDataIsRejected() throws {
        let good = try Self.window().png()
        for bad in [Data(), Data("not a picture".utf8), good.prefix(good.count / 2), good.dropLast(12)] {
            #expect(!ClickStability.matches(before: bad, after: good, point: Self.click))
            #expect(!ClickStability.matches(before: good, after: bad, point: Self.click))
            #expect(!ClickStability.matches(before: bad, after: bad, point: Self.click))
        }
    }
}
