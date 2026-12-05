// Copyright (c) 2026 The TOTEM ZMK Contributors
// SPDX-License-Identifier: MIT

import AppKit
import BleWidgetCore

/// Draws the physical keymap as a floating "keyboard on glass" HUD: each key is
/// a rounded cap with a hairline stroke, and the whole cluster is wrapped in a
/// single continuous outline so it reads as one keyboard, not a web page.
///
/// All geometry comes from `KeymapGeometry` (shared with the overlap tests).
/// The view works in ZMK's y-DOWN space and applies ONE flip into AppKit's
/// y-UP space for the entire board — rotation sign therefore cannot desync
/// from the axis the way the old per-key flip did.
final class KeymapView: NSView {
    private var snapshot: KeymapSnapshot?
    private var layerIndex: Int = 0

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
    }

    required init?(coder: NSCoder) { fatalError() }

    func update(snapshot: KeymapSnapshot, layer: Int) {
        self.snapshot = snapshot
        self.layerIndex = min(layer, max(0, snapshot.bindings.count - 1))
        invalidateIntrinsicContentSize()
        needsDisplay = true
    }

    override var isFlipped: Bool { true }

    override var intrinsicContentSize: NSSize {
        guard let snapshot, !snapshot.keys.isEmpty else {
            return NSSize(width: 320, height: 180)
        }
        return KeymapGeometry.contentSize(of: snapshot.keys)
    }

    /// Maps a board-space point (y-DOWN, pre-padding) to view space (y-UP).
    private func toView(_ p: CGPoint, board: CGRect) -> CGPoint {
        CGPoint(x: p.x - board.minX + KeymapGeometry.boardPadding,
                y: p.y - board.minY + KeymapGeometry.boardPadding)
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let snapshot, snapshot.bindings.indices.contains(layerIndex) else { return }
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        let layerNames = snapshot.meta.layerNames
        let bindings = snapshot.bindings[layerIndex]
        let board = KeymapGeometry.boardBounds(of: snapshot.keys)

        // The panel enforces a 400 px content width so the HUD does not resize
        // on every layer switch, but a 6-key plate is only ~240 px wide. Center
        // the board horizontally in the extra space; a board that fills the
        // view keeps the old top-left origin (offset 0).
        let offset = KeymapGeometry.centeringOffset(
            content: KeymapGeometry.contentSize(of: snapshot.keys),
            in: bounds.size
        )
        ctx.saveGState()
        ctx.translateBy(x: offset.x, y: offset.y)
        defer { ctx.restoreGState() }

        // Board outline: union of every key's convex hull, dilated slightly so
        // the ring sits just outside the caps. Drawn first, under the keys.
        let outline = NSBezierPath()
        for key in snapshot.keys {
            let pts = KeymapGeometry.corners(of: key).map { toView($0, board: board) }
            let sub = NSBezierPath()
            sub.move(to: pts[0])
            for p in pts.dropFirst() { sub.line(to: p) }
            sub.close()
            outline.append(sub)
        }

        for (i, key) in snapshot.keys.enumerated() {
            let pts = KeymapGeometry.corners(of: key).map { toView($0, board: board) }

            let cap = NSBezierPath()
            cap.move(to: pts[0])
            for p in pts.dropFirst() { cap.line(to: p) }
            cap.close()

            let isUnknown = i < bindings.count && bindings[i].behaviorID == .unknown
            let fill = isUnknown
                ? NSColor.secondaryLabelColor.withAlphaComponent(0.10)
                : NSColor.labelColor.withAlphaComponent(0.08)
            fill.setFill()
            cap.fill()
            NSColor.labelColor.withAlphaComponent(0.28).setStroke()
            cap.lineWidth = 1
            cap.stroke()

            let label = i < bindings.count
                ? bindings[i].displayLabel(layerNames: layerNames)
                : "?"
            drawLabel(label, in: pts, rotated: key.r != 0, dim: isUnknown, ctx: ctx)
        }
    }

    /// Draws a centered label inside a (possibly rotated) key quad. The text is
    /// rotated to match the cap so thumb keys stay readable.
    private func drawLabel(_ text: String, in pts: [CGPoint], rotated: Bool, dim: Bool, ctx: CGContext) {
        let center = CGPoint(
            x: (pts[0].x + pts[1].x + pts[2].x + pts[3].x) / 4,
            y: (pts[0].y + pts[1].y + pts[2].y + pts[3].y) / 4
        )
        let fontSize = Self.fontSize(for: text)
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedSystemFont(ofSize: fontSize, weight: .medium),
            .foregroundColor: NSColor.labelColor.withAlphaComponent(dim ? 0.4 : 0.95),
        ]
        let size = (text as NSString).size(withAttributes: attrs)

        ctx.saveGState()
        if rotated {
            // The edge pts[0]->pts[1] is the cap's top edge; its angle gives the
            // cap rotation. Rotate the label to match.
            let angle = atan2(pts[1].y - pts[0].y, pts[1].x - pts[0].x)
            ctx.translateBy(x: center.x, y: center.y)
            ctx.rotate(by: angle)
            ctx.translateBy(x: -center.x, y: -center.y)
        }
        let origin = CGPoint(x: center.x - size.width / 2, y: center.y - size.height / 2)
        (text as NSString).draw(at: origin, withAttributes: attrs)
        ctx.restoreGState()
    }

    /// Shrink the font for long labels (e.g. "NAVI/⌫", "BT NXT") so they fit a
    /// 48 px cap without clipping.
    private static func fontSize(for text: String) -> CGFloat {
        switch text.count {
        case 0...2: return 13
        case 3...4: return 10
        case 5...6: return 8
        default:    return 7
        }
    }
}
