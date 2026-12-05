// Copyright (c) 2026 The TOTEM ZMK Contributors
// SPDX-License-Identifier: MIT

import AppKit
import BleWidgetCore

/// A frameless translucent HUD showing the physical keymap, meant to be *glanced
/// at* while typing — a cheat sheet, not a document.
///
/// ## Why it works the way it does
///
/// The user opens this precisely because they cannot remember the layout, so it
/// must not ask them to remember anything extra:
///
///   * **Toggle, not show.** The global hotkey flips visibility. One chord
///     opens it, the same chord closes it. No Esc to discover, no close button.
///   * **No focus stealing.** The panel never activates the app and is
///     non-activating, so the user keeps typing in their editor while the HUD
///     is up. (An earlier build called `NSApp.activate` to make Esc work; that
///     stole the caret and was the wrong trade.)
///   * **Layers follow the keyboard.** The firmware reports the live layer, so
///     the keyboard's own layer keys page this panel. The user never clicks
///     unless they deliberately want to study a layer they are not holding —
///     a click pins it, and the next open resumes following.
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
    private let liveBadge: NSTextField = {
        let f = NSTextField(labelWithString: "")
        f.font = .systemFont(ofSize: 10, weight: .medium)
        f.textColor = .secondaryLabelColor
        f.isHidden = true
        f.translatesAutoresizingMaskIntoConstraints = false
        return f
    }()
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
    private var selection = KeymapLayerSelection()
    private let settings = AppSettings()
    private var isPinnedByUser = false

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
        // A HUD must never take focus from the app the user is typing in.
        becomesKeyOnlyIfNeeded = true

        buildLayout()
        showPlaceholder(L10n.text("Keymap_NoData"))
    }

    required init?(coder: NSCoder) { fatalError() }

    /// Never become key: the whole point is to sit on top while the user keeps
    /// typing elsewhere. Dragging still works via `isMovableByWindowBackground`.
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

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

        segmentedControl.segmentStyle = .capsule
        segmentedControl.trackingMode = .selectOne
        segmentedControl.target = self
        segmentedControl.action = #selector(layerChanged(_:))
        segmentedControl.translatesAutoresizingMaskIntoConstraints = false
        fx.addSubview(segmentedControl)

        keymapView.translatesAutoresizingMaskIntoConstraints = false
        fx.addSubview(keymapView)
        fx.addSubview(liveBadge)
        fx.addSubview(placeholder)

        NSLayoutConstraint.activate([
            segmentedControl.topAnchor.constraint(equalTo: fx.topAnchor, constant: 10),
            segmentedControl.centerXAnchor.constraint(equalTo: fx.centerXAnchor),
            segmentedControl.heightAnchor.constraint(equalToConstant: 22),

            liveBadge.leadingAnchor.constraint(equalTo: segmentedControl.trailingAnchor, constant: 8),
            liveBadge.centerYAnchor.constraint(equalTo: segmentedControl.centerYAnchor),
            liveBadge.trailingAnchor.constraint(lessThanOrEqualTo: fx.trailingAnchor, constant: -12),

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
        liveBadge.isHidden = true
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

    /// Called every time the HUD is opened. A previous pin must not survive, or
    /// the panel would appear stuck on a layer the user forgot they pinned.
    func prepareForPresentation(liveLayer: Int) {
        selection.reset(live: liveLayer)
        isPinnedByUser = false
    }

    /// The keyboard reported a new active layer. Auto-follows unless the user
    /// pinned a layer by clicking a chip.
    func updateLiveLayer(_ index: Int, name: String?) {
        guard let snapshot else { return }
        selection.updateLive(index, layerCount: Int(snapshot.meta.layerCount))
        if selection.selected < segmentedControl.segmentCount {
            segmentedControl.selectedSegment = selection.selected
        }
        updateLiveBadge(name: name)
        if !isPinnedByUser { renderCurrentLayer() }
    }

    func update(snapshot: KeymapSnapshot) {
        self.snapshot = snapshot
        selection.clamp(toLayerCount: Int(snapshot.meta.layerCount))

        let names = snapshot.meta.layerNames
        let count = Int(snapshot.meta.layerCount)
        segmentedControl.segmentCount = count
        for i in 0..<count {
            let title = i < names.count && !names[i].isEmpty ? names[i] : "L\(i)"
            segmentedControl.setLabel(title, forSegment: i)
        }
        if selection.selected < count {
            segmentedControl.selectedSegment = selection.selected
        }
        updateLiveBadge(name: nil)
        renderCurrentLayer()
    }

    // MARK: Live-layer badge

    /// Shows "live: NAVI" when the display is pinned away from the live layer,
    /// so a pinned panel can never be mistaken for the current state.
    private func updateLiveBadge(name: String?) {
        guard let snapshot else { liveBadge.isHidden = true; return }
        let liveIdx = selection.live
        let names = snapshot.meta.layerNames
        let liveName = name ?? (liveIdx < names.count && !names[liveIdx].isEmpty
                                ? names[liveIdx] : "L\(liveIdx)")
        if selection.isShowingLive {
            liveBadge.isHidden = true
        } else {
            liveBadge.isHidden = false
            liveBadge.stringValue = L10n.format("Keymap_LiveLayer", liveName)
        }
    }

    // MARK: Rendering

    private func renderCurrentLayer() {
        guard let snapshot,
              snapshot.bindings.indices.contains(selection.selected) else {
            showPlaceholder(L10n.text("Keymap_NoData"))
            return
        }
        hidePlaceholder()
        keymapView.update(snapshot: snapshot, layer: selection.selected)

        let size = keymapView.intrinsicContentSize
        let chrome: CGFloat = 22 + 10 + 8
        setContentSize(NSSize(width: max(size.width, 400), height: size.height + chrome))
        keymapView.frame = NSRect(origin: .zero, size: size)
        keymapView.needsDisplay = true
    }

    /// A click pins the layer: the user is deliberately studying a layer they
    /// are not holding, so incoming live-layer notifies must not yank it away.
    @objc private func layerChanged(_ sender: NSSegmentedControl) {
        guard let snapshot else { return }
        let idx = sender.selectedSegment
        selection.pin(to: idx, layerCount: Int(snapshot.meta.layerCount))
        isPinnedByUser = true
        updateLiveBadge(name: nil)
        renderCurrentLayer()
    }

    // MARK: Position persistence

    private func screenID() -> String {
        (screen ?? NSScreen.main)?.localizedName ?? "default"
    }

    private func restorePosition() {
        if let str = settings.position(screenID: screenID()),
           let rect = NSRectFromString(str) as NSRect?,
           rect.width > 0, rect.height > 0 {
            setFrameOrigin(rect.origin)
            clampToVisibleFrame()
            return
        }
        centerOnScreen()
    }

    private func clampToVisibleFrame() {
        guard let screen else { return }
        let vis = screen.visibleFrame
        var o = frame.origin
        o.x = min(max(o.x, vis.minX), max(vis.minX, vis.maxX - frame.width))
        o.y = min(min(max(o.y, vis.minY), max(vis.minY, vis.maxY - frame.height)),
                  vis.maxY - frame.height)
        setFrameOrigin(o)
    }

    private func centerOnScreen() {
        guard let screen else { return }
        let sv = screen.visibleFrame
        setFrameOrigin(NSPoint(x: sv.minX + (sv.width - frame.width) / 2,
                               y: sv.minY + (sv.height - frame.height) / 2))
    }

    override func orderFrontRegardless() {
        restorePosition()
        super.orderFrontRegardless()
    }

    override func mouseUp(with event: NSEvent) {
        super.mouseUp(with: event)
        settings.setPosition(NSStringFromRect(frame), screenID: screenID())
    }
}
