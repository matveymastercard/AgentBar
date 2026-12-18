import Foundation

final class RibbonScroll {
    private struct Sample {
        let x: CGFloat
        let time: TimeInterval
    }

    private(set) var position: CGFloat = 0
    private(set) var limit: CGFloat = 0
    private(set) var captured = false
    private var dragging = false
    private var start: CGFloat = 0
    private var origin: CGFloat = 0
    private var samples = [Sample]()
    private var velocity: CGFloat = 0
    private var lastTick: TimeInterval?
    private var returning = false
    private var reduced = false
    var moving: Bool { lastTick != nil }

    private func bounded(_ value: CGFloat) -> CGFloat {
        min(limit, max(0, value))
    }

    func resize(_ maximum: CGFloat) {
        let next = max(0, maximum)
        guard abs(next - limit) > 0.01 else { return }
        limit = next
        stop()
    }

    func jump(to value: CGFloat) {
        stop()
        position = bounded(value)
    }

    func stop() {
        lastTick = nil
        velocity = 0
        returning = false
        captured = false
        dragging = false
        samples.removeAll(keepingCapacity: true)
        position = bounded(position)
    }

    func begin(_ x: CGFloat, at time: TimeInterval, reduced: Bool) {
        let braking = moving
        stop()
        self.reduced = reduced
        captured = braking
        start = x
        origin = position
        samples.append(Sample(x: x, time: time))
    }

    func drag(_ x: CGFloat, at time: TimeInterval) {
        guard !samples.isEmpty else { return }
        if let last = samples.last, time > last.time {
            if time - last.time > 0.10 { samples.removeAll(keepingCapacity: true) }
        } else {
            samples.removeLast()
        }
        samples.append(Sample(x: x, time: time))
        while samples.count > 2 && samples[1].time < time - 0.075 { samples.removeFirst() }
        guard dragging || abs(start - x) > 7 else { return }
        dragging = true
        captured = true
        let raw = origin + (start - x)
        let edge = bounded(raw)
        let excess = raw - edge
        position = edge
        if !reduced && limit > 0 {
            position += 0.48 * excess / (1 + abs(excess) / 72)
        }
    }

    func release(at now: TimeInterval) {
        defer { samples.removeAll(keepingCapacity: true) }
        captured = false
        guard dragging, limit > 0 else { return }
        dragging = false
        returning = position != bounded(position)
        if !returning, let end = samples.last {
            var first = end
            var direction: CGFloat = 0
            for sample in samples.dropLast().reversed() {
                let dx = sample.x - first.x
                if dx * direction < 0 && abs(dx) > 1 { break }
                if abs(dx) > 1 { direction = dx }
                first = sample
            }
            let dt = end.time - first.time
            guard dt >= 0.008, abs(first.x - end.x) >= 5 else { return }
            let speed = (first.x - end.x) / CGFloat(dt)
            guard abs(speed) >= 105 else { return }
            velocity = min(4200, max(-4200, speed))
        }
        lastTick = now
    }

    func advance(to now: TimeInterval) {
        guard let lastTick, now > lastTick else { return }
        let dt = CGFloat(now - lastTick)
        self.lastTick = now
        if returning {
            let edge = bounded(position)
            let x = position - edge
            let rate: CGFloat = 24
            let c = velocity + rate * x
            let decay = exp(-rate * dt)
            position = edge + (x + c * dt) * decay
            velocity = (velocity - rate * c * dt) * decay
            if abs(position - edge) < 0.2 && abs(velocity) < 6 { stop() }
            return
        }
        let friction: CGFloat = reduced ? 9 : 3.55
        let decay = exp(-friction * dt)
        position += velocity * (1 - decay) / friction
        velocity *= decay
        let edge = bounded(position)
        if position != edge {
            if reduced { stop(); return }
            position = edge + min(12, max(-12, (position - edge) * 0.35))
            velocity = min(850, max(-850, velocity * 0.35))
            returning = true
        } else if abs(velocity) < 12 {
            stop()
        }
    }
}
