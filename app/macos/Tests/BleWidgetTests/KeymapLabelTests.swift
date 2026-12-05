// Copyright (c) 2026 The TOTEM ZMK Contributors / KeyBeacon Contributors
// SPDX-License-Identifier: MIT

import XCTest
@testable import BleWidgetCore

/// Locks the keycap label resolution:
///
///   * keyboard / consumer / generic-desktop usages render as names, not hex;
///   * a `&kp` keycode that still carries `(mods << 8) | page` in `param2`
///     (KBP >= 1.4.4) picks the right page and prefixes implicit modifiers;
///   * pre-1.4.4 payloads (`param2 == 0`) still decode, by guessing the page;
///   * `&mkp` renders its button bitmask as MKP1…MKP5.
final class KeymapLabelTests: XCTestCase {

    // MARK: legacy 16-bit decode (param2 == 0)

    func testLegacyKeyboardUsage() {
        XCTAssertEqual(HIDKeyLabel.label(for: 0x04), "A")
        XCTAssertEqual(HIDKeyLabel.label(for: 0x28), "↵")
        XCTAssertEqual(HIDKeyLabel.label(for: 0x4B), "PgUp")
        XCTAssertEqual(HIDKeyLabel.label(for: 0xE1), "⇧")
    }

    func testLegacyConsumerUsageFallsBackToConsumerPage() {
        XCTAssertEqual(HIDKeyLabel.label(for: 0xE9), "VOL+")
        XCTAssertEqual(HIDKeyLabel.label(for: 0xEA), "VOL-")
        XCTAssertEqual(HIDKeyLabel.label(for: 0xB5), "NEXT")
        XCTAssertEqual(HIDKeyLabel.label(for: 0xB6), "PREV")
    }

    /// 0xCD exists on both pages (keypad space vs play/pause). The legacy
    /// decode has no page to go on and must pick play/pause.
    func testLegacyCollisionPrefersConsumer() {
        XCTAssertEqual(HIDKeyLabel.label(for: 0xCD), "⏯")
        XCTAssertEqual(HIDKeyLabel.label(for: 0xB4), "⏪")
    }

    /// Modifier usages must never lose to a consumer-page collision: a
    /// dedicated Alt key (0xE2) is also C_MUTE.
    func testLegacyModifierBeatsConsumerCollision() {
        XCTAssertEqual(HIDKeyLabel.label(for: 0xE2), "⌥")
        XCTAssertEqual(HIDKeyLabel.label(for: 0xE5), "⇧")
    }

    func testUnknownUsageStillRendersHex() {
        XCTAssertEqual(HIDKeyLabel.label(for: 0x03), "0x03")
    }

    // MARK: page-aware decode (KBP >= 1.4.4)

    func testPageDisambiguatesCollision() {
        XCTAssertEqual(HIDKeyLabel.label(usage: 0xCD, page: HIDKeyLabel.Page.keyboard), "KP␣")
        XCTAssertEqual(HIDKeyLabel.label(usage: 0xCD, page: HIDKeyLabel.Page.consumer), "⏯")
    }

    func testImplicitModifiersArePrefixed() {
        XCTAssertEqual(HIDKeyLabel.label(usage: 0x4B, page: HIDKeyLabel.Page.keyboard, mods: 0x01),
                       "⌃PgUp")
        XCTAssertEqual(HIDKeyLabel.label(usage: 0x05, page: HIDKeyLabel.Page.keyboard, mods: 0x08),
                       "⌘B")
        XCTAssertEqual(HIDKeyLabel.label(usage: 0x05, page: HIDKeyLabel.Page.keyboard, mods: 0x03),
                       "⌃⇧B")
    }

    func testGenericDesktopPage() {
        XCTAssertEqual(HIDKeyLabel.label(usage: 0x82, page: HIDKeyLabel.Page.genericDesktop),
                       "SLEEP")
    }

    func testUnknownPageShowsPageAndUsage() {
        XCTAssertEqual(HIDKeyLabel.label(usage: 0x21, page: 0x09), "P09 0x21")
    }

    // MARK: BindingEntry decode

    private func label(_ behavior: BehaviorID, _ p1: UInt16, _ p2: UInt16) -> String {
        BindingEntry(behaviorID: behavior, param1: p1, param2: p2)
            .displayLabel(layerNames: ["BASE", "NAVI"])
    }

    func testKPReadsPageFromParam2() {
        XCTAssertEqual(label(.kp, 0xE9, 0x000C), "VOL+")     // consumer page
        XCTAssertEqual(label(.kp, 0x4B, 0x0107), "⌃PgUp")    // keyboard page + LC
        XCTAssertEqual(label(.kp, 0x05, 0x0807), "⌘B")       // keyboard page + LGUI
        XCTAssertEqual(label(.kp, 0x82, 0x0001), "SLEEP")    // generic desktop
    }

    func testKPWithoutParam2UsesLegacyGuess() {
        XCTAssertEqual(label(.kp, 0x04, 0), "A")
        XCTAssertEqual(label(.kp, 0xE9, 0), "VOL+")
        XCTAssertEqual(label(.kp, 0xCD, 0), "⏯")
    }

    func testModTapStillUsesKeyboardPageForTapKey() {
        XCTAssertEqual(label(.mt, 0x02, 0x29), "⇧/⎋")
        XCTAssertEqual(label(.lt, 1, 0x2C), "NAVI/␣")
    }

    // MARK: MKP

    func testMKPSingleButtons() {
        XCTAssertEqual(label(.mkp, 0x01, 0), "MKP1")
        XCTAssertEqual(label(.mkp, 0x02, 0), "MKP2")
        XCTAssertEqual(label(.mkp, 0x04, 0), "MKP3")
        XCTAssertEqual(label(.mkp, 0x08, 0), "MKP4")
        XCTAssertEqual(label(.mkp, 0x10, 0), "MKP5")
    }

    func testMKPCombinationAndEmptyMask() {
        XCTAssertEqual(label(.mkp, 0x05, 0), "MKP1+MKP3")
        XCTAssertEqual(label(.mkp, 0x00, 0), "MKP")
    }

    // MARK: centering

    func testCenteringOffsetSplitsTheExtraSpace() {
        let offset = KeymapGeometry.centeringOffset(
            content: CGSize(width: 240, height: 200),
            in: CGSize(width: 400, height: 200)
        )
        XCTAssertEqual(offset.x, 80, accuracy: 0.001)
        XCTAssertEqual(offset.y, 0, accuracy: 0.001)
    }

    func testCenteringOffsetNeverGoesNegative() {
        let offset = KeymapGeometry.centeringOffset(
            content: CGSize(width: 500, height: 300),
            in: CGSize(width: 400, height: 200)
        )
        XCTAssertEqual(offset, .zero)

        let exact = KeymapGeometry.centeringOffset(
            content: CGSize(width: 400, height: 200),
            in: CGSize(width: 400, height: 200)
        )
        XCTAssertEqual(exact, .zero)
    }

    /// The Adept plate (6 keys in one row) is ~240 pt wide, well under the
    /// panel's 400 pt floor — that gap is exactly what the offset fills.
    func testAdeptPlateIsNarrowerThanThePanelFloor() {
        let adept = [0, 1, 2, 3, 4, 5].map {
            KeyEntry(x: Int16($0 * 100), y: 0, w: 10, h: 10, r: 0, rx: 0, ry: 0)
        }
        let content = KeymapGeometry.contentSize(of: adept)
        XCTAssertLessThan(content.width, 400)
        let offset = KeymapGeometry.centeringOffset(
            content: content,
            in: CGSize(width: 400, height: content.height)
        )
        XCTAssertGreaterThan(offset.x, 0)
    }
}
