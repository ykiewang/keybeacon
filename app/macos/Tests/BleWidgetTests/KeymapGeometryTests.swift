// Copyright (c) 2026 The TOTEM ZMK Contributors
// SPDX-License-Identifier: MIT

import XCTest
@testable import BleWidgetCore

/// Overlap regression: the TOTEM layout, rendered through
/// `KeymapGeometry.corners`, must produce zero inter-key penetration.
///
/// Two independent causes were measured on the old renderer:
///   1. y-axis flip per key while keeping θ=+r (rotation sheared the thumb
///      keys into their neighbours, up to 11.4 px);
///   2. row pitch 0.9U with 1.0U-tall keys (~2.9 px even with correct sign).
/// `KeymapGeometry` fixes both: one whole-board flip, and a 3.0 px keycap
/// inset. This test locks the result so neither can regress.
final class KeymapGeometryTests: XCTestCase {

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

    func testNoTwoKeysOverlap() {
        let polys = totemKeys.map { KeymapGeometry.corners(of: $0) }
        var overlaps: [(Int, Int, CGFloat)] = []
        for i in 0..<polys.count {
            for j in (i + 1)..<polys.count {
                let d = KeymapGeometry.penetration(polys[i], polys[j])
                if d > 0.3 {
                    overlaps.append((i, j, d))
                }
            }
        }
        XCTAssertTrue(overlaps.isEmpty,
            "keys overlap: \(overlaps.prefix(8).map { "key[\($0.0)]↔key[\($0.1)] \($0.2)px" })")
    }

    /// The 3.0 px inset must actually be the boundary: at 2.5 px the
    /// TOTEM layout already collides (0.94 px). Guards against someone
    /// "simplifying" the inset away and silently reintroducing overlap.
    func testKeyInsetIsAtTheOverlapBoundary() {
        XCTAssertGreaterThan(KeymapGeometry.keyInset, 2.5)
    }

    /// A key with r≠0 must actually have its corners displaced from the
    /// axis-aligned rect; r=0 must not. Cheap sanity that rotation applies.
    func testRotationDisplacesCorners() {
        let straight = totemKeys[2]  // r=0
        let rotated = totemKeys[0]   // r=-1000

        let s = KeymapGeometry.corners(of: straight)
        let xs = s.map(\.x), ys = s.map(\.y)
        XCTAssertEqual(xs.max()! - xs.min()!, 48, accuracy: 1.0)
        XCTAssertEqual(ys.max()! - ys.min()!, 48, accuracy: 1.0)

        let q = KeymapGeometry.corners(of: rotated)
        let qx = q.map(\.x), qy = q.map(\.y)
        // Rotated quad's AABB is strictly larger than the 48 px cap when
        // rotation is real (chord of the rotated square).
        XCTAssertGreaterThan((qx.max()! - qx.min()!) - 48, 2)
        XCTAssertGreaterThan((qy.max()! - qy.min()!) - 48, 2)
    }

    func testBoardBoundsCoverAllKeys() {
        let bounds = KeymapGeometry.boardBounds(of: totemKeys)
        // Every corner must lie within the bounding rect (with 1 pt float tolerance).
        let expanded = bounds.insetBy(dx: -1, dy: -1)
        for key in totemKeys {
            for p in KeymapGeometry.corners(of: key) {
                XCTAssertTrue(expanded.contains(p),
                    "key r=\(key.r) corner \(p) outside expanded bounds \(bounds)")
            }
        }
        // Sanity: board is wider than 10U and taller than 4U.
        XCTAssertGreaterThan(bounds.width, KeymapGeometry.unit * 10)
        XCTAssertGreaterThan(bounds.height, KeymapGeometry.unit * 4)
    }

    func testContentSizeIncludesPadding() {
        let size = KeymapGeometry.contentSize(of: totemKeys)
        let b = KeymapGeometry.boardBounds(of: totemKeys)
        XCTAssertEqual(size.width - b.width, KeymapGeometry.boardPadding * 2, accuracy: 0.01)
        XCTAssertEqual(size.height - b.height, KeymapGeometry.boardPadding * 2, accuracy: 0.01)
    }
}
