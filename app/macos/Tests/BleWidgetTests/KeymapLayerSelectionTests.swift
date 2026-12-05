// Copyright (c) 2026 The TOTEM ZMK Contributors
// SPDX-License-Identifier: MIT

import XCTest
@testable import BleWidgetCore

/// The HUD's layer-following state machine.
///
/// The design intent (see `KeymapLayerSelection`): the panel follows the
/// keyboard's live layer so the keyboard's own layer keys page it, and a click
/// pins a layer so the user can study one they are not holding. These tests
/// pin down that contract — in particular that a pin survives live updates
/// (otherwise the panel would be unusable) and that reopening resumes
/// following (otherwise the panel would look stuck).
final class KeymapLayerSelectionTests: XCTestCase {

    func testStartsFollowingLive() {
        let s = KeymapLayerSelection(live: 2)
        XCTAssertEqual(s.selected, 2)
        XCTAssertEqual(s.live, 2)
        XCTAssertTrue(s.followLive)
        XCTAssertTrue(s.isShowingLive)
    }

    func testNegativeLiveClampsToZero() {
        let s = KeymapLayerSelection(live: -3)
        XCTAssertEqual(s.live, 0)
        XCTAssertEqual(s.selected, 0)
    }

    /// The core behaviour: press a layer key on the keyboard, the HUD pages.
    func testFollowingTracksLiveLayer() {
        var s = KeymapLayerSelection(live: 0)
        s.updateLive(1, layerCount: 4)
        XCTAssertEqual(s.selected, 1)
        s.updateLive(3, layerCount: 4)
        XCTAssertEqual(s.selected, 3)
        XCTAssertTrue(s.followLive)
    }

    /// Anti-regression for the original complaint: the user can hold the panel
    /// on a layer they are not pressing without it being yanked away.
    func testPinnedLayerSurvivesLiveUpdates() {
        var s = KeymapLayerSelection(live: 0)
        s.pin(to: 3, layerCount: 4)
        XCTAssertEqual(s.selected, 3)
        XCTAssertFalse(s.followLive)
        s.updateLive(1, layerCount: 4)
        XCTAssertEqual(s.selected, 3, "a pin must not be overridden by live updates")
        XCTAssertEqual(s.live, 1, "the live layer still tracks for the badge")
        XCTAssertFalse(s.isShowingLive)
    }

    /// Reopening must not resurrect a forgotten pin.
    func testResetResumesFollowing() {
        var s = KeymapLayerSelection(live: 0)
        s.pin(to: 2, layerCount: 4)
        s.reset(live: 3)
        XCTAssertTrue(s.followLive)
        XCTAssertEqual(s.selected, 3)
        s.updateLive(1, layerCount: 4)
        XCTAssertEqual(s.selected, 1)
    }

    func testResumeFollowingJumpsToLive() {
        var s = KeymapLayerSelection(live: 0)
        s.pin(to: 2, layerCount: 4)
        s.updateLive(3, layerCount: 4)
        XCTAssertEqual(s.selected, 2)
        s.resumeFollowing()
        XCTAssertEqual(s.selected, 3)
        XCTAssertTrue(s.followLive)
    }

    /// A stale notify carrying an out-of-range index must be ignored rather
    /// than clamping the selection onto a layer the keymap does not have.
    func testOutOfRangeLiveIsIgnored() {
        var s = KeymapLayerSelection(live: 1)
        s.updateLive(9, layerCount: 4)
        XCTAssertEqual(s.live, 1)
        XCTAssertEqual(s.selected, 1)
        s.updateLive(-1, layerCount: 4)
        XCTAssertEqual(s.live, 1)
    }

    func testPinRejectsOutOfRange() {
        var s = KeymapLayerSelection(live: 0)
        s.pin(to: 7, layerCount: 4)
        XCTAssertEqual(s.selected, 0)
        XCTAssertTrue(s.followLive, "a rejected pin must not disable following")
    }

    /// Switching to a keyboard with fewer layers must not leave the selection
    /// pointing past the end of the binding array.
    func testClampShrinksSelection() {
        var s = KeymapLayerSelection(live: 3)
        s.clamp(toLayerCount: 2)
        XCTAssertEqual(s.live, 1)
        XCTAssertEqual(s.selected, 1)
    }

    func testClampToZeroLayersIsInert() {
        var s = KeymapLayerSelection(live: 2)
        s.clamp(toLayerCount: 0)
        XCTAssertEqual(s.selected, 2, "an empty keymap must not corrupt the state")
    }
}
