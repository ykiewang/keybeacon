// Copyright (c) 2026 The TOTEM ZMK Contributors
// SPDX-License-Identifier: MIT

import Foundation
import CoreGraphics

/// Pure geometry for laying out a physical keymap, shared by the renderer
/// (`KeymapView`) and the overlap regression tests. Keeping one source of
/// truth is deliberate: the "keys overlap" bug came from the view doing ad-hoc
/// trigonometry that no test could see. Everything here is UIKit/AppKit-free so
/// it runs under plain XCTest.
///
/// Coordinate convention — we match ZMK's devicetree exactly:
///   * x/y grow right/DOWN (same as `zmk,physical-layout` and the DTS source)
///   * rotation `r` is clockwise-positive about (rx, ry), also matching DTS
/// The view flips into AppKit's y-up space with ONE transform around the whole
/// board, never per key, so the rotation sign can't desync from the axis. The
/// old renderer flipped y per key but kept θ=+r, which sheared the thumb keys
/// into each other (measured 11.4 px penetration).
public enum KeymapGeometry {
    /// On-wire unit scales. `KeyEntry.x/y` are hundredths of a keycap unit;
    /// `w/h` are tenths. (Firmware ≥ v1.4.1 sends w=h=10 for a 1U key.)
    public static let coordScale: CGFloat = 100.0
    public static let sizeScale: CGFloat = 10.0

    /// One keycap unit in points.
    public static let unit: CGFloat = 54.0

    /// Per-edge inset applied to every key rect, in points. The TOTEM layout
    /// packs rows 0.9U apart while keys are 1.0U tall, so raw rects overlap
    /// ~2.9 px between rows. A 3.0 px inset (→ 48 px keycap, 6 px gap) is the
    /// smallest value that drops inter-key penetration to zero across all 38
    /// keys; `KeymapGeometryTests` locks that boundary.
    public static let keyInset: CGFloat = 3.0

    /// Outer padding around the whole board, in points.
    public static let boardPadding: CGFloat = 12.0

    /// The four corners of a key's rounded-rect footprint, in board space
    /// (y-DOWN, origin at the board's top-left before padding). Corners are
    /// returned pre-rotation-applied so callers can both draw and hit-test.
    public static func corners(of key: KeyEntry) -> [CGPoint] {
        let ox = CGFloat(key.x) / coordScale * unit
        let oy = CGFloat(key.y) / coordScale * unit
        let w = CGFloat(key.w) / sizeScale * unit
        let h = CGFloat(key.h) / sizeScale * unit
        let i = keyInset
        var pts = [
            CGPoint(x: ox + i, y: oy + i),
            CGPoint(x: ox + w - i, y: oy + i),
            CGPoint(x: ox + w - i, y: oy + h - i),
            CGPoint(x: ox + i, y: oy + h - i),
        ]
        if key.r != 0 {
            let cx = CGFloat(key.rx) / coordScale * unit
            let cy = CGFloat(key.ry) / coordScale * unit
            let theta = CGFloat(key.r) / coordScale * .pi / 180.0
            let cosT = cos(theta), sinT = sin(theta)
            pts = pts.map { p in
                let dx = p.x - cx, dy = p.y - cy
                return CGPoint(x: cx + dx * cosT - dy * sinT,
                               y: cy + dx * sinT + dy * cosT)
            }
        }
        return pts
    }

    /// The axis-aligned bounding box of all keys in board space (y-DOWN,
    /// pre-padding). Used to size the view and to flip into AppKit space.
    public static func boardBounds(of keys: [KeyEntry]) -> CGRect {
        var minX = CGFloat.greatestFiniteMagnitude
        var minY = CGFloat.greatestFiniteMagnitude
        var maxX = -CGFloat.greatestFiniteMagnitude
        var maxY = -CGFloat.greatestFiniteMagnitude
        for key in keys {
            for p in corners(of: key) {
                minX = min(minX, p.x); minY = min(minY, p.y)
                maxX = max(maxX, p.x); maxY = max(maxY, p.y)
            }
        }
        guard minX <= maxX else { return .zero }
        return CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
    }

    /// Total view size including padding on all sides.
    public static func contentSize(of keys: [KeyEntry]) -> CGSize {
        let b = boardBounds(of: keys)
        return CGSize(width: b.width + boardPadding * 2,
                      height: b.height + boardPadding * 2)
    }

    /// Offset that centers a `content`-sized board inside a `bounds`-sized view.
    /// Never negative: a view smaller than its content stays pinned to the
    /// origin so scrolling starts at the board's top-left corner.
    public static func centeringOffset(content: CGSize, in bounds: CGSize) -> CGPoint {
        CGPoint(x: max(0, (bounds.width - content.width) / 2),
                y: max(0, (bounds.height - content.height) / 2))
    }

    /// Separating-Axis-Theorem penetration depth between two convex polygons.
    /// Returns 0 when disjoint, otherwise the minimum overlap along any edge
    /// normal (> 0). Used by the overlap regression test.
    public static func penetration(_ a: [CGPoint], _ b: [CGPoint]) -> CGFloat {
        func axes(_ poly: [CGPoint]) -> [CGPoint] {
            var out: [CGPoint] = []
            for i in 0..<poly.count {
                let p1 = poly[i], p2 = poly[(i + 1) % poly.count]
                let ex = p2.x - p1.x, ey = p2.y - p1.y
                let len = max(hypot(ex, ey), 0.0001)
                out.append(CGPoint(x: -ey / len, y: ex / len))
            }
            return out
        }
        var best = CGFloat.greatestFiniteMagnitude
        for ax in axes(a) + axes(b) {
            let pa = a.map { $0.x * ax.x + $0.y * ax.y }
            let pb = b.map { $0.x * ax.x + $0.y * ax.y }
            let overlap = min(pa.max()!, pb.max()!) - max(pa.min()!, pb.min()!)
            if overlap <= 0 { return 0 }
            best = min(best, overlap)
        }
        return best
    }
}
