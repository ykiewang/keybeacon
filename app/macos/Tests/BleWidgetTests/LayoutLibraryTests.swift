// Copyright (c) 2026 The KeyBeacon Contributors
// SPDX-License-Identifier: MIT

import XCTest
@testable import BleWidgetCore

final class LayoutLibraryTests: XCTestCase {

    private func linearKeys(_ count: Int) -> [KeyEntry] {
        (0..<count).map { i in
            KeyEntry(x: Int16(i * 100), y: 0, w: 10, h: 10, r: 0, rx: 0, ry: 0)
        }
    }

    // MARK: isLinearFallback

    func testIsLinearFallback_TrueForSyntheticPattern() {
        XCTAssertTrue(LayoutLibrary.isLinearFallback(linearKeys(38)))
        XCTAssertTrue(LayoutLibrary.isLinearFallback(linearKeys(2)))
    }

    func testIsLinearFallback_FalseForSingleKey() {
        XCTAssertFalse(LayoutLibrary.isLinearFallback(linearKeys(1)))
        XCTAssertFalse(LayoutLibrary.isLinearFallback([]))
    }

    func testIsLinearFallback_FalseForRealGeometry() {
        let real = [
            KeyEntry(x: 70, y: 136, w: 10, h: 10, r: -1000, rx: 120, ry: 186),
            KeyEntry(x: 284, y: 0, w: 10, h: 10, r: 0, rx: 0, ry: 0),
        ]
        XCTAssertFalse(LayoutLibrary.isLinearFallback(real))
    }

    func testIsLinearFallback_FalseWhenYNonZero() {
        var keys = linearKeys(38)
        keys[5] = KeyEntry(x: 500, y: 12, w: 10, h: 10, r: 0, rx: 0, ry: 0)
        XCTAssertFalse(LayoutLibrary.isLinearFallback(keys))
    }

    func testIsLinearFallback_FalseWhenXSpacingDeviates() {
        var keys = linearKeys(38)
        keys[7] = KeyEntry(x: 750, y: 0, w: 10, h: 10, r: 0, rx: 0, ry: 0)
        XCTAssertFalse(LayoutLibrary.isLinearFallback(keys))
    }

    // MARK: lookup

    func testLookup_HitsOnKeywordAndKeyCount() {
        let hit = LayoutLibrary.shared.lookup(deviceName: "TOTEM", keyCount: 38)
        XCTAssertEqual(hit?.id, "totem-38")
        XCTAssertEqual(hit?.keyCount, 38)
        XCTAssertEqual(hit?.keys.count, 38)
    }

    func testLookup_IsCaseInsensitive() {
        let hit = LayoutLibrary.shared.lookup(deviceName: "totem", keyCount: 38)
        XCTAssertEqual(hit?.id, "totem-38")
    }

    func testLookup_MatchesSubstring() {
        let hit = LayoutLibrary.shared.lookup(deviceName: "My TOTEM Keyboard", keyCount: 38)
        XCTAssertEqual(hit?.id, "totem-38")
    }

    func testLookup_RejectsWrongKeyCount() {
        XCTAssertNil(LayoutLibrary.shared.lookup(deviceName: "TOTEM", keyCount: 36))
    }

    func testLookup_RejectsUnrelatedName() {
        XCTAssertNil(LayoutLibrary.shared.lookup(deviceName: "Sofle", keyCount: 38))
    }

    func testLookup_EmptyName() {
        XCTAssertNil(LayoutLibrary.shared.lookup(deviceName: "", keyCount: 38))
    }

    // MARK: bundled data sanity

    func testBundledEntries_AreInternallyConsistent() {
        for entry in LayoutLibraryData.entries {
            XCTAssertEqual(entry.keys.count, entry.keyCount,
                           "entry \(entry.id): keyCount must match keys count")
            XCTAssertFalse(entry.keywords.isEmpty)
            XCTAssertFalse(entry.displayName.isEmpty)
        }
    }

    func testTotemEntry_HasRotatedThumbKeys() {
        let totem = LayoutLibraryData.entries.first { $0.id == "totem-38" }
        XCTAssertNotNil(totem)
        let rotated = totem!.keys.filter { $0.r != 0 }
        XCTAssertGreaterThanOrEqual(rotated.count, 8,
                                    "Totem geometry must include rotated thumb/outer keys")
    }
}
