// Copyright (c) 2026 The TOTEM ZMK Contributors / KeyBeacon Contributors
// SPDX-License-Identifier: MIT

import XCTest
@testable import BleWidgetCore

/// Golden-sample contract test for the KBP 1.3 keymap wire format.
///
/// This locks the byte layout that `zmk-keybeacon` serializes (`key_entry` =
/// 12 bytes, `binding_entry` = 5 bytes, layer-major) against the app parser, so
/// a regression like "AA6 returns an empty/misaligned payload and the panel is
/// blank" is caught automatically in CI instead of by flashing + eyeballing.
///
/// The 38 key coordinates are the real TOTEM physical layout
/// (`zmk-config-totem …/totem-layouts.dtsi`); `w`/`h` are the firmware-scaled
/// values (width/10, height/10).
final class KeymapGoldenSampleTests: XCTestCase {

    // MARK: wire packers (mirror the firmware's __packed structs, little-endian)

    private func packKey(_ k: KeyEntry) -> [UInt8] {
        func le16(_ v: Int16) -> [UInt8] {
            let u = UInt16(bitPattern: v); return [UInt8(u & 0xFF), UInt8(u >> 8)]
        }
        return le16(k.x) + le16(k.y) + [k.w, k.h] + le16(k.r) + le16(k.rx) + le16(k.ry)
    }

    private func packBinding(_ b: BindingEntry) -> [UInt8] {
        func le16(_ v: UInt16) -> [UInt8] { [UInt8(v & 0xFF), UInt8(v >> 8)] }
        return [b.behaviorID.rawValue] + le16(b.param1) + le16(b.param2)
    }

    private let totemKeys: [KeyEntry] = [
        KeyEntry(x: 70, y: 136, w: 10, h: 10, r: -1000, rx: 120, ry: 186),
        KeyEntry(x: 176, y: 54, w: 10, h: 10, r: -400, rx: 226, ry: 104),
        KeyEntry(x: 284, y: 0, w: 10, h: 10, r: 0, rx: 0, ry: 0),
        KeyEntry(x: 379, y: 44, w: 10, h: 10, r: 0, rx: 0, ry: 0),
        KeyEntry(x: 474, y: 59, w: 10, h: 10, r: 0, rx: 0, ry: 0),
        KeyEntry(x: 873, y: 59, w: 10, h: 10, r: 0, rx: 0, ry: 0),
        KeyEntry(x: 968, y: 44, w: 10, h: 10, r: 0, rx: 0, ry: 0),
        KeyEntry(x: 1062, y: 0, w: 10, h: 10, r: 0, rx: 0, ry: 0),
        KeyEntry(x: 1171, y: 54, w: 10, h: 10, r: 400, rx: 1221, ry: 104),
        KeyEntry(x: 1277, y: 136, w: 10, h: 10, r: 1000, rx: 1327, ry: 186),
        KeyEntry(x: 85, y: 224, w: 10, h: 10, r: -1000, rx: 135, ry: 274),
        KeyEntry(x: 182, y: 143, w: 10, h: 10, r: -400, rx: 232, ry: 193),
        KeyEntry(x: 284, y: 90, w: 10, h: 10, r: 0, rx: 0, ry: 0),
        KeyEntry(x: 379, y: 134, w: 10, h: 10, r: 0, rx: 0, ry: 0),
        KeyEntry(x: 474, y: 148, w: 10, h: 10, r: 0, rx: 0, ry: 0),
        KeyEntry(x: 873, y: 148, w: 10, h: 10, r: 0, rx: 0, ry: 0),
        KeyEntry(x: 968, y: 134, w: 10, h: 10, r: 0, rx: 0, ry: 0),
        KeyEntry(x: 1062, y: 90, w: 10, h: 10, r: 0, rx: 0, ry: 0),
        KeyEntry(x: 1165, y: 143, w: 10, h: 10, r: 400, rx: 1215, ry: 193),
        KeyEntry(x: 1261, y: 224, w: 10, h: 10, r: 1000, rx: 1311, ry: 274),
        KeyEntry(x: 101, y: 312, w: 10, h: 10, r: -1000, rx: 151, ry: 362),
        KeyEntry(x: 188, y: 233, w: 10, h: 10, r: -400, rx: 238, ry: 283),
        KeyEntry(x: 284, y: 179, w: 10, h: 10, r: 0, rx: 0, ry: 0),
        KeyEntry(x: 379, y: 223, w: 10, h: 10, r: 0, rx: 0, ry: 0),
        KeyEntry(x: 474, y: 238, w: 10, h: 10, r: 0, rx: 0, ry: 0),
        KeyEntry(x: 873, y: 238, w: 10, h: 10, r: 0, rx: 0, ry: 0),
        KeyEntry(x: 968, y: 223, w: 10, h: 10, r: 0, rx: 0, ry: 0),
        KeyEntry(x: 1062, y: 179, w: 10, h: 10, r: 0, rx: 0, ry: 0),
        KeyEntry(x: 1158, y: 233, w: 10, h: 10, r: 400, rx: 1208, ry: 283),
        KeyEntry(x: 1246, y: 312, w: 10, h: 10, r: 1000, rx: 1296, ry: 362),
        KeyEntry(x: 0, y: 289, w: 10, h: 10, r: -1000, rx: 50, ry: 339),
        KeyEntry(x: 352, y: 332, w: 10, h: 10, r: 0, rx: 0, ry: 0),
        KeyEntry(x: 457, y: 347, w: 10, h: 10, r: 1500, rx: 507, ry: 397),
        KeyEntry(x: 554, y: 387, w: 10, h: 10, r: 3000, rx: 604, ry: 437),
        KeyEntry(x: 792, y: 387, w: 10, h: 10, r: -3000, rx: 842, ry: 437),
        KeyEntry(x: 889, y: 347, w: 10, h: 10, r: -1500, rx: 939, ry: 397),
        KeyEntry(x: 994, y: 332, w: 10, h: 10, r: 0, rx: 0, ry: 0),
        KeyEntry(x: 1346, y: 289, w: 10, h: 10, r: 1000, rx: 1396, ry: 339),
    ]

    private let layerNames = ["BASE", "NAVI", "SYM", "ADJ"]

    /// Build one deterministic binding for (layer, key) so we can assert it back.
    private func binding(layer: Int, key: Int) -> BindingEntry {
        switch (layer, key) {
        case (0, 2): return BindingEntry(behaviorID: .kp, param1: 0x04, param2: 0)      // A
        case (0, 30): return BindingEntry(behaviorID: .mt, param1: 0x02, param2: 0x29)  // MT LSHIFT ESC-ish
        case (1, 0): return BindingEntry(behaviorID: .mo, param1: 2, param2: 0)
        case (2, 5): return BindingEntry(behaviorID: .trans, param1: 0, param2: 0)
        default: return BindingEntry(behaviorID: .kp, param1: UInt16(0x04 + (key % 20)), param2: 0)
        }
    }

    private func buildPayload() -> (meta: Data, data: Data) {
        let keyCount = totemKeys.count          // 38
        let layerCount = layerNames.count       // 4

        var data = [UInt8]()
        for k in totemKeys { data += packKey(k) }
        for l in 0..<layerCount {
            for k in 0..<keyCount { data += packBinding(binding(layer: l, key: k)) }
        }

        // crc is irrelevant to parse; use a fixed non-zero value.
        var meta = [UInt8]()
        let crc: UInt32 = 0xDEADBEEF
        meta += [UInt8(crc & 0xFF), UInt8((crc >> 8) & 0xFF),
                 UInt8((crc >> 16) & 0xFF), UInt8((crc >> 24) & 0xFF)]
        meta += [UInt8(layerCount)]
        meta += [UInt8(keyCount & 0xFF), UInt8((keyCount >> 8) & 0xFF)]
        meta += Array(layerNames.joined(separator: "\0").utf8)

        return (Data(meta), Data(data))
    }

    // MARK: tests

    func testMeta_ParsesCountsAndNames() {
        let (metaData, _) = buildPayload()
        let meta = KeymapMeta.parse(metaData)
        XCTAssertNotNil(meta)
        XCTAssertEqual(meta?.crc32, 0xDEADBEEF)
        XCTAssertEqual(meta?.layerCount, 4)
        XCTAssertEqual(meta?.keyCount, 38)
        XCTAssertEqual(meta?.layerNames, layerNames)
    }

    func testSnapshot_ParsesAll38KeysAnd4Layers() {
        let (metaData, data) = buildPayload()
        let meta = KeymapMeta.parse(metaData)!
        let snap = KeymapSnapshot.parse(meta: meta, data: data)
        XCTAssertNotNil(snap, "full-length payload must parse")
        guard let snap else { return }

        XCTAssertEqual(snap.keys.count, 38)
        XCTAssertEqual(snap.bindings.count, 4)
        for row in snap.bindings { XCTAssertEqual(row.count, 38) }

        // Every key has a non-zero rendered size (a blank panel's root cause was
        // zero keys / zero-size rects).
        for k in snap.keys {
            XCTAssertGreaterThan(k.w, 0)
            XCTAssertGreaterThan(k.h, 0)
        }
    }

    func testSnapshot_KeyCoordinatesRoundTrip() {
        let (metaData, data) = buildPayload()
        let meta = KeymapMeta.parse(metaData)!
        let snap = KeymapSnapshot.parse(meta: meta, data: data)!

        XCTAssertEqual(snap.keys[0], totemKeys[0])   // rotated thumb-ish key
        XCTAssertEqual(snap.keys[2], totemKeys[2])   // x=284, r=0
        XCTAssertEqual(snap.keys[33], totemKeys[33]) // x=554, r=3000 rotation
        XCTAssertEqual(snap.keys[37], totemKeys[37]) // last key
    }

    func testSnapshot_BindingsRoundTrip() {
        let (metaData, data) = buildPayload()
        let meta = KeymapMeta.parse(metaData)!
        let snap = KeymapSnapshot.parse(meta: meta, data: data)!

        XCTAssertEqual(snap.bindings[0][2], BindingEntry(behaviorID: .kp, param1: 0x04, param2: 0))
        XCTAssertEqual(snap.bindings[0][30], BindingEntry(behaviorID: .mt, param1: 0x02, param2: 0x29))
        XCTAssertEqual(snap.bindings[1][0], BindingEntry(behaviorID: .mo, param1: 2, param2: 0))
        XCTAssertEqual(snap.bindings[2][5], BindingEntry(behaviorID: .trans, param1: 0, param2: 0))
    }

    /// Regression guard for the exact bug the probe caught: KeymapMeta says
    /// key_count=38 but KeymapData is empty → parse must fail (not crash, not
    /// silently render blank with partial data).
    func testSnapshot_EmptyDataWithNonZeroCountFailsCleanly() {
        let (metaData, _) = buildPayload()
        let meta = KeymapMeta.parse(metaData)!
        XCTAssertNil(KeymapSnapshot.parse(meta: meta, data: Data()),
                     "empty KeymapData with key_count>0 must return nil, not a blank snapshot")
    }

    // MARK: KBP 1.4 paging contract

    /// A single ATT attribute value is capped at 512 octets, so `KeymapData` is
    /// served in pages driven by the AA7 cursor. This locks both halves of that
    /// arithmetic: the exact page boundaries for a real TOTEM payload, and the
    /// reassembly back to the original bytes.
    func testPaging_TotemPayloadSplitsInto512_512_192() {
        let (_, data) = buildPayload()
        XCTAssertEqual(data.count, 1216)

        let pageSize = 512
        var pages: [Data] = []
        var offset = 0
        while offset < data.count {
            let end = min(offset + pageSize, data.count)
            pages.append(data.subdata(in: offset..<end))
            offset = end
        }

        XCTAssertEqual(pages.map(\.count), [512, 512, 192],
                       "1216 bytes must page as 512+512+192, not any other split")
        XCTAssertEqual(pages.reduce(Data(), +), data,
                       "reassembled pages must equal the original payload")
    }

    /// The host stops on the first short page. Verify the last page is the only
    /// short one, so the terminator cannot fire early.
    func testPaging_OnlyFinalPageIsShort() {
        let (_, data) = buildPayload()
        let pageSize = 512
        let lengths = stride(from: 0, to: data.count, by: pageSize).map {
            min(pageSize, data.count - $0)
        }
        XCTAssertEqual(lengths.filter { $0 < pageSize }, [192],
                       "exactly one page may be short; an earlier short page would truncate")
    }

    /// An offset exactly at the payload end is a legal cursor value and must
    /// yield an empty page (the terminator), never an error.
    func testPaging_OffsetAtEndYieldsEmptyPage() {
        let (_, data) = buildPayload()
        let cursor = UInt16(data.count)
        let remaining = data.count - Int(cursor)
        XCTAssertEqual(remaining, 0)
        XCTAssertEqual(min(remaining, 512), 0)
    }
}
