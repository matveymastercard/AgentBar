import AppKit

enum Page: Int, CaseIterable { case live, commands, stats, details }

func compact(_ value: Int?) -> String {
    guard let n = value else { return "—" }
    if n >= 1_000_000 { return String(format: "%.2fM", Double(n) / 1e6) }
    if n >= 1000 { return String(format: "%.1fk", Double(n) / 1e3).replacingOccurrences(of: ".0k", with: "k") }
    return String(n)
}

final class Strip: NSView {
    var page = Page.live { didSet { closePicker(); needsDisplay = true } }
    var state = Snapshot() {
        didSet {
            needsDisplay = true
            guard let picker, picker.canRefresh else { return }
            let value = picker.kind == .model ? state.model : state.effort
            let selected = picker.options.firstIndex { $0.matches(value) }
            let model = state.catalog.models.first { $0.matches(state.model) }?.title ?? state.model
            if selected != picker.current || (picker.kind == .effort && model != picker.model) {
                openPicker(picker.kind)
            }
        }
    }
    var onCommand: ((String, Bool) -> Void)?
    var onChoice: ((PickerOption) -> Void)?
    var animatePicker = true
    private(set) var picker: PickerBar?
    private var shimmer: Timer?
    private var reduced = false
    var uptime: () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }
    private let holdDuration = 0.7
    private let fillDelay = 0.1
    private var press: (command: String, time: TimeInterval, point: NSPoint)?
    private var animation: Timer?
    private var touchID: NSObjectProtocol?
    var frameIndex = 0
    var notice: (String, Date)?
    let commandRibbon = RibbonScroll()
    private var activeRibbon: RibbonScroll?
    private var momentumTimer: Timer?
    var scroll: CGFloat { commandRibbon.position }
    private var start: CGFloat?
    private var dragged = false
    private var hits = [(NSRect, String)]()
    private var laidOut = [String]()
    private var tabWidth: CGFloat { bounds.width < 540 ? 33 : 40 }
    private var area: CGFloat { bounds.width - tabWidth * 3 - 10 }
    private let accent = ink(0x86acff)
    private let dim = ink(0xadbbd0)
    private let green = ink(0x66e8ad)
    private let inactive = ink(0x202226)
    override var isFlipped: Bool { true }
    override var intrinsicContentSize: NSSize { NSSize(width: 700, height: 30) }
    override init(frame: NSRect) {
        super.init(frame: frame)
        allowedTouchTypes = [.direct]
        setContentHuggingPriority(.init(1), for: .horizontal)
        setContentCompressionResistancePriority(.init(750), for: .horizontal)
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
    }
    required init?(coder: NSCoder) { fatalError() }

    func drawText(
        _ string: String, _ x: CGFloat, _ y: CGFloat, _ width: CGFloat,
        _ size: CGFloat, _ color: NSColor, _ weight: NSFont.Weight = .medium,
        center: Bool = false, mono: Bool = false
    ) {
        guard width > 1 else { return }
        let style = NSMutableParagraphStyle()
        style.lineBreakMode = .byTruncatingTail
        if center { style.alignment = .center }
        let font =
            mono
            ? NSFont.monospacedDigitSystemFont(ofSize: size, weight: weight)
            : NSFont.systemFont(ofSize: size, weight: weight)
        (string as NSString).draw(
            in: NSRect(x: x, y: y, width: width, height: 22),
            withAttributes: [.font: font, .foregroundColor: color, .paragraphStyle: style])
    }
    func pill(_ r: NSRect, _ color: NSColor, _ radius: CGFloat = 5) {
        color.setFill()
        NSBezierPath(roundedRect: r, xRadius: radius, yRadius: radius).fill()
    }
    override func draw(_ dirtyRect: NSRect) {
        if let ribbon = activeRibbon, ribbon.moving {
            ribbon.advance(to: uptime())
            if !ribbon.moving { stopScroll() }
        }
        NSColor.black.setFill()
        bounds.fill()
        guard area > 80 else { return }
        if let picker {
            picker.draw(self, now: uptime(), reduced: reduced)
            return
        }
        let now = Date()
        NSGraphicsContext.saveGraphicsState()
        NSBezierPath(rect: NSRect(x: 0, y: 0, width: area, height: 30)).addClip()
        if let (msg, until) = notice, now < until {
            drawText(msg, 5, 6, area - 10, 13, accent, .semibold, center: true)
        } else if page == .commands {
            drawCommands()
        } else {
            Mascot.paint(NSRect(x: 2, y: 0, width: 30, height: 30), state.activity, frameIndex)
            if page == .live { drawStatus(now) } else { drawMetrics(now) }
        }
        NSGraphicsContext.restoreGraphicsState()
        drawTabs()
    }

    private func drawStatus(_ now: Date) {
        let color = state.activity == .done ? green : (state.activity == .waiting ? ink(0xffc777) : accent)
        let active = state.started != nil && state.ended == nil
        let title = state.updated == nil ? tr("Жду сессию Codex", "Waiting for Codex") : state.activity.title
        let dots = active ? String(repeating: ".", count: (frameIndex / 3) % 4) : ""
        let width = min(
            area * 0.49,
            ceil(
                (title as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: 14, weight: .bold)])
                    .width) + 19)
        drawText(title + dots, 40, 6, width, 14, .white, .bold)
        let x = width + 48
        if state.started != nil {
            pill(NSRect(x: x, y: 4, width: 70, height: 22), ink(0x141f36))
            drawText(state.elapsed(now), x, 7, 70, 12, color, .semibold, center: true, mono: true)
        }
        let origin = x + (state.started == nil ? 0 : 80)
        drawText(
            area - origin > 135 ? "Codex  /  " + state.project : state.project, origin, 7, area - origin - 22,
            12, dim)
        drawText("›", area - 18, 2, 16, 19, dim, .medium, center: true)
    }

    private func drawMetrics(_ now: Date) {
        let full = area > 555
        let small = area < 490
        let w = (area - 38) / CGFloat(small ? 4 : 5)
        var x: CGFloat = 38
        func field(
            _ label: String, _ value: String, _ ratio: Double? = nil, warning: Bool = false,
            width: CGFloat? = nil
        ) {
            let span = width ?? w
            let length = span - 4
            drawText(label, x, 1, length, small ? 8.5 : 9, dim, .bold)
            if let ratio {
                let pct = min(100, max(0, ratio))
                let bar = max(8, length - 33)
                pill(NSRect(x: x, y: 18, width: bar, height: 5), ink(0x34373e), 2)
                if pct > 0 {
                    pill(
                        NSRect(x: x, y: 18, width: max(2, bar * pct / 100), height: 5),
                        warning ? ink(0xffa05b) : green, 2)
                }
                drawText("\(Int(pct.rounded()))%", x + bar + 3, 13, 37, 11, .white, .bold, mono: true)
            } else {
                drawText(value, x, 12, length, small ? 11 : 12, .white, .semibold, mono: true)
            }
            x += span
        }
        func limit(_ title: String, _ item: Limit?) {
            guard let item else {
                field(title, "—")
                return
            }
            let expired = (item.reset ?? .distantFuture) <= now
            let period = small ? title.replacingOccurrences(of: " ", with: "") : title
            let reset = item.label(at: now)
            field(period + " · " + reset, "—", expired ? nil : item.remaining, warning: item.used > 85)
        }
        func context() {
            if small, let n = state.context, let total = state.window, total > 0 {
                let occupied = Double(n) * 100 / Double(total)
                field(tr("КОНТЕКСТ", "CONTEXT"), "", occupied, warning: occupied > 85, width: w * 0.88)
            } else {
                field(tr("КОНТЕКСТ", "CONTEXT"), compact(state.context) + "/" + compact(state.window))
            }
        }
        if page == .details {
            field(tr("МОДЕЛЬ  ", "MODEL  ") + state.effort.uppercased(), state.model, width: w * 1.12)
            context()
            limit(tr("5 Ч", "5 H"), state.short)
            limit(tr("7 Д", "7 D"), state.week)
            if !small { field(tr("ПРОЕКТ", "PROJECT"), state.project, width: w * 0.88) }
        } else {
            limit(tr("5 Ч", "5 H"), state.short)
            limit(tr("7 Д", "7 D"), state.week)
            if !small { context() }
            field(full ? tr("ТОКЕНЫ СЕГОДНЯ", "TOKENS TODAY") : tr("ТОКЕНЫ", "TOKENS"), compact(state.tokens), width: w * (small ? 0.78 : 0.91))
            let rest = (area - x) / 2
            field(small ? tr("ЗАПР.", "REQ.") : tr("ЗАПРОСЫ", "REQUESTS"), String(state.prompts), width: rest)
            field(small ? tr("СЕСС.", "SESS.") : tr("СЕССИИ", "SESSIONS"), String(state.sessions), width: rest)
        }
    }

    private func drawFill(_ rect: NSRect, from point: NSPoint, progress: CGFloat, label: String) {
        let dx = max(rect.maxX - point.x, point.x - rect.minX)
        let dy = max(rect.maxY - point.y, point.y - rect.minY)
        let reach = hypot(dx, dy) + 1
        let slow = min(1, progress / 0.76)
        let burst = max(0, (progress - 0.76) / 0.24)
        let jump = burst * burst * (3 - 2 * burst)
        let base = 3 + min(16, reach * 0.36) * slow
        let radius = base + (reach - base) * jump
        let circle = NSBezierPath(ovalIn: NSRect(
            x: point.x - radius, y: point.y - radius, width: radius * 2, height: radius * 2))
        NSGraphicsContext.saveGraphicsState()
        NSBezierPath(roundedRect: rect, xRadius: 6, yRadius: 6).addClip()
        circle.addClip()
        let center = ink(0x75ffb5)
        let edge = ink(0x20ec85)
        NSGradient(starting: center, ending: edge)?.draw(
            fromCenter: point, radius: 0, toCenter: point, radius: radius, options: [.drawsAfterEndingLocation])
        drawText(label, rect.minX, 6, rect.width, 13, ink(0x062b1a), .semibold, center: true)
        NSGraphicsContext.restoreGraphicsState()
    }

    private func layoutCommands() {
        if laidOut != state.commands {
            laidOut = state.commands
            var x: CGFloat = 2
            hits = laidOut.map { command in
                let extra: CGFloat = BarCommand.named(command)?.mode == .hold ? 0 : 13
                let font = NSFont.systemFont(ofSize: 13, weight: .semibold)
                let w = ceil((command as NSString).size(withAttributes: [.font: font]).width) + 27 + extra
                defer { x += w + 5 }
                return (NSRect(x: x, y: 1, width: w, height: 28), command)
            }
        }
        commandRibbon.resize((hits.last?.0.maxX ?? 0) + 5 - area)
    }

    private func drawCommands() {
        layoutCommands()
        for (cell, command) in hits {
            let r = cell.offsetBy(dx: -scroll, dy: 0)
            guard r.maxX > 0 && r.minX < area else { continue }
            let mode = BarCommand.named(command)?.mode ?? .manual
            let extra: CGFloat = mode == .hold ? 0 : 13
            let selected = press?.command == command && mode != .hold
            pill(r, selected ? ink(0x394358) : inactive, 6)
            drawText(command, r.minX, 6, r.width - extra, 13, .white, .semibold, center: true)
            switch mode {
            case .picker: drawText("›", r.maxX - 20, 2, 14, 19, accent, .semibold, center: true)
            case .manual: drawText("…", r.maxX - 23, 5, 16, 13, dim, .semibold, center: true)
            case .hold: break
            }
            if mode == .hold, let press, press.command == command, uptime() - press.time >= fillDelay {
                let progress = min(1, (uptime() - press.time - fillDelay) / (holdDuration - fillDelay))
                drawFill(r, from: press.point, progress: progress, label: command)
            }
        }
    }

    private func drawTabs() {
        let selection = page == .details ? 0 : page.rawValue
        let left = bounds.width - 3 * tabWidth
        pill(NSRect(x: left, y: 1, width: 3 * tabWidth, height: 28), inactive, 7)
        for i in 0..<3 {
            let x = left + CGFloat(i) * tabWidth
            if i == selection {
                pill(NSRect(x: x + 1, y: 2, width: tabWidth - 2, height: 26), ink(0x354e81), 6)
            }
            let color: NSColor = i == selection ? .white : dim
            let mid = x + tabWidth / 2
            switch i {
            case 0: Mascot.paint(NSRect(x: mid - 12, y: 3, width: 24, height: 24), state.activity, frameIndex)
            case 1: drawText("/", x, 3, tabWidth, 18, color, .bold, center: true)
            default:
                for n in 0...2 {
                    let h = CGFloat(8 + n * 4)
                    pill(NSRect(x: mid - 8 + CGFloat(n * 6), y: 23 - h, width: 4, height: h), color, 1)
                }
            }
        }
    }

    func showNotice(_ message: String) {
        closePicker()
        cancelPress()
        notice = (message, Date().addingTimeInterval(1.7))
        needsDisplay = true
    }

    func closePicker() {
        stopScroll()
        shimmer?.invalidate()
        shimmer = nil
        picker = nil
        needsDisplay = true
    }

    func openPicker(_ kind: PickerKind) {
        closePicker()
        notice = nil
        let options = state.catalog.options(kind, model: state.model)
        guard !options.isEmpty else { showNotice(tr("Список вариантов Codex недоступен", "Codex options unavailable")); return }
        let model = state.catalog.models.first { $0.matches(state.model) }?.title ?? state.model
        let bar = PickerBar(kind: kind, options: options, model: model,
            current: kind == .model ? state.model : state.effort, width: bounds.width)
        bar.onBack = { [weak self] in self?.closePicker() }
        bar.onSelect = { [weak self] option in
            guard let self else { return }
            guard self.state.catalog.options(kind, model: self.state.model).contains(option) else {
                self.showNotice(tr("Список изменился · открой ещё раз", "Options changed · reopen the list"))
                return
            }
            self.onChoice?(option)
        }
        picker = bar
        reduced = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        if kind == .effort && !reduced {
            let timer = Timer(timeInterval: 1 / 30, repeats: true) { [weak self] timer in
                guard let self, let picker = self.picker else { timer.invalidate(); return }
                if picker.animated && self.animatePicker { self.needsDisplay = true }
            }
            shimmer = timer
            RunLoop.main.add(timer, forMode: .common)
        }
    }
    private func stopAnimation() {
        animation?.invalidate()
        animation = nil
        press = nil
        needsDisplay = true
    }
    private func stopScroll() {
        momentumTimer?.invalidate()
        momentumTimer = nil
        activeRibbon?.stop()
        activeRibbon = nil
    }

    func advanceScroll() {
        activeRibbon?.advance(to: uptime())
        needsDisplay = true
        if activeRibbon?.moving != true { stopScroll() }
    }

    private func releaseScroll(_ ribbon: RibbonScroll) {
        start = nil
        touchID = nil
        picker?.cancel()
        stopAnimation()
        ribbon.release(at: uptime())
        guard ribbon.moving else { stopScroll(); return }
        let timer = Timer(timeInterval: 1 / 60, repeats: true) { [weak self] timer in
            guard let self else { timer.invalidate(); return }
            self.advanceScroll()
        }
        momentumTimer = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    func cancelPress() {
        stopScroll()
        picker?.cancel()
        start = nil
        touchID = nil
        stopAnimation()
    }
    private func command(at x: CGFloat) -> String? {
        guard page == .commands, x >= 0, x < area, (notice?.1 ?? .distantPast) <= Date() else { return nil }
        return hits.first { $0.0.contains(NSPoint(x: x + scroll, y: 15)) }?.1
    }
    func begin(_ x: CGFloat, y: CGFloat = 15, at timestamp: TimeInterval? = nil) {
        stopAnimation()
        let target: RibbonScroll?
        if let picker {
            target = picker.scrollTarget(at: x)
        } else if page == .commands && x >= 0 && x < area && (notice?.1 ?? .distantPast) <= Date() {
            layoutCommands()
            target = commandRibbon
        } else {
            target = nil
        }
        if activeRibbon !== target { stopScroll() }
        momentumTimer?.invalidate()
        momentumTimer = nil
        activeRibbon = target
        target?.begin(x, at: timestamp ?? uptime(), reduced: NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
        if target?.captured == true { return }
        if let picker { picker.begin(x, now: uptime()); return }
        start = x
        dragged = false
        guard let command = command(at: x) else { return }
        press = (command, uptime(), NSPoint(x: x, y: min(29, max(1, y))))
        guard BarCommand.named(command)?.mode == .hold else { return }
        let timer = Timer(timeInterval: 1 / 60, repeats: true) { [weak self] timer in
            guard let self, let press = self.press else { timer.invalidate(); return }
            self.needsDisplay = true
            if self.uptime() - press.time >= self.holdDuration { timer.invalidate() }
        }
        timer.fireDate = Date().addingTimeInterval(fillDelay)
        animation = timer
        RunLoop.main.add(timer, forMode: .common)
    }
    func move(_ x: CGFloat, at timestamp: TimeInterval? = nil) {
        if let ribbon = activeRibbon {
            ribbon.drag(x, at: timestamp ?? uptime())
            if ribbon.captured {
                stopAnimation()
                picker?.cancel()
                return
            }
        }
        if let picker { picker.move(x, now: uptime()); needsDisplay = true; return }
        guard let start else { return }
        if !dragged && abs(x - start) > 7 {
            dragged = true
            stopAnimation()
        }
    }
    func finish(_ x: CGFloat, at timestamp: TimeInterval? = nil) {
        move(x, at: timestamp)
        if let ribbon = activeRibbon, ribbon.captured {
            releaseScroll(ribbon)
            return
        }
        stopScroll()
        if let picker {
            picker.end(x, now: uptime())
            touchID = nil
            needsDisplay = true
            return
        }
        guard start != nil else { return }
        defer { cancelPress() }
        guard !dragged, bounds.minX <= x, x < bounds.maxX else { return }
        if let press {
            guard command(at: x) == press.command else { return }
            switch BarCommand.named(press.command)?.mode {
            case .picker(let kind): openPicker(kind)
            case .hold: onCommand?(press.command, uptime() - press.time >= holdDuration)
            case .manual: onCommand?(press.command, false)
            case nil: break
            }
            return
        }
        notice = nil
        if x >= bounds.width - 3 * tabWidth {
            page = Page(rawValue: Int((x - bounds.width + 3 * tabWidth) / tabWidth)) ?? .live
        } else if x < area {
            switch page {
            case .live: page = .details
            case .details, .stats: page = .live
            case .commands: break
            }
        }
        needsDisplay = true
    }
    override func touchesBegan(with event: NSEvent) {
        let touches = event.touches(matching: .touching, in: self)
        guard touches.count == 1, let t = touches.first else { cancelPress(); return }
        touchID = t.identity
        let point = t.location(in: self)
        begin(point.x, y: point.y, at: event.timestamp)
    }
    override func touchesMoved(with event: NSEvent) {
        if let t = event.touches(matching: .moved, in: self).first, t.identity.isEqual(touchID) {
            move(t.location(in: self).x, at: event.timestamp)
        }
    }
    override func touchesEnded(with event: NSEvent) {
        guard let t = event.touches(matching: .ended, in: self).first, t.identity.isEqual(touchID)
        else { cancelPress(); return }
        finish(t.location(in: self).x, at: event.timestamp)
    }
    override func touchesCancelled(with event: NSEvent) { cancelPress() }
    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        begin(point.x, y: point.y, at: event.timestamp)
    }
    override func mouseDragged(with event: NSEvent) {
        move(convert(event.locationInWindow, from: nil).x, at: event.timestamp)
    }
    override func mouseUp(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        if bounds.contains(p) { finish(p.x, at: event.timestamp) } else { cancelPress() }
    }
    override func scrollWheel(with event: NSEvent) {
        cancelPress()
        if let picker {
            picker.wheel(-event.scrollingDeltaX + event.scrollingDeltaY)
            needsDisplay = true
            return
        }
        if page == .commands {
            commandRibbon.jump(to: scroll - event.scrollingDeltaX + event.scrollingDeltaY)
            needsDisplay = true
        }
    }
}
