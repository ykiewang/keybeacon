// Copyright (c) 2026 The TOTEM ZMK Contributors
// SPDX-License-Identifier: MIT

import AppKit
import BleWidgetCore

/// A frameless, translucent HUD that shows the physical keymap. It is designed
/// to feel like a keyboard lying on glass on the desktop, not a document window.
///
/// Visual contract:
///   * No title bar, close/min/zoom buttons, or scroll bars.
///   * Background: `NSVisualEffectView` with `.hudWindow` material — follows
///     the system appearance (light frosted / dark frosted).
///   * Layer selector: a row of pill-shaped segments at the top.
///   * Keyboard: `KeymapView`, auto-sized to its content, centred.
///   * Border: a continuous 1 pt stroke drawn around the board outline, sitting
///     outside individual key caps, so the whole cluster reads as one keyboard.
///
/// Interaction contract:
///   * Drag anywhere on the window body to reposition.
///   * Esc hides the panel; the menu-bar action shows it again.
///   * Position persists in `AppSettings` by screen ID.
final class KeymapPanel: NSPanel {

    // MARK: Subviews

    private let fx: NSVisualEffectView = {
        let v = NSVisualEffectView()
        v.material = .hudWindow
        v.blendingMode = .behindWindow
        v.state = .active
        v.wantsLayer = true
        v.layer?.cornerRadius = 14
        v.layer?.masksToBounds = true
        v.translatesAutoresizingMaskIntoConstraints = false
        return v
    }()

    private let segmentedControl = NSSegmentedControl()
    private let keymapView = KeymapView(frame: .zero)
    private let placeholder: NSTextField = {
        let f = NSTextField(labelWithString: "")
        f.alignment = .center
        f.font = .systemFont(ofSize: 14, weight: .regular)
        f.textColor = .secondaryLabelColor
        f.translatesAutoresizingMaskIntoConstraints = false
        return f
    }()

    // MARK: State

    private var snapshot: KeymapSnapshot?
    private var currentLayer = 0
    private let settings = AppSettings()

    // MARK: Init

    init() {
        super.init(
            contentRect: NSRect(x: 0, y: 0, width: 760, height: 400),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        isOpaque = false
        backgroundColor = .clear
        level = .floating
        isMovableByWindowBackground = true
        collectionBehavior = [.canJoinAllSpaces, .stationary]
        hasShadow = true

        buildLayout()
        showPlaceholder(L10n.text("Keymap_NoData"))
    }

    required init?(coder: NSCoder) { fatalError() }

    // MARK: Layout

    private func buildLayout() {
        let root = NSView(frame: .zero)
        root.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(fx)
        NSLayoutConstraint.activate([
            fx.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            fx.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            fx.topAnchor.constraint(equalTo: root.topAnchor),
            fx.bottomAnchor.constraint(equalTo: root.bottomAnchor),
        ])

        // Layer selector
        segmentedControl.segmentStyle = .capsule
        segmentedControl.trackingMode = .selectOne
        segmentedControl.target = self
        segmentedControl.action = #selector(layerChanged(_:))
        segmentedControl.translatesAutoresizingMaskIntoConstraints = false
        fx.addSubview(segmentedControl)

        // Keymap
        keymapView.translatesAutoresizingMaskIntoConstraints = false
        fx.addSubview(keymapView)

        // Placeholder
        fx.addSubview(placeholder)

        NSLayoutConstraint.activate([
            segmentedControl.topAnchor.constraint(equalTo: fx.topAnchor, constant: 10),
            segmentedControl.centerXAnchor.constraint(equalTo: fx.centerXAnchor),
            segmentedControl.heightAnchor.constraint(equalToConstant: 22),

            keymapView.topAnchor.constraint(equalTo: segmentedControl.bottomAnchor, constant: 8),
            keymapView.leadingAnchor.constraint(equalTo: fx.leadingAnchor),
            keymapView.trailingAnchor.constraint(equalTo: fx.trailingAnchor),
            keymapView.bottomAnchor.constraint(equalTo: fx.bottomAnchor),

            placeholder.centerXAnchor.constraint(equalTo: fx.centerXAnchor),
            placeholder.centerYAnchor.constraint(equalTo: fx.centerYAnchor),
        ])

        contentView = root
    }

    // MARK: Placeholder helpers

    private func showPlaceholder(_ text: String) {
        placeholder.stringValue = text
        placeholder.isHidden = false
        keymapView.isHidden = true
        segmentedControl.isHidden = true
    }

    private func hidePlaceholder() {
        placeholder.isHidden = true
        keymapView.isHidden = false
        segmentedControl.isHidden = false
    }

    // MARK: Public API (called from AppDelegate)

    func showPlaceholderLoading() { showPlaceholder(L10n.text("Keymap_Loading")) }
    func markDisconnected() { showPlaceholder(L10n.text("Keymap_Disconnected")) }
    func showUnsupported() { showPlaceholder(L10n.text("Keymap_Unsupported")) }

    func update(snapshot: KeymapSnapshot) {
        self.snapshot = snapshot
        currentLayer = min(currentLayer, max(0, snapshot.bindings.count - 1))

        let names = snapshot.meta.layerNames
        let count = Int(snapshot.meta.layerCount)
        segmentedControl.segmentCount = count
        for i in 0..<count {
            let title = i < names.count && !names[i].isEmpty ? names[i] : "L\(i)"
            segmentedControl.setLabel(title, forSegment: i)
        }
        segmentedControl.selectedSegment = currentLayer
        renderCurrentLayer()
    }

    func highlightLayer(_ index: Int) {
        guard let snapshot, snapshot.bindings.indices.contains(index) else { return }
        for i in 0..<segmentedControl.segmentCount {
            let raw = segmentedControl.label(forSegment: i) ?? ""
            let clean = raw.trimmingCharacters(in: CharacterSet(charactersIn: "● "))
            segmentedControl.setLabel(index == i ? "● \(clean)" : clean, forSegment: i)
        }
    }

    // MARK: Rendering

    private func renderCurrentLayer() {
        guard let snapshot, snapshot.bindings.indices.contains(currentLayer) else {
            showPlaceholder(L10n.text("Keymap_NoData"))
            return
        }
        hidePlaceholder()
        keymapView.update(snapshot: snapshot, layer: currentLayer)

        let size = keymapView.intrinsicContentSize
        let segH: CGFloat = 22 + 10 + 8
        let newSize = NSSize(width: max(size.width, 400), height: size.height + segH)
        setContentSize(newSize)
        keymapView.frame = NSRect(origin: .zero, size: size)
        keymapView.needsDisplay = true
    }

    @objc private func layerChanged(_ sender: NSSegmentedControl) {
        currentLayer = sender.selectedSegment
        renderCurrentLayer()
    }

    // MARK: Keyboard: Esc hides

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 {
            orderOut(nil)
        } else {
            super.keyDown(with: event)
        }
    }

    // MARK: Position persistence

    override func orderFrontRegardless() {
        restorePosition()
        super.orderFrontRegardless()
    }

    private func screenID() -> String {
        (screen ?? NSScreen.main)?.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")]
            .flatMap { "\($0)" } ?? "main"
    }

    private func restorePosition() {
        let key = settings.positionKey(screenID: screenID())
        guard let str = settings.position(screenID: screenID()),
              let f = NSRectFromString(str) as NSRect?,
              f.width > 0 else {
            centerOnScreen(); return
        }
        setFrameOrigin(f.origin)
    }

    private func centerOnScreen() {
        guard let screen else { return }
        let sv = screen.visibleFrame
        let x = sv.minX + (sv.width - frame.width) / 2
        let y = sv.minY + (sv.height - frame.height) / 2
        setFrameOrigin(NSPoint(x: x, y: y))
    }

    override func mouseUp(with event: NSEvent) {
        super.mouseUp(with: event)
        settings.setPosition(NSStringFromRect(frame), screenID: screenID())
    }
}
