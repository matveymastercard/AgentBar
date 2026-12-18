import AppKit

func ink(_ hex: Int) -> NSColor {
    NSColor(
        srgbRed: CGFloat(hex >> 16) / 255, green: CGFloat((hex >> 8) & 255) / 255,
        blue: CGFloat(hex & 255) / 255, alpha: 1)
}

enum Face: Equatable {
    case eyes
    case prompt(cursor: Bool)

    init(_ activity: Activity, frame: Int) {
        switch activity {
        case .thinking, .writing, .running, .reading, .tool:
            self = .prompt(cursor: frame % 8 < 4)
        case .idle, .waiting, .stopped, .done:
            self = .eyes
        }
    }
}

enum Mascot {
    static func paint(_ rect: NSRect, _ action: Activity, _ frame: Int) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        ctx.saveGState()
        defer { ctx.restoreGState() }
        ctx.setShouldAntialias(false)
        let unit = min(rect.width / 44, rect.height / 50)
        ctx.translateBy(x: rect.midX - 22 * unit, y: rect.midY - 25 * unit)
        ctx.scaleBy(x: unit, y: unit)
        let edge = 0x091634
        let shadow = 0x2847af
        let snow = 0xaffbff
        let tick = frame % 16
        let active = [Activity.running, .writing, .reading, .tool].contains(action)
        let bounce = action == .done ? [0, -1, -2, -2, -1, 0, 0, 0][tick % 8] : 0
        let nod = active ? (tick % 4 < 2 ? 1 : 0) : (tick > 8 ? 1 : 0)
        func box(_ x: Int, _ y: Int, _ w: Int, _ h: Int, _ color: Int) {
            ctx.setFillColor(ink(color).cgColor)
            ctx.fill(CGRect(x: x, y: y + bounce, width: w, height: h))
        }
        func round(_ x: Int, _ y: Int, _ w: Int, _ h: Int, _ color: Int, _ radius: Int = 2) {
            box(x + radius, y, w - radius * 2, h, color)
            box(x, y + radius, w, h - radius * 2, color)
            if radius > 1 { box(x + 1, y + 1, w - 2, h - 2, color) }
        }
        for i in [0, 1] {
            let foot = 14 + i * 10
            let step = active && (tick / 3) % 2 == i ? 1 : 0
            round(foot, 41 - step, 8, 9, edge)
            round(foot + 1, 42 - step, 6, 7, shadow, 1)
            box(foot + 2, 43 - step, 5, 4, 0x3e65d1)
            let arm = i == 0 ? 6 : 32
            let lift = action == .done ? -6 : (active ? -step * 3 : 0)
            round(arm + (i == 0 ? 2 : -2), 34, 7, 8, edge)
            round(arm, 37 + lift, 7, 8, edge)
            round(arm + 1, 36 + lift, 5, 8, shadow)
            round(arm + 2, 36 + lift, 4, 6, 0x5279e6, 1)
        }
        round(12, 31, 21, 14, edge, 4)
        round(13, 32, 19, 12, shadow, 3)
        round(14, 34, 17, 9, 0x4877e9)
        round(15, 35, 16, 7, 0x638dff)
        for i in 0...2 {
            box(19 + i * 2, 36 + i, 2, 1, 0xf5ffff)
            box(19 + i * 2, 40 - i, 2, 1, 0xf5ffff)
        }
        box(26, 38, 4, 1, 0xffffff)

        let spans = [
            (15, 22), (13, 24), (12, 31), (11, 33), (10, 34), (10, 35), (9, 36), (9, 37),
            (6, 37), (5, 38), (4, 40), (3, 41), (2, 41), (2, 42), (1, 42), (1, 43),
            (0, 43), (0, 43), (0, 43), (0, 43), (0, 43), (1, 43), (1, 43), (2, 42),
            (3, 42), (3, 42), (3, 42), (3, 41), (4, 40), (5, 39), (6, 38), (7, 37), (9, 35), (12, 33),
        ]
        let y0 = nod + 1
        for (y, (l, r)) in spans.enumerated() {
            box(l, y + y0, r - l, 1, edge)
        }
        for y in 1..<(spans.count - 1) {
            let left = max(spans[y].0 + 1, spans[y - 1].0, spans[y + 1].0)
            let right = min(spans[y].1 - 1, spans[y - 1].1, spans[y + 1].1)
            let palette = [0x94baff, 0x79a4ff, 0x719dfc, 0x6792fa, 0x5883f0, 0x4267d6]
            box(left, y + y0, right - left, 1, palette[min(5, (y + 1) / 6)])
            if y > 11 { box(left, y + y0, 2, 1, 0x4166d3) }
            if y > 15 && y < 22 { box(left + 2, y + y0, 3, 1, 0x527df0) }
            if y >= 23 { box(right - 2, y + y0, 2, 1, 0x3458bf) }
        }
        box(24, y0 + 2, 2, 1, edge)
        box(25, y0 + 3, 1, 1, 0x5178e3)
        box(5, y0 + 22, 6, 1, 0x416ad6)
        box(4, y0 + 23, 2, 1, 0x3458bf)
        box(6, y0 + 10, 4, 1, 0x94baff)
        box(5, y0 + 11, 2, 1, 0x94baff)
        round(11, 13 + y0, 27, 17, edge, 3)
        round(12, 14 + y0, 25, 15, 0x202e65, 3)
        box(14, 14 + y0, 21, 1, 0x192659)
        if case .prompt(let cursor) = Face(action, frame: frame) {
            for i in 0...3 {
                box(16 + i * 2, 17 + y0 + i, 3, 2, snow)
                box(16 + i * 2, 24 + y0 - i, 3, 2, snow)
            }
            if cursor { box(26, 24 + y0, 8, 2, snow) }
            return
        }
        for x in [15, 26] {
            let y = 21 + y0
            if action == .idle || action == .done {
                let s = action == .done ? -1 : 1
                box(x, y, 1, 1, snow)
                box(x + 1, y + s, 1, 1, snow)
                box(x + 2, y + 2 * s, 3, 1, snow)
                box(x + 5, y + s, 1, 1, snow)
                box(x + 6, y, 1, 1, snow)
            } else if tick == 15 {
                box(x + 1, y + 1, 5, 1, snow)
            } else {
                round(x + 1, y - 2, 4, action == .waiting ? 7 : 5, snow, 1)
            }
        }
    }

    static func image(_ size: CGFloat, _ action: Activity = .idle, _ frame: Int = 0) -> NSImage {
        NSImage(size: NSSize(width: size, height: size), flipped: true) { rect in
            paint(rect, action, frame)
            return true
        }
    }
}
