// Copyright (c) 2026 The TOTEM ZMK Contributors
// SPDX-License-Identifier: MIT

import XCTest
import AppKit
import Carbon
import Carbon.HIToolbox
@testable import BleWidgetCore

final class HotkeyRecorderModelTests: XCTestCase {

    func testInitialStateNotRecordable() {
        let m = HotkeyRecorderModel()
        XCTAssertFalse(m.isRecordable)
        XCTAssertEqual(m.modifiers, 0)
        XCTAssertEqual(m.keyCode, 0)
    }

    func testBareKeyPressIgnored() {
        let m = HotkeyRecorderModel()
        let recorded = m.record(nseventMods: [], keyCode: 40)
        XCTAssertFalse(recorded)
        XCTAssertFalse(m.isRecordable)
        XCTAssertEqual(m.modifiers, 0)
    }

    func testBareKeyPressDoesNotClobberExistingChord() {
        let m = HotkeyRecorderModel()
        m.record(nseventMods: [.command, .shift], keyCode: 40)
        let before = (m.modifiers, m.keyCode)
        m.record(nseventMods: [], keyCode: 50)
        XCTAssertEqual(m.modifiers, before.0)
        XCTAssertEqual(m.keyCode, before.1)
    }

    func testCmdShiftRecorded() {
        let m = HotkeyRecorderModel()
        let ok = m.record(nseventMods: [.command, .shift], keyCode: 40)
        XCTAssertTrue(ok)
        XCTAssertTrue(m.isRecordable)
        XCTAssertEqual(m.modifiers, UInt32(cmdKey | shiftKey))
        XCTAssertEqual(m.keyCode, 40)
    }

    func testOptionControlRecorded() {
        let m = HotkeyRecorderModel()
        m.record(nseventMods: [.option, .control], keyCode: 32)
        XCTAssertEqual(m.modifiers, UInt32(optionKey | controlKey))
        XCTAssertEqual(m.keyCode, 32)
    }

    func testAllModifiersRecorded() {
        let m = HotkeyRecorderModel()
        m.record(nseventMods: [.command, .shift, .option, .control], keyCode: 5)
        XCTAssertEqual(m.modifiers, UInt32(cmdKey | shiftKey | optionKey | controlKey))
    }

    func testDisplayStringCmdShift() {
        let m = HotkeyRecorderModel()
        m.record(nseventMods: [.command, .shift], keyCode: 40)
        let s = m.displayString(keyLabel: "K")
        XCTAssertEqual(s, "⇧⌘K")
    }

    func testDisplayStringOptionControl() {
        let m = HotkeyRecorderModel()
        m.record(nseventMods: [.option, .control], keyCode: 32)
        let s = m.displayString(keyLabel: "U")
        XCTAssertEqual(s, "⌃⌥U")
    }

    func testDisplayStringAllModifiers() {
        let m = HotkeyRecorderModel()
        m.record(nseventMods: [.command, .shift, .option, .control], keyCode: 1)
        let s = m.displayString(keyLabel: "X")
        XCTAssertEqual(s, "⌃⌥⇧⌘X")
    }

    func testDisplayStringEmptyBeforeRecord() {
        let m = HotkeyRecorderModel()
        let s = m.displayString(keyLabel: "K")
        XCTAssertEqual(s, "K")
    }

    func testDefaultConstants() {
        XCTAssertEqual(HotkeyRecorderModel.defaultModifiers, UInt32(cmdKey | shiftKey))
        XCTAssertEqual(HotkeyRecorderModel.defaultKeyCode, 40)
    }

    func testCarbonModifiersCmd() {
        let c = HotkeyRecorderModel.carbonModifiers(from: .command)
        XCTAssertEqual(c, UInt32(cmdKey))
    }

    func testCarbonModifiersShift() {
        let c = HotkeyRecorderModel.carbonModifiers(from: .shift)
        XCTAssertEqual(c, UInt32(shiftKey))
    }

    func testCarbonModifiersOption() {
        let c = HotkeyRecorderModel.carbonModifiers(from: .option)
        XCTAssertEqual(c, UInt32(optionKey))
    }

    func testCarbonModifiersControl() {
        let c = HotkeyRecorderModel.carbonModifiers(from: .control)
        XCTAssertEqual(c, UInt32(controlKey))
    }

    func testCarbonModifiersNone() {
        let c = HotkeyRecorderModel.carbonModifiers(from: [])
        XCTAssertEqual(c, 0)
    }

    func testCarbonModifiersCapsLockIgnored() {
        let c = HotkeyRecorderModel.carbonModifiers(from: .capsLock)
        XCTAssertEqual(c, 0, "capsLock alone must yield 0 so it cannot be recorded")
    }

    func testRecordOverwritesPreviousChord() {
        let m = HotkeyRecorderModel()
        m.record(nseventMods: [.command], keyCode: 40)
        m.record(nseventMods: [.option], keyCode: 32)
        XCTAssertEqual(m.modifiers, UInt32(optionKey))
        XCTAssertEqual(m.keyCode, 32)
    }

    // MARK: - KeyCatcher view (synthetic NSEvent end-to-end)

    private func synthKeyEvent(mods: NSEvent.ModifierFlags, keyCode: UInt16) -> NSEvent {
        NSEvent.keyEvent(
            with: .keyDown,
            location: .zero,
            modifierFlags: mods,
            timestamp: 0,
            windowNumber: 0,
            context: nil,
            characters: "",
            charactersIgnoringModifiers: "",
            isARepeat: false,
            keyCode: keyCode
        )!
    }

    /// The panel feeds the catcher; the catcher must forward the event, and
    /// the model must translate it into a recordable chord — this is the
    /// exact path a real key press takes inside the recorder sheet.
    func testCatcherKeyDownRecordsChord() {
        let catcher = HotkeyKeyCatcherView()
        let model = HotkeyRecorderModel()
        catcher.onKey = { model.record(nseventMods: $0.modifierFlags, keyCode: $0.keyCode) }

        catcher.keyDown(with: synthKeyEvent(mods: [.command, .shift], keyCode: 40))

        XCTAssertTrue(model.isRecordable)
        XCTAssertEqual(model.modifiers, UInt32(cmdKey | shiftKey))
        XCTAssertEqual(model.keyCode, 40)
        XCTAssertEqual(model.displayString(keyLabel: "K"), "⇧⌘K")
    }

    /// Chords like Cmd+Shift+K arrive as key equivalents, not plain keyDown;
    /// performKeyEquivalent must forward them too (this was the original
    /// "pressing keys does nothing" bug: the chord never reached the model).
    func testCatcherKeyEquivalentRecordsChord() {
        let catcher = HotkeyKeyCatcherView()
        let model = HotkeyRecorderModel()
        catcher.onKey = { model.record(nseventMods: $0.modifierFlags, keyCode: $0.keyCode) }

        let handled = catcher.performKeyEquivalent(
            with: synthKeyEvent(mods: [.command, .shift], keyCode: 40)
        )

        XCTAssertTrue(handled)
        XCTAssertTrue(model.isRecordable)
        XCTAssertEqual(model.keyCode, 40)
    }

    /// A bare key press through the catcher must leave the model untouched.
    func testCatcherBareKeyDoesNotRecord() {
        let catcher = HotkeyKeyCatcherView()
        let model = HotkeyRecorderModel()
        catcher.onKey = { model.record(nseventMods: $0.modifierFlags, keyCode: $0.keyCode) }

        catcher.keyDown(with: synthKeyEvent(mods: [], keyCode: 40))

        XCTAssertFalse(model.isRecordable)
    }

    /// The catcher must accept first responder status — otherwise the window
    /// routes key events to the default content view and nothing records.
    func testCatcherAcceptsFirstResponder() {
        XCTAssertTrue(HotkeyKeyCatcherView().acceptsFirstResponder)
    }
}
