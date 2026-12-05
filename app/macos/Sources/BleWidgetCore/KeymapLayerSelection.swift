// Copyright (c) 2026 The TOTEM ZMK Contributors
// SPDX-License-Identifier: MIT

import Foundation

/// Which layer the keymap HUD is showing, and why.
///
/// The HUD defaults to *following* the keyboard's live layer, so the keyboard's
/// own layer keys act as the panel's page switcher and the user never has to
/// reach for the mouse. Clicking a layer chip **pins** the display to that
/// layer so the user can study a layer they are not currently holding; closing
/// and reopening the panel resumes following.
///
/// This type exists (instead of two `Int`s inside the panel) so the
/// follow/pin state machine is testable without an AppKit run loop.
public struct KeymapLayerSelection: Equatable {
    /// The layer most recently reported by the keyboard.
    public private(set) var live: Int
    /// The layer currently drawn.
    public private(set) var selected: Int
    /// When true, `selected` tracks `live`. Cleared by `pin(to:)`.
    public private(set) var followLive: Bool

    public init(live: Int = 0) {
        let start = max(0, live)
        self.live = start
        self.selected = start
        self.followLive = true
    }

    /// The keyboard reported a new active layer. Ignored when the index is not
    /// a layer this keymap actually has (e.g. a stale notify racing a re-read).
    public mutating func updateLive(_ index: Int, layerCount: Int) {
        guard index >= 0, index < layerCount else { return }
        live = index
        if followLive { selected = index }
    }

    /// The user clicked a layer chip: show that layer and stop following.
    public mutating func pin(to index: Int, layerCount: Int) {
        guard index >= 0, index < layerCount else { return }
        selected = index
        followLive = false
    }

    /// Resume tracking the live layer (e.g. on the next open).
    public mutating func resumeFollowing() {
        followLive = true
        selected = live
    }

    /// Reset to a fresh, following selection — used when the panel reopens so
    /// a previous pin never surprises the user.
    public mutating func reset(live index: Int) {
        live = max(0, index)
        selected = live
        followLive = true
    }

    /// Clamp `selected` after a snapshot arrives with fewer layers than the
    /// previous one (different keyboard, re-read after a firmware update).
    public mutating func clamp(toLayerCount count: Int) {
        guard count > 0 else { return }
        if live >= count { live = count - 1 }
        if selected >= count { selected = count - 1 }
    }

    /// Whether the drawn layer is also the live one. When false, the HUD is
    /// pinned and should mark the live layer distinctly.
    public var isShowingLive: Bool { selected == live }
}
