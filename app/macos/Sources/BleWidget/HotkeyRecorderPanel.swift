// Copyright (c) 2026 The TOTEM ZMK Contributors
// SPDX-License-Identifier: MIT

import AppKit
import Carbon
import Carbon.HIToolbox
import BleWidgetCore

/// A minimal sheet that records a single global hotkey (modifier mask +
/// key code) for opening/closing the keymap HUD.
///
/// Recording logic lives in ``HotkeyRecorderModel`` (BleWidgetCore) where it
/// is unit-testable; this panel only renders state and resolves key labels.
final class HotkeyRecorderPanel: NSPanel {

    // MARK: Subviews

    private let titleLabel: NSTextField = {
        let f = NSTextField(labelWithString: L10n.text("Hotkey_Title"))
        f.font = .systemFont(ofSize: 14, weight: .semibold)
        f.translatesAutoresizingMaskIntoConstraints = false
        return f
    }()
    private let instructionLabel: NSTextField = {
        let f = NSTextField(wrappingLabelWithString: L10n.text("Hotkey_Instruction"))
        f.font = .systemFont(ofSize: 12)
        f.textColor = .secondaryLabelColor
        f.translatesAutoresizingMaskIntoConstraints = false
        return f
    }()
    private let recordField: NSTextField = {
        let f = NSTextField()
        f.placeholderString = L10n.text("Hotkey_Placeholder")
        f.font = .monospacedSystemFont(ofSize: 15, weight: .medium)
        f.alignment = .center
        f.isEditable = false
        f.isBordered = true
        f.bezelStyle = .roundedBezel
        f.translatesAutoresizingMaskIntoConstraints = false
        return f
    }()
    private let saveButton   = NSButton(title: L10n.text("Hotkey_Save"),  target: nil, action: nil)
    private let resetButton  = NSButton(title: L10n.text("Hotkey_Reset"), target: nil, action: nil)
    private let cancelButton = NSButton(title: L10n.text("Hotkey_Cancel"), target: nil, action: nil)

    // MARK: State

    private let model = HotkeyRecorderModel()
    private let keyCatcher = HotkeyKeyCatcherView()
    private var localMonitor: Any?
    /// Label of the last recorded key (resolved from the live event's
    /// charactersIgnoringModifiers), kept so flagsChanged can re-render the
    /// full chord after modifiers are released.
    private var lastKeyLabel = ""
    var onSave: ((UInt32, UInt32) -> Void)?
    /// Fired on every close path (save / cancel / ✕). The owner re-registers
    /// the global hotkey here — it must be unregistered while recording,
    /// otherwise the chord being recorded (typically the current hotkey) is
    /// swallowed by the system hotkey handler and never reaches this panel.
    var onDismiss: (() -> Void)?

    // MARK: Init

    init() {
        super.init(
            contentRect: NSRect(x: 0, y: 0, width: 340, height: 200),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        title = L10n.text("Hotkey_WindowTitle")
        isReleasedWhenClosed = false
        buildLayout()
    }

    required init?(coder: NSCoder) { fatalError() }

    // MARK: Layout

    private func buildLayout() {
        let root = contentView!
        [titleLabel, instructionLabel, recordField, saveButton, resetButton, cancelButton].forEach {
            root.addSubview($0)
        }

        // Key-catcher covering the content behind the controls: as first
        // responder it is the reliable keyDown path; the event monitor is a
        // belt-and-braces backstop.
        keyCatcher.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(keyCatcher, positioned: .below, relativeTo: titleLabel)
        NSLayoutConstraint.activate([
            keyCatcher.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            keyCatcher.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            keyCatcher.topAnchor.constraint(equalTo: root.topAnchor),
            keyCatcher.bottomAnchor.constraint(equalTo: root.bottomAnchor),
        ])
        keyCatcher.onKey = { [weak self] event in
            self?.record(event)
        }

        saveButton.bezelStyle   = .rounded
        saveButton.keyEquivalent = "\r"
        saveButton.target = self; saveButton.action = #selector(save)
        saveButton.isEnabled = false
        saveButton.translatesAutoresizingMaskIntoConstraints = false

        resetButton.bezelStyle = .rounded
        resetButton.target = self; resetButton.action = #selector(reset)
        resetButton.translatesAutoresizingMaskIntoConstraints = false

        cancelButton.bezelStyle = .rounded
        cancelButton.target = self; cancelButton.action = #selector(cancel)
        cancelButton.translatesAutoresizingMaskIntoConstraints = false

        NSLayoutConstraint.activate([
            titleLabel.topAnchor.constraint(equalTo: root.topAnchor, constant: 20),
            titleLabel.centerXAnchor.constraint(equalTo: root.centerXAnchor),

            instructionLabel.topAnchor.constraint(equalTo: titleLabel.bottomAnchor, constant: 8),
            instructionLabel.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 20),
            instructionLabel.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -20),

            recordField.topAnchor.constraint(equalTo: instructionLabel.bottomAnchor, constant: 14),
            recordField.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 20),
            recordField.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -20),
            recordField.heightAnchor.constraint(equalToConstant: 36),

            saveButton.topAnchor.constraint(equalTo: recordField.bottomAnchor, constant: 16),
            saveButton.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -20),
            resetButton.centerYAnchor.constraint(equalTo: saveButton.centerYAnchor),
            resetButton.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 20),
            cancelButton.centerYAnchor.constraint(equalTo: saveButton.centerYAnchor),
            cancelButton.trailingAnchor.constraint(equalTo: saveButton.leadingAnchor, constant: -8),
        ])
    }

    // MARK: Show / hide

    func present(relativeTo parentWindow: NSWindow?) {
        center()
        installLocalMonitor()
        // The app runs as .accessory and is normally inactive; a non-active
        // app cannot make a window key, and without key status neither the
        // window comes forward nor the keyDown paths fire. The user
        // explicitly opened this settings sheet, so taking focus here is the
        // right trade (the HUD is the surface that must never steal focus).
        NSApp.activate(ignoringOtherApps: true)
        if let parent = parentWindow {
            parent.addChildWindow(self, ordered: .above)
        }
        makeKeyAndOrderFront(nil)
        // The catcher must be first responder *after* the window is key,
        // otherwise makeKeyAndOrderFront installs the default responder.
        DispatchQueue.main.async { [weak self] in
            self?.makeFirstResponder(self?.keyCatcher)
        }
    }

    override func close() {
        removeLocalMonitor()
        onDismiss?()
        super.close()
    }

    // MARK: Key recording

    private func installLocalMonitor() {
        guard localMonitor == nil else { return }
        // keyDown records the full chord; flagsChanged gives the live
        // modifier feedback — the user sees each modifier as they build
        // the chord, not only after the whole chord completes.
        localMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .flagsChanged]) { [weak self] event in
            switch event.type {
            case .keyDown:
                self?.record(event)
            case .flagsChanged:
                self?.modifiersChanged(event)
            default:
                break
            }
            return event
        }
    }

    private func removeLocalMonitor() {
        if let m = localMonitor { NSEvent.removeMonitor(m); localMonitor = nil }
    }

    /// Live feedback on every modifier press/release: while at least one
    /// modifier is held, show the prefix plus an ellipsis; once all are
    /// released, fall back to the last fully recorded chord (or nothing).
    private func modifiersChanged(_ event: NSEvent) {
        let held = HotkeyRecorderModel.carbonModifiers(from: event.modifierFlags)
        if held != 0 {
            recordField.stringValue = HotkeyRecorderModel.modifierPrefix(held) + "…"
        } else if model.isRecordable, !lastKeyLabel.isEmpty {
            recordField.stringValue = model.displayString(keyLabel: lastKeyLabel)
        } else {
            recordField.stringValue = ""
        }
    }

    private func record(_ event: NSEvent) {
        guard model.record(nseventMods: event.modifierFlags, keyCode: event.keyCode) else { return }
        // The OS has already translated the press; charactersIgnoringModifiers
        // is the real glyph (A/B/C/D…) even with modifiers held. Only fall
        // back to UCKeyTranslate/key-code digits when it is empty.
        let glyph = event.charactersIgnoringModifiers ?? ""
        let label = glyph.isEmpty ? keyLabel(for: event.keyCode) : glyph.uppercased()
        lastKeyLabel = label
        recordField.stringValue = model.displayString(keyLabel: label)
        saveButton.isEnabled = true
    }

    // MARK: Actions

    @objc private func save() {
        guard model.isRecordable else { return }
        onSave?(model.modifiers, model.keyCode)
        close()
    }

    @objc private func reset() {
        onSave?(HotkeyRecorderModel.defaultModifiers, HotkeyRecorderModel.defaultKeyCode)
        close()
    }

    @objc private func cancel() {
        close()
    }

    // MARK: Helpers

    private func keyLabel(for keyCode: UInt16) -> String {
        let map: [UInt16: String] = [
            36:"↩", 48:"⇥", 49:"Space", 51:"⌫", 53:"Esc",
            123:"←", 124:"→", 125:"↓", 126:"↑",
        ]
        if let s = map[keyCode] { return s }
        var deadKeyState: UInt32 = 0
        var chars = [UniChar](repeating: 0, count: 4)
        var actualLen = 0
        if let kbd = TISCopyCurrentKeyboardInputSource()?.takeRetainedValue() {
            let layoutDataRef = TISGetInputSourceProperty(kbd, kTISPropertyUnicodeKeyLayoutData)
            if let layoutData = layoutDataRef {
                let layoutPtr = unsafeBitCast(layoutData, to: UnsafePointer<UCKeyboardLayout>.self)
                UCKeyTranslate(layoutPtr, keyCode, UInt16(kUCKeyActionDown), 0, UInt32(LMGetKbdType()),
                               OptionBits(kUCKeyTranslateNoDeadKeysBit),
                               &deadKeyState, 4, &actualLen, &chars)
            }
        }
        if actualLen > 0 {
            return String(utf16CodeUnits: chars, count: actualLen).uppercased()
        }
        return "Key\(keyCode)"
    }
}
