// Copyright (c) 2026 The TOTEM ZMK Contributors
// SPDX-License-Identifier: MIT

import AppKit
import Carbon
import Carbon.HIToolbox

/// Pure model behind the hotkey-recording sheet, unit-testable without a
/// live window: the panel feeds it synthesized `NSEvent.ModifierFlags` and a
/// key code; it owns validation, Carbon mask translation, and display text.
public final class HotkeyRecorderModel {

    /// Default toggle hotkey: Cmd+Shift+K (keyCode 40).
    public static let defaultModifiers: UInt32 = UInt32(cmdKey | shiftKey)
    public static let defaultKeyCode: UInt32 = 40

    public private(set) var modifiers: UInt32 = 0
    public private(set) var keyCode: UInt32 = 0

    public init() {}

    /// A chord is recordable only when at least one modifier is held; a bare
    /// key press would swallow normal typing.
    public var isRecordable: Bool { modifiers != 0 }

    /// Record a chord. Returns false (and changes nothing) when the event
    /// carries no modifier, so a stray unmodified key press cannot clobber
    /// a previously recorded chord.
    @discardableResult
    public func record(nseventMods: NSEvent.ModifierFlags, keyCode: UInt16) -> Bool {
        let carbon = Self.carbonModifiers(from: nseventMods)
        guard carbon != 0 else { return false }
        modifiers = carbon
        self.keyCode = UInt32(keyCode)
        return true
    }

    /// Translate AppKit modifier flags to the Carbon mask RegisterEventHotKey wants.
    public static func carbonModifiers(from flags: NSEvent.ModifierFlags) -> UInt32 {
        var c: UInt32 = 0
        if flags.contains(.command) { c |= UInt32(cmdKey) }
        if flags.contains(.shift)   { c |= UInt32(shiftKey) }
        if flags.contains(.option)  { c |= UInt32(optionKey) }
        if flags.contains(.control) { c |= UInt32(controlKey) }
        return c
    }

    /// Human-readable chord, e.g. "⌘⇧K". `keyLabel` is resolved by the caller
    /// (Carbon UCKeyTranslate is a UI concern; the model stays testable).
    public func displayString(keyLabel: String) -> String {
        Self.modifierPrefix(modifiers) + keyLabel
    }

    /// Modifier symbols for a live Carbon mask, e.g. "⌃⌥⇧⌘". Empty when no
    /// modifier is held. The panel shows this on every flagsChanged so the
    /// user sees each modifier as they build the chord, not only at the end.
    public static func modifierPrefix(_ carbon: UInt32) -> String {
        var parts = ""
        if carbon & UInt32(controlKey) != 0 { parts += "⌃" }
        if carbon & UInt32(optionKey)  != 0 { parts += "⌥" }
        if carbon & UInt32(shiftKey)   != 0 { parts += "⇧" }
        if carbon & UInt32(cmdKey)      != 0 { parts += "⌘" }
        return parts
    }
}

/// First-responder view that swallows every keyDown. While the recorder
/// sheet is key this view is the key target, so every chord lands here even
/// ones that would otherwise be menu key equivalents.
public class HotkeyKeyCatcherView: NSView {
    public var onKey: ((NSEvent) -> Void)?

    override public var acceptsFirstResponder: Bool { true }

    override public func keyDown(with event: NSEvent) {
        onKey?(event)
    }

    override public func performKeyEquivalent(with event: NSEvent) -> Bool {
        onKey?(event)
        return true
    }
}
