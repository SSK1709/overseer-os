//
//  OverseerReplyPlacement.swift
//  Sentient OS macOS
//
//  Where the Overseer's reply sits while you're zoomed into a solar system: on the side of the
//  screen the Overseer lies toward from that system. Pure geometry, so it's tested on its own.
//  Doc: Overseer/Ask/Documentation - Ask the Overseer.md
//

import CoreGraphics

enum OverseerReplyPlacement {
    /// Keeps clear of the screen's edges, the top bar and the chat box.
    static let margin: CGFloat = 28, topClear: CGFloat = 96, bottomClear: CGFloat = 150

    /// Where the box goes to sit on the Overseer's side of a system: along the line from the system
    /// to the Overseer, out to near the screen's edge (an ellipse inside the margins), kept clear of
    /// the top bar and the chat box.
    static func toward(_ overseer: CGPoint, from system: CGPoint, size: CGSize, box: CGSize) -> CGPoint {
        var dx = overseer.x - system.x, dy = overseer.y - system.y
        let length = max(1, (dx * dx + dy * dy).squareRoot())
        dx /= length; dy /= length
        let center = CGPoint(x: size.width / 2, y: size.height / 2)
        let rx = max(0, size.width / 2 - box.width / 2 - margin)
        let ry = max(0, size.height / 2 - box.height / 2 - margin)
        var p = CGPoint(x: center.x + dx * rx, y: center.y + dy * ry)
        p.x = min(max(p.x, box.width / 2 + margin), size.width - box.width / 2 - margin)
        p.y = min(max(p.y, topClear + box.height / 2), size.height - bottomClear - box.height / 2)
        return p
    }
}
