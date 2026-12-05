// Copyright (c) 2026 The TOTEM ZMK Contributors
// SPDX-License-Identifier: MIT

import AppKit
import BleWidgetCore

/// A frameless translucent HUD showing the physical keymap.
///
/// Close affordances (all three are conventional and expected):
///   * Global hotkey — same chord that opened it, fires toggleKeymapPanel()
///   * Esc — global key monitor, no focus steal required
///   * ✕ button — top-right, mouse-friendly
///
/// Layer navigation:
///   * Default: follows the keyboard's live layer via firmware notify
///   * Click a chip: pins to that layer for study; badge shows live layer
///   * Next open: resets to live layer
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

    private let closeButton: NSButton = {
        let b = NSButton(frame: NSRect(x: 0, y: 0, width: 20, height: 20))
        b.bezelStyle = .inline
        b.isBordered = false
        b.attributedTitle = NSAttributedString(
            string: "✕",
            attributes: [
                .font: NSFont.systemFont(ofSize: 12, weight: .medium),
                .foregroundColor: NSColor.secondaryLabelColor,
            ]
        )
        b.toolTip = L10n.text("Keymap_Close")
        b.translatesAutoresizingMaskIntoConstraints = false
        return b
    }()

    private let placeholder: NSTextField = {
        let f = NSTextField(labelWithString: "")
        f.alignment = .center
        f.font = .systemFont(ofSize: 14, weight: .regular)
        f.textColor = .secondaryLabelColor
        f.translatesAutoresizingMaskIntoConstraints = false
        return f
    }()

    private let sourceBadge: NSTextField = {
        let f = NSTextField(labelWithString: "")
        f.font = .systemFont(ofSize: 10, weight: .medium)
        f.textColor = .secondaryLabelColor
        f.isHidden = true
        f.translatesAutoresizingMaskIntoConstraints = false
        return f
    }()

    // MARK: State

    private var snapshot: KeymapSnapshot?
    private var selection = KeymapLayerSelection()
    private let settings = AppSettings()
    private var isPinnedByUser = false
    private var escMonitor: Any?

    /// All-layers mode: one mini board per layer, side by side in a
    /// horizontally scrollable strip (user-configurable, see KeymapViewMode).
    private let allLayersScrollView: NSScrollView = {
        let v = NSScrollView()
        v.hasVerticalScroller = false
        v.hasHorizontalScroller = true
        v.autohidesScrollers = true
        v.drawsBackground = false
        v.translatesAutoresizingMaskIntoConstraints = false
        return v
    }()
    private let allLayersStack: NSStackView = {
        let v = NSStackView()
        v.orientation = .horizontal
        v.alignment = .top
        v.spacing = 24
        v.translatesAutoresizingMaskIntoConstraints = false
        return v
    }()
    /// (title, board) pair per layer in all-layers mode.
    private var layerBoards: [(label: NSTextField, view: KeymapView)] = []

    /// Called when any close action fires (Esc, ✕ button). AppDelegate wires
    /// this to `toggleKeymapPanel` so it doesn't need to know about the panel
    /// internals.
    var onClose: (() -> Void)?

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
        becomesKeyOnlyIfNeeded = true

        buildLayout()
        showPlaceholder(L10n.text("Keymap_NoData"))
    }

    required init?(coder: NSCoder) { fatalError() }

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

        // Close button
        closeButton.target = self
        closeButton.action = #selector(closeButtonPressed)
        fx.addSubview(closeButton)

        // Layer selector
        segmentedControl.segmentStyle = .capsule
        segmentedControl.trackingMode = .selectOne
        segmentedControl.target = self
        segmentedControl.action = #selector(layerChanged(_:))
        segmentedControl.translatesAutoresizingMaskIntoConstraints = false
        fx.addSubview(segmentedControl)

        fx.addSubview(liveBadge)
        fx.addSubview(sourceBadge)

        NSLayoutConstraint.activate([
            sourceBadge.topAnchor.constraint(equalTo: fx.topAnchor, constant: 8),
            sourceBadge.leadingAnchor.constraint(equalTo: fx.leadingAnchor, constant: 12),
        ])

        keymapView.translatesAutoresizingMaskIntoConstraints = false
        fx.addSubview(keymapView)
        fx.addSubview(placeholder)

        allLayersScrollView.documentView = allLayersStack
        fx.addSubview(allLayersScrollView)

        NSLayoutConstraint.activate([
            closeButton.topAnchor.constraint(equalTo: fx.topAnchor, constant: 8),
            closeButton.trailingAnchor.constraint(equalTo: fx.trailingAnchor, constant: -10),
            closeButton.widthAnchor.constraint(equalToConstant: 20),
            closeButton.heightAnchor.constraint(equalToConstant: 20),

            segmentedControl.topAnchor.constraint(equalTo: fx.topAnchor, constant: 10),
            segmentedControl.centerXAnchor.constraint(equalTo: fx.centerXAnchor),
            segmentedControl.heightAnchor.constraint(equalToConstant: 22),
            // Keep the segment selector away from the close button.
            segmentedControl.trailingAnchor.constraint(lessThanOrEqualTo: closeButton.leadingAnchor, constant: -8),

            liveBadge.leadingAnchor.constraint(equalTo: fx.leadingAnchor, constant: 12),
            liveBadge.centerYAnchor.constraint(equalTo: segmentedControl.centerYAnchor),
            liveBadge.trailingAnchor.constraint(lessThanOrEqualTo: segmentedControl.leadingAnchor, constant: -8),

            sourceBadge.bottomAnchor.constraint(equalTo: fx.bottomAnchor, constant: -8),
            sourceBadge.leadingAnchor.constraint(equalTo: fx.leadingAnchor, constant: 12),

            keymapView.topAnchor.constraint(equalTo: segmentedControl.bottomAnchor, constant: 8),
            keymapView.leadingAnchor.constraint(equalTo: fx.leadingAnchor),
            keymapView.trailingAnchor.constraint(equalTo: fx.trailingAnchor),
            keymapView.bottomAnchor.constraint(equalTo: fx.bottomAnchor),

            allLayersScrollView.topAnchor.constraint(equalTo: segmentedControl.bottomAnchor, constant: 8),
            allLayersScrollView.leadingAnchor.constraint(equalTo: fx.leadingAnchor, constant: 8),
            allLayersScrollView.trailingAnchor.constraint(equalTo: fx.trailingAnchor, constant: -8),
            allLayersScrollView.bottomAnchor.constraint(equalTo: fx.bottomAnchor, constant: -8),

            placeholder.centerXAnchor.constraint(equalTo: fx.centerXAnchor),
            placeholder.centerYAnchor.constraint(equalTo: fx.centerYAnchor),
        ])

        contentView = root
    }

    // MARK: Global Esc monitor

    private func installEscMonitor() {
        guard escMonitor == nil else { return }
        escMonitor = NSEvent.addGlobalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, self.isVisible, event.keyCode == 53 else { return }
            self.dismiss()
        }
    }

    private func removeEscMonitor() {
        if let m = escMonitor { NSEvent.removeMonitor(m); escMonitor = nil }
    }

    override func orderFrontRegardless() {
        restorePosition()
        super.orderFrontRegardless()
        installEscMonitor()
    }

    override func orderOut(_ sender: Any?) {
        removeEscMonitor()
        super.orderOut(sender)
    }

    // MARK: Close actions

    @objc private func closeButtonPressed() { dismiss() }

    private func dismiss() {
        onClose?()
    }

    // MARK: Placeholder helpers

    private func showPlaceholder(_ text: String) {
        placeholder.stringValue = text
        placeholder.isHidden = false
        keymapView.isHidden = true
        allLayersScrollView.isHidden = true
        segmentedControl.isHidden = true
        liveBadge.isHidden = true
        sourceBadge.isHidden = true
    }

    private func hidePlaceholder() {
        placeholder.isHidden = true
        let isAll = settings.keymapViewMode == .all
        keymapView.isHidden = isAll
        allLayersScrollView.isHidden = !isAll
        segmentedControl.isHidden = isAll
    }

    // MARK: Public API

    func showPlaceholderLoading() { showPlaceholder(L10n.text("Keymap_Loading")) }
    func markDisconnected() { showPlaceholder(L10n.text("Keymap_Disconnected")) }
    func showUnsupported() { showPlaceholder(L10n.text("Keymap_Unsupported")) }

    func prepareForPresentation(liveLayer: Int) {
        selection.reset(live: liveLayer)
        isPinnedByUser = false
    }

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
        updateSourceBadge()
        if settings.keymapViewMode == .all {
            renderAllLayers()
        } else {
            renderCurrentLayer()
        }
    }

    // MARK: Live-layer badge

    private func updateSourceBadge() {
        guard let snapshot else { sourceBadge.isHidden = true; return }
        switch snapshot.layoutSource {
        case .firmware:
            sourceBadge.isHidden = true
        case .library(let entry):
            sourceBadge.isHidden = false
            sourceBadge.stringValue = L10n.format("Keymap_SourceLibrary", entry.displayName)
        case .linearUnknown:
            sourceBadge.isHidden = false
            sourceBadge.stringValue = L10n.text("Keymap_SourceUnknown")
        }
    }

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

    private func renderAllLayers() {
        guard let snapshot, snapshot.meta.layerCount > 0 else {
            showPlaceholder(L10n.text("Keymap_NoData"))
            return
        }
        hidePlaceholder()

        let count = Int(snapshot.meta.layerCount)
        let names = snapshot.meta.layerNames
        let keySize = KeymapGeometry.contentSize(of: snapshot.keys)

        // Rebuild the stack only when the layer count changed.
        if layerBoards.count != count {
            layerBoards.forEach { $0.label.removeFromSuperview(); $0.view.removeFromSuperview() }
            layerBoards = []
            allLayersStack.arrangedSubviews.forEach { allLayersStack.removeArrangedSubview($0); $0.removeFromSuperview() }

            for i in 0..<count {
                let title = i < names.count && !names[i].isEmpty ? names[i] : "L\(i)"
                let label = NSTextField(labelWithString: title)
                label.font = .systemFont(ofSize: 11, weight: .semibold)
                label.textColor = .secondaryLabelColor
                label.translatesAutoresizingMaskIntoConstraints = false

                let board = KeymapView(frame: NSRect(origin: .zero, size: keySize))
                board.translatesAutoresizingMaskIntoConstraints = false
                board.widthAnchor.constraint(equalToConstant: keySize.width).isActive = true
                board.heightAnchor.constraint(equalToConstant: keySize.height).isActive = true

                let col = NSStackView(views: [label, board])
                col.orientation = .vertical
                col.alignment = .centerX
                col.spacing = 4
                col.translatesAutoresizingMaskIntoConstraints = false
                allLayersStack.addArrangedSubview(col)

                layerBoards.append((label: label, view: board))
            }
        }

        for i in 0..<count {
            let title = i < names.count && !names[i].isEmpty ? names[i] : "L\(i)"
            layerBoards[i].label.stringValue = title
            layerBoards[i].view.update(snapshot: snapshot, layer: i)
        }

        let totalW = CGFloat(count) * keySize.width + CGFloat(max(count - 1, 0)) * 24 + 16
        let chrome: CGFloat = 22 + 10 + 8 + 20
        allLayersStack.frame = NSRect(x: 0, y: 0, width: totalW, height: keySize.height + 20)
        setContentSize(NSSize(width: min(max(totalW + 16, 400), 1200),
                              height: keySize.height + chrome))
    }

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
        o.y = min(max(o.y, vis.minY), max(vis.minY, vis.maxY - frame.height))
        setFrameOrigin(o)
    }

    private func centerOnScreen() {
        guard let screen else { return }
        let sv = screen.visibleFrame
        setFrameOrigin(NSPoint(x: sv.minX + (sv.width - frame.width) / 2,
                               y: sv.minY + (sv.height - frame.height) / 2))
    }

    override func mouseUp(with event: NSEvent) {
        super.mouseUp(with: event)
        settings.setPosition(NSStringFromRect(frame), screenID: screenID())
    }
}
