// Copyright (c) 2026 The KeyBeacon Contributors
// SPDX-License-Identifier: MIT

import XCTest
@testable import BleWidgetCore

final class LayoutMergeTests: XCTestCase {

    private let meta = KeymapMeta(crc32: 1, layerCount: 2, keyCount: 38,
                                   layerNames: ["BASE", "NAVI"])

    private func linearKeys(_ count: Int) -> [KeyEntry] {
        (0..<count).map { i in
            KeyEntry(x: Int16(i * 100), y: 0, w: 10, h: 10, r: 0, rx: 0, ry: 0)
        }
    }

    private var bindings: [[BindingEntry]] {
        (0..<2).map { l in
            (0..<38).map { k in
                BindingEntry(behaviorID: .kp,
                             param1: UInt16(0x04 + ((l * 38 + k) % 20)),
                             param2: 0)
            }
        }
    }

    private func linearSnapshot() -> KeymapSnapshot {
        KeymapSnapshot(meta: meta, keys: linearKeys(38), bindings: bindings)
    }

    private func realSnapshot() -> KeymapSnapshot {
        let totem = LayoutLibraryData.entries.first { $0.id == "totem-38" }!
        return KeymapSnapshot(meta: meta, keys: totem.keys, bindings: bindings)
    }

    func testApply_TotemLinearBecomesLibraryGeometry() {
        let merged = linearSnapshot().applyingLibraryLayout(deviceName: "TOTEM")

        guard case .library(let entry) = merged.layoutSource else {
            return XCTFail("expected .library, got \(merged.layoutSource)")
        }
        XCTAssertEqual(entry.id, "totem-38")
        XCTAssertEqual(merged.keys, entry.keys)
        XCTAssertNotEqual(merged.keys.first?.y, 0,
                          "first key must no longer be linear (y != 0)")
    }

    func testApply_BindingsUntouched() {
        let merged = linearSnapshot().applyingLibraryLayout(deviceName: "TOTEM")
        XCTAssertEqual(merged.bindings, bindings)
        XCTAssertEqual(merged.meta, meta)
    }

    func testApply_RealGeometryIsUntouched() {
        let merged = realSnapshot().applyingLibraryLayout(deviceName: "TOTEM")
        XCTAssertEqual(merged.layoutSource, .firmware)
        XCTAssertEqual(merged.keys, realSnapshot().keys)
    }

    func testApply_UnknownNameMarksLinearUnknown() {
        let merged = linearSnapshot().applyingLibraryLayout(deviceName: "Sofle")
        XCTAssertEqual(merged.layoutSource, .linearUnknown)
        XCTAssertEqual(merged.keys, linearKeys(38),
                       "geometry must stay linear when no entry matches")
    }

    func testApply_WrongKeyCountStaysLinearUnknown() {
        let meta36 = KeymapMeta(crc32: 1, layerCount: 1, keyCount: 36,
                                layerNames: ["BASE"])
        let snap = KeymapSnapshot(meta: meta36, keys: linearKeys(36),
                                  bindings: [Array(repeating: BindingEntry(behaviorID: .none, param1: 0, param2: 0), count: 36)])
        let merged = snap.applyingLibraryLayout(deviceName: "TOTEM")
        XCTAssertEqual(merged.layoutSource, .linearUnknown)
    }

    func testApply_EmptyDeviceNameStaysLinearUnknown() {
        let merged = linearSnapshot().applyingLibraryLayout(deviceName: "")
        XCTAssertEqual(merged.layoutSource, .linearUnknown)
    }

    func testCodable_RoundTripKeepsLayoutSource() throws {
        let merged = linearSnapshot().applyingLibraryLayout(deviceName: "TOTEM")
        let data = try JSONEncoder().encode(merged)
        let decoded = try JSONDecoder().decode(KeymapSnapshot.self, from: data)
        XCTAssertEqual(decoded.layoutSource, merged.layoutSource)
        XCTAssertEqual(decoded.keys, merged.keys)
    }

    func testCodable_DefaultFirmwareWhenFieldAbsent() throws {
        let original = linearSnapshot()
        let json = """
        {"meta":{"crc32":1,"layerCount":2,"keyCount":38,
                 "layerNames":["BASE","NAVI"]},
         "keys":[],"bindings":[]}
        """
        let decoded = try JSONDecoder().decode(KeymapSnapshot.self,
                                               from: Data(json.utf8))
        XCTAssertEqual(decoded.layoutSource, .firmware)
    }
}
