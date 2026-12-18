import AppKit

final class PickerBar {
    let kind: PickerKind
    let options: [PickerOption]
    let model: String
    private(set) var current: Int?
    private(set) var pending = false
    var onBack: (() -> Void)?
    var onSelect: ((PickerOption) -> Void)?
    private var width: CGFloat = 0
    private var down: CGFloat?
    var canRefresh: Bool { down == nil && !pending && !ribbon.captured && !ribbon.moving }
    let ribbon = RibbonScroll()
    private var dragged = false
    private var tracking: Int?
    private var flash: TimeInterval = -.infinity
    private var cells: [NSRect] = []
    private let back: CGFloat = 37
    private let blue = ink(0x84c3ff)
    private var infinity: Int? { options.firstIndex { $0.id == "persistent" } }
    private var stops: Int { options.count - (infinity == nil ? 0 : 1) }
    private var trackStart: CGFloat { width > 540 ? 164 : 145 }
    private var trackEnd: CGFloat { width - (infinity == nil ? 16 : 54) }
    private var selection: Int? { tracking ?? current }
    var animated: Bool {
        guard kind == .effort, let i = selection else { return false }
        return options[i].energy >= 5
    }

    init(kind: PickerKind, options: [PickerOption], model: String, current: String, width: CGFloat) {
        self.kind = kind
        self.options = options
        self.model = model
        self.current = options.firstIndex { $0.matches(current) }
        self.width = width
        if kind == .model {
            layoutCells()
            if let current = self.current {
                ribbon.jump(to: cells[current].midX - (width + back) / 2)
            }
        }
    }

    private func layoutCells() {
        var x = back
        cells = options.map { option in
            let textWidth = (option.title as NSString).size(withAttributes: [
                .font: NSFont.systemFont(ofSize: 12, weight: .semibold)
            ]).width
            let w = min(width - back, ceil(textWidth) + 35)
            let rect = NSRect(x: x, y: 1, width: w, height: 28)
            x += w + 5
            return rect
        }
        ribbon.resize((cells.last?.maxX ?? 0) - width)
    }

    func scrollTarget(at x: CGFloat) -> RibbonScroll? {
        kind == .model && !pending && x >= back && x < width ? ribbon : nil
    }

    func wheel(_ delta: CGFloat) {
        cancel()
        if kind == .model { ribbon.jump(to: ribbon.position + delta) }
    }

    private func pos(_ index: Int) -> CGFloat {
        trackStart + CGFloat(index) / CGFloat(max(1, stops - 1)) * (trackEnd - trackStart)
    }

    private func hit(_ x: CGFloat) -> Int? {
        guard x >= back, x < width else { return nil }
        if kind == .model {
            return cells.firstIndex(where: { $0.contains(NSPoint(x: x + ribbon.position, y: 15)) })
        }
        guard x >= trackStart - 14, stops > 0 else { return nil }
        if let infinity, x >= width - 32 { return infinity }
        guard x <= trackEnd + 14 else { return nil }
        let fraction = (x - trackStart) / max(1, trackEnd - trackStart)
        return min(stops - 1, max(0, Int((fraction * CGFloat(stops - 1)).rounded())))
    }

    func begin(_ x: CGFloat, now: TimeInterval) {
        guard !pending else { return }
        down = x
        dragged = false
        tracking = hit(x)
        flash = now
    }

    func move(_ x: CGFloat, now: TimeInterval) {
        guard let down else { return }
        if abs(x - down) > 7 { dragged = true }
        if kind == .model {
            if dragged { tracking = nil }
        } else if let start = hit(down), start != infinity {
            let next = hit(min(x, trackEnd))
            if next != tracking { flash = now }
            tracking = next
        }
    }

    func end(_ x: CGFloat, now: TimeInterval) {
        guard let down else { return }
        move(x, now: now)
        defer { cancel() }
        if down < back && !dragged && x >= 0 && x < back { onBack?(); return }
        guard let index = tracking, hit(x) == index else { return }
        pending = true
        current = index
        onSelect?(options[index])
    }

    func cancel() {
        down = nil
        tracking = nil
    }

    func draw(_ view: Strip, now: TimeInterval, reduced: Bool) {
        if width != view.bounds.width {
            width = view.bounds.width
            if kind == .model { layoutCells() }
        }
        NSColor.black.setFill()
        view.bounds.fill()
        view.pill(NSRect(x: 0, y: 1, width: 32, height: 28), ink(0x27282b), 7)
        let arrow = NSBezierPath()
        arrow.move(to: NSPoint(x: 18.5, y: 9))
        arrow.line(to: NSPoint(x: 12.5, y: 15))
        arrow.line(to: NSPoint(x: 18.5, y: 21))
        arrow.lineWidth = 2.2
        arrow.lineCapStyle = .round
        arrow.lineJoinStyle = .round
        NSColor.white.setStroke()
        arrow.stroke()
        if kind == .model {
            NSGraphicsContext.saveGraphicsState()
            NSBezierPath(rect: NSRect(x: back, y: 0, width: width - back, height: 30)).addClip()
            for (index, cell) in cells.enumerated() {
                let r = cell.offsetBy(dx: -ribbon.position, dy: 0)
                guard r.maxX > back, r.minX < width else { continue }
                let selected = current == index
                view.pill(r, tracking == index ? ink(0x385893) : selected ? ink(0x143566) : ink(0x212327), 7)
                if selected { view.drawText("✓", r.minX + 6, 6, 16, 13, blue, .bold, center: true) }
                view.drawText(options[index].title, r.minX + (selected ? 15 : 0), 7,
                              r.width - (selected ? 15 : 0), 12, .white, .semibold, center: true)
            }
            NSGraphicsContext.restoreGraphicsState()
            return
        }
        let selected = selection.map { options[$0] }
        let power = selected?.energy ?? 0
        let persistent = power == 6
        let color = persistent ? ink(0xd0a6ff) : power == 5 ? ink(0xb083ff) : blue
        let labelWidth = trackStart - back - 17
        view.drawText(selected?.displayTitle ?? tr("Уровень", "Effort"), back, 0, labelWidth, 12, color, .semibold, center: true)
        view.drawText(model, back, 15, labelWidth, 10, ink(0xb2b4bb), .medium, center: true)
        guard stops > 0, trackEnd > trackStart else { return }
        let bar = NSRect(x: trackStart - 11, y: 4, width: trackEnd - trackStart + 22, height: 22)
        view.pill(bar, ink(0x343437), 11)
        let thumb = persistent ? width - 15 : pos(selection ?? 0)
        if let index = selection {
            let right = persistent ? width - 4 : min(bar.maxX, thumb + 4)
            let filled = NSRect(x: bar.minX, y: 4, width: right - bar.minX, height: 22)
            if power >= 5 {
                stars(in: filled, persistent: persistent, time: reduced ? 0 : now, pulse: reduced ? 0 : max(0, 1 - (now - flash) * 2.5))
            } else {
                view.pill(filled, ink(0x007aff), 11)
            }
            for n in 0..<stops where n != index && !persistent {
                let side: CGFloat = 3.8
                NSColor.white.withAlphaComponent(n < index ? 0.37 : 0.24).setFill()
                NSBezierPath(ovalIn: NSRect(x: pos(n) - side / 2, y: 15 - side / 2, width: side, height: side)).fill()
            }
        } else {
            for n in 0..<stops {
                ink(0x797980).setFill()
                NSBezierPath(ovalIn: NSRect(x: pos(n) - 2, y: 13, width: 4, height: 4)).fill()
            }
        }
        if let index = selection, index != infinity {
            NSColor.white.setFill()
            NSBezierPath(ovalIn: NSRect(x: thumb - 12.5, y: 2.5, width: 25, height: 25)).fill()
        }
        if infinity != nil {
            NSColor.white.setFill()
            NSBezierPath(ovalIn: NSRect(x: width - 27.5, y: 2.5, width: 25, height: 25)).fill()
            let symbol = NSBezierPath()
            for step in 0...64 {
                let t = CGFloat(step) * .pi / 32
                let p = NSPoint(x: width - 15 + 6.3 * cos(t), y: 15 + 3.05 * sin(2 * t))
                if step == 0 { symbol.move(to: p) } else { symbol.line(to: p) }
            }
            symbol.lineWidth = 1.4
            (persistent ? ink(0x6439bb) : ink(0x55555a)).setStroke()
            symbol.stroke()
        }
    }

    private func stars(in r: NSRect, persistent: Bool, time t: Double, pulse: Double) {
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        let clip = NSBezierPath(roundedRect: r, xRadius: 11, yRadius: 11)
        clip.addClip()
        let colors = persistent ? [0x271449, 0x593176, 0x352054] : [0x1644da, 0x7451ff, 0x913cf1]
        NSGradient(colors: colors.map(ink))?.draw(in: r, angle: 0)
        let middle = NSPoint(x: r.midX + r.width * 0.39 * sin(t * 1.7), y: 14)
        let glow = ink(persistent ? 0xc499ff : 0xdab6ff)
        NSGradient(starting: glow.withAlphaComponent(0.33 + pulse * 0.24), ending: glow.withAlphaComponent(0))?
            .draw(fromCenter: middle, radius: 0, toCenter: middle, radius: r.width * 0.32, options: [])
        for i in 0..<Int(r.width / (persistent ? 6 : 8)) {
            let k = Double(i)
            let x = (k * 0.61803399 + t * (0.03 + 0.02 * sin(k))).truncatingRemainder(dividingBy: 1)
            let y = (k * 0.41421356).truncatingRemainder(dividingBy: 1)
            let light = (1 + sin(k * 23.1 + t * 3.2)) * 0.5
            let radius = 0.36 + light * 0.68 + pulse * 0.35
            NSColor.white.withAlphaComponent(0.22 + light * 0.67).setFill()
            NSBezierPath(ovalIn: NSRect(x: r.minX + r.width * x - radius,
                y: r.minY + 2 + (r.height - 4) * y + sin(k + t) - radius,
                width: 2 * radius, height: 2 * radius)).fill()
        }
    }
}
