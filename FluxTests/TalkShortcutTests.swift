import Carbon.HIToolbox
import CoreGraphics
import Foundation
import Testing
@testable import Flux

@MainActor @Suite struct TalkShortcutTests {
    @Test func savedChoiceFromOlderVersionsCarriesOver() {
        #expect(TalkShortcut.migrating("ctrl-opt-space") == .keys(keyCode: 49, modifiers: UInt32(controlKey | optionKey)))
        #expect(TalkShortcut.migrating("f5") == .keys(keyCode: 96, modifiers: 0))
        #expect(TalkShortcut.migrating("nonsense") == nil)
    }

    @Test(arguments: [TalkShortcut.keys(keyCode: 97, modifiers: 0), .modifier(keyCode: 61), .mouse(button: 3), .media(key: 0)])
    func everyKindSurvivesSaving(_ shortcut: TalkShortcut) throws {
        #expect(try JSONDecoder().decode(TalkShortcut.self, from: JSONEncoder().encode(shortcut)) == shortcut)
    }

    @Test func titlesReadLikeTheKeyboard() {
        #expect(TalkShortcut.standard.title == "⌥ Space")
        #expect(TalkShortcut.modifier(keyCode: 61).title == "Right ⌥")
        #expect(TalkShortcut.mouse(button: 2).title == "Middle mouse button")
    }

    @Test func keysThatLoseTheirJobSaySo() {
        for keyCode: UInt32 in [0, 3, 49, 53] { #expect(TalkShortcut.keys(keyCode: keyCode, modifiers: 0).sideEffect != nil) }
        #expect(TalkShortcut.keys(keyCode: 8, modifiers: UInt32(cmdKey)).sideEffect != nil)
        #expect(TalkShortcut.keys(keyCode: 97, modifiers: 0).sideEffect == nil)
        #expect(TalkShortcut.standard.sideEffect == nil)
    }

    @Test func mediaKeysAreReadFromTheSystemEvent() throws {
        let press = try #require(TalkShortcut.mediaKey(subtype: 8, data1: 16 << 16 | 0x0A00))
        #expect(press == (key: 16, down: true, repeated: false))
        #expect(TalkShortcut.mediaKey(subtype: 8, data1: 16 << 16 | 0x0B00)?.down == false)
        #expect(TalkShortcut.mediaKey(subtype: 7, data1: 16 << 16 | 0x0A00) == nil)
    }
}

@MainActor @Suite(.serialized) struct InputWatchTests {
    private let rightOptionDown = CGEventFlags(rawValue: CGEventFlags.maskAlternate.rawValue | 0x40)
    private let leftOptionDown = CGEventFlags(rawValue: CGEventFlags.maskAlternate.rawValue | 0x20)

    private func watching(_ shortcut: TalkShortcut) -> (InputWatch, () -> [String]) {
        let watch = InputWatch()
        var events: [String] = []
        watch.onTalkDown = { events.append("down") }
        watch.onTalkUp = { events.append("up") }
        watch.onTalkCancel = { events.append("cancel") }
        watch.onEscapeTwice = { events.append("escape") }
        watch.follow(shortcut: shortcut, watchEscape: true)
        return (watch, { events })
    }

    @Test func aLoneModifierIsHeldAndReleased() {
        let (watch, events) = watching(.modifier(keyCode: 61))
        watch.handle(.flagsChanged, keyCode: 61, button: 0, flags: rightOptionDown)
        watch.handle(.flagsChanged, keyCode: 61, button: 0, flags: [])
        #expect(events() == ["down", "up"])
    }

    @Test func typingWithTheModifierCancels() {
        let (watch, events) = watching(.modifier(keyCode: 61))
        watch.handle(.flagsChanged, keyCode: 61, button: 0, flags: rightOptionDown)
        watch.handle(.keyDown, keyCode: 14, button: 0, flags: rightOptionDown)
        watch.handle(.flagsChanged, keyCode: 61, button: 0, flags: [])
        #expect(events() == ["down", "cancel"])
    }

    @Test func theOtherSideOfTheSameModifierIsNotTheShortcut() {
        let (watch, events) = watching(.modifier(keyCode: 61))
        watch.handle(.flagsChanged, keyCode: 58, button: 0, flags: leftOptionDown)
        watch.handle(.flagsChanged, keyCode: 58, button: 0, flags: [])
        #expect(events().isEmpty)
    }

    @Test func onlyTheChosenMouseButtonTalks() {
        let (watch, events) = watching(.mouse(button: 3))
        watch.handle(.otherMouseDown, keyCode: 0, button: 2, flags: [])
        watch.handle(.otherMouseDown, keyCode: 0, button: 3, flags: [])
        watch.handle(.otherMouseUp, keyCode: 0, button: 3, flags: [])
        #expect(events() == ["down", "up"])
    }

    @Test func aHeldMediaKeyTalksOnce() {
        let (watch, events) = watching(.media(key: 16))
        watch.handleMedia(key: 16, down: true, repeated: true)
        watch.handleMedia(key: 16, down: true)
        watch.handleMedia(key: 16, down: true)
        watch.handleMedia(key: 0, down: true)
        watch.handleMedia(key: 16, down: false)
        #expect(events() == ["down", "up"])
    }

    @Test func capsLockIsHeldAndReleased() {
        let (watch, events) = watching(.modifier(keyCode: TalkShortcut.capsLock))
        watch.handleCapsLock(down: true)
        watch.handle(.flagsChanged, keyCode: 57, button: 0, flags: .maskAlphaShift)
        watch.handleCapsLock(down: false)
        #expect(events() == ["down", "up"])
    }

    @Test func escapeTwiceCountsOnceAndPlain() {
        let (watch, events) = watching(.mouse(button: 3))
        watch.handle(.keyDown, keyCode: 53, button: 0, flags: [])
        watch.handle(.keyDown, keyCode: 53, button: 0, flags: [])
        watch.handle(.keyDown, keyCode: 53, button: 0, flags: [])
        #expect(events() == ["escape"])
    }

    @Test func holdingEscapeIsNotPressingItTwice() {
        let (watch, events) = watching(.mouse(button: 3))
        watch.handle(.keyDown, keyCode: 53, button: 0, flags: [])
        watch.handle(.keyDown, keyCode: 53, button: 0, flags: [], repeated: true)
        #expect(events().isEmpty)
    }
}
