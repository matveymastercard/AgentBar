import AppKit

struct PickerSelection: Equatable {
    let model: PickerOption
    let effort: PickerOption

    func includes(_ option: PickerOption) -> Bool {
        (option.kind == .model ? model : effort) == option
    }
}

enum PickerResult {
    case selected(PickerSelection)
    case stillOpen(PickerSelection)
    case failed(String)
}

struct PickerRequest {
    let target: PickerOption
    let catalog: ModelCatalog

    static func key(_ text: String) -> String {
        text.lowercased().filter { $0.isLetter || $0.isNumber || $0 == "." }
    }

    func selection(_ labels: [String]) -> PickerSelection? {
        var keys = labels.map(Self.key).filter { !$0.isEmpty }
        if keys.count > 1 { keys.append(keys.joined()) }
        let models = catalog.models.filter { option in
            let name = Self.key(option.title)
            return !name.isEmpty && keys.contains { $0.contains(name) }
        }
        guard models.count == 1, let model = models.first else { return nil }
        let name = Self.key(model.title)
        let levels = keys.map { key -> String in
            let suffix = key.range(of: name).map { String(key[$0.upperBound...]) } ?? key
            for prefix in ["уровеньрассуждения", "рассуждение", "reasoningeffort", "reasoning"] {
                if suffix.hasPrefix(prefix) { return String(suffix.dropFirst(prefix.count)) }
            }
            return suffix
        }
        let efforts = PickerOption.efforts.filter { option in
            ([option.title, option.id] + option.aliases).contains { levels.contains(Self.key($0)) }
        }
        guard efforts.count == 1, let effort = efforts.first else { return nil }
        return PickerSelection(model: model, effort: effort)
    }
}

protocol PickerSurface {
    associatedtype Node: Equatable
    var editor: Node { get }
    var isCurrentWindow: Bool { get }
    func hit(_ point: CGPoint) -> Node?
    func frame(_ node: Node) -> CGRect?
    func role(_ node: Node) -> String
    func parent(_ node: Node) -> Node?
    func children(_ node: Node) -> [Node]
    func labels(_ node: Node) -> [String]
    func pressScale(_ node: Node, at point: CGPoint) -> Bool
    func supportsPress(_ node: Node) -> Bool
    func performPress(_ node: Node, in menu: Node?) -> AXError
    func setSlider(_ node: Node, index: Int, count: Int) -> Bool
    func reveal(_ node: Node?, in menu: Node, down: Bool) -> Bool
}

extension PickerSurface {
    func activate(_ node: Node, in menu: Node?, retry: Bool) -> Bool {
        guard isCurrentWindow, let frame = frame(node) else { return false }
        let controls = ["AXButton", "AXPopUpButton", "AXMenuButton", "AXMenuItem", "AXMenuItemRadio",
                        "AXRow", "AXRadioButton", "AXToggleButton", "AXOption", "AXListBoxOption", "AXComboBox"]
        func eligible(_ element: Node) -> Bool {
            guard element != menu, let bounds = self.frame(element), bounds.height <= 58,
                abs(bounds.midY - frame.midY) <= 8, bounds.intersects(frame) else { return false }
            let kind = role(element)
            return controls.contains(kind) || kind == "AXGroup" || kind == "AXStaticText"
        }
        guard eligible(node) else { return false }
        var candidates = [node]
        var ancestor = parent(node)
        for _ in 0..<5 {
            guard let item = ancestor, eligible(item) else { break }
            candidates.append(item)
            if controls.contains(role(item)) { break }
            ancestor = parent(item)
        }
        var queue = children(node)
        var index = 0
        while index < min(16, queue.count) {
            let item = queue[index]
            index += 1
            guard eligible(item) else { continue }
            candidates.append(item)
            if role(item) == "AXGroup" { queue.append(contentsOf: children(item).prefix(8)) }
        }
        let buttons = candidates.filter { controls.contains(role($0)) }
        let actions = candidates.filter { !buttons.contains($0) && supportsPress($0) }
        var ordered = retry ? actions + buttons : buttons + actions
        if !ordered.contains(node) { ordered.append(node) }
        for item in ordered {
            guard isCurrentWindow, eligible(item) else { return false }
            switch performPress(item, in: menu) {
            case .success, .cannotComplete: return true
            case .actionUnsupported, .notImplemented: continue
            default: return false
            }
        }
        return false
    }
}

private extension CGRect {
    var center: CGPoint { CGPoint(x: midX, y: midY) }
}

struct NativePicker<Surface: PickerSurface> {
    typealias Node = Surface.Node
    let surface: Surface
    let request: PickerRequest
    var pause: () -> Void = { Thread.sleep(forTimeInterval: 0.045) }

    private struct Badge {
        let node: Node
        let box: CGRect
        let selection: PickerSelection
    }

    private struct Panel {
        let node: Node
        let box: CGRect
        let items: [Item]
        let models: Bool
    }

    private struct Item {
        let node: Node
        let box: CGRect
        let role: String
        let labels: [String]

        func names(_ option: PickerOption) -> Bool {
            let key = PickerRequest.key(option.title)
            return labels.contains {
                let text = String($0.prefix { !",·•\t".contains($0) })
                return PickerRequest.key(text) == key || option.matches(text)
            }
        }
    }

    private func items(in root: Node, limit: Int) -> [Item] {
        var queue = [root]
        var result = [Item]()
        var index = 0
        while index < queue.count && index < limit {
            let node = queue[index]
            index += 1
            let role = surface.role(node)
            if ["AXWebArea", "AXWindow", "AXTextField", "AXTextArea", "AXLink", "AXImage"].contains(role) {
                continue
            }
            if let box = surface.frame(node) {
                result.append(Item(node: node, box: box, role: role, labels: surface.labels(node)))
            }
            if role != "AXStaticText" && queue.count < limit {
                queue.append(contentsOf: surface.children(node).prefix(limit - queue.count))
            }
        }
        return result
    }

    private func badge(_ node: Node, input: CGRect) -> Badge? {
        guard let box = surface.frame(node), box.height >= 14, box.height < 66,
            box.width >= 64, box.width < 420, box.midY >= input.minY,
            box.midY < input.maxY + 92, box.midX >= input.minX, box.midX < input.maxX + 180,
            ["AXButton", "AXPopUpButton", "AXMenuButton", "AXGroup", "AXComboBox"].contains(surface.role(node))
        else { return nil }
        let direct = request.selection(surface.labels(node))
        let content = direct == nil || surface.role(node) == "AXGroup" ? items(in: node, limit: 12) : []
        if surface.role(node) == "AXGroup" && content.contains(where: {
            ["AXButton", "AXPopUpButton", "AXMenuButton"].contains($0.role)
        }) { return nil }
        guard let selection = direct ?? request.selection(content.flatMap(\.labels)) else { return nil }
        return Badge(node: node, box: box, selection: selection)
    }

    private func findBadge(near previous: Badge? = nil) -> Badge? {
        guard surface.isCurrentWindow, let input = surface.frame(surface.editor) else { return nil }
        if let previous, let live = badge(previous.node, input: input) { return live }
        var seen = [Node]()
        for delta in [CGPoint(x: -125, y: 38), CGPoint(x: -95, y: 51), CGPoint(x: -95, y: -11)] {
            var next = surface.hit(CGPoint(x: input.maxX + delta.x, y: input.maxY + delta.y))
            for _ in 0..<6 {
                guard let node = next, node != surface.editor, !seen.contains(node) else { break }
                seen.append(node)
                if let found = badge(node, input: input) { return found }
                next = surface.parent(node)
            }
        }
        var branch = surface.editor
        for _ in 0..<9 {
            guard let parent = surface.parent(branch), surface.role(parent) != "AXWebArea" else { break }
            var queue = surface.children(parent).filter { $0 != branch }
            var index = 0
            while index < min(48, queue.count) {
                let node = queue[index]
                index += 1
                guard let box = surface.frame(node), box.maxY >= input.minY, box.minY <= input.maxY + 90,
                    box.height < 130 else { continue }
                if let found = badge(node, input: input) { return found }
                if ["AXGroup", "AXToolbar", "AXGenericElement"].contains(surface.role(node)) {
                    queue.append(contentsOf: surface.children(node).prefix(48))
                }
            }
            branch = parent
        }
        return nil
    }

    private func modelRows(_ items: [Item], in box: CGRect) -> [Item] {
        let candidates = items.filter {
            $0.box.height > 4 && $0.box.height <= 48 && $0.box.width > 0 &&
                $0.box.midX >= box.minX && $0.box.midX <= box.maxX
        }.sorted { $0.box.midY < $1.box.midY }
        var groups = [[Item]]()
        for item in candidates {
            if let first = groups.last?.first, item.box.midY - first.box.midY <= 6 {
                groups[groups.count - 1].append(item)
            } else {
                groups.append([item])
            }
        }
        return groups.compactMap { group in
            let fragments = group.filter { $0.role == "AXStaticText" }.sorted { $0.box.minX < $1.box.minX }
            let line = fragments.compactMap { $0.labels.first(where: { !PickerRequest.key($0).isEmpty }) }.joined()
            let models = request.catalog.models.filter { option in
                group.contains { $0.names(option) } || PickerRequest.key(line) == PickerRequest.key(option.title)
            }
            guard models.count == 1, let model = models.first else { return nil }
            let controls = group.filter {
                ["AXButton", "AXMenuItem", "AXMenuItemRadio", "AXRadioButton", "AXRow", "AXOption",
                 "AXListBoxOption", "AXGroup"].contains($0.role) &&
                    ($0.names(model) || $0.box.width >= box.width * 0.6)
            }
            guard let row = controls.max(by: { $0.box.width < $1.box.width })
                ?? group.first(where: { $0.names(model) }) ?? fragments.first else { return nil }
            return Item(node: row.node, box: row.box, role: row.role, labels: [model.title])
        }
    }

    private func panel(at badge: Badge, tracking: Node? = nil) -> Panel? {
        var seen = [Node]()
        for delta in [CGPoint(x: 108, y: 29), CGPoint(x: 126, y: 67)] {
            let origin = CGPoint(x: badge.box.maxX - delta.x, y: badge.box.minY - delta.y)
            var next = surface.hit(origin)
            for _ in 0..<10 {
                guard let node = next, !seen.contains(node) else { break }
                seen.append(node)
                next = surface.parent(node)
                guard let box = surface.frame(node), (165...490).contains(box.width),
                    (66...650).contains(box.height), abs(box.maxX - badge.box.maxX) < 70,
                    (0...45).contains(badge.box.minY - box.maxY) else { continue }
                let all = items(in: node, limit: 96)
                let headings = Set(all.flatMap(\.labels).map(PickerRequest.key))
                if !headings.isDisjoint(with: ["недавние", "недавниемодели", "recent", "recentmodels"]) { continue }
                let full = !headings.isDisjoint(with: [
                    "выбратьмодель", "поумолчанию", "selectmodel", "choosemodel", "default"
                ])
                if full || box.height > 160 {
                    let rows = modelRows(all, in: box)
                    let count = Set(rows.flatMap(\.labels)).count
                    if count >= 2 && (full || count == request.catalog.models.count) {
                        return Panel(node: node, box: box, items: rows, models: true)
                    }
                }
                let level = all.contains { $0.names(badge.selection.effort) }
                let model = all.contains { $0.names(badge.selection.model) }
                let slider = all.contains { $0.role == "AXSlider" }
                if box.height < 180 && (level && model || slider && (level || model)
                    || node == tracking && (level || model)) {
                    return Panel(node: node, box: box, items: all, models: false)
                }
            }
        }
        return nil
    }

    private func waitForPanel(_ badge: Badge, models: Bool? = nil) -> Panel? {
        var previous: Panel?
        for _ in 0..<18 {
            pause()
            guard surface.isCurrentWindow else { return nil }
            guard let live = panel(at: badge), models == nil || live.models == models else {
                previous = nil
                continue
            }
            if let previous, previous.node == live.node, previous.models == live.models,
                previous.box == live.box,
                !live.models || previous.items.map(\.box) == live.items.map(\.box) { return live }
            previous = live
        }
        return nil
    }

    private func button(_ option: PickerOption, in panel: Panel) -> Item? {
        let matching = panel.items.filter { item in
            item.box.height <= 70 && item.box.width > 8 && item.names(option)
        }
        let controls = matching.filter { ["AXButton", "AXMenuItem", "AXRadioButton", "AXMenuItemRadio"].contains($0.role) }
        let choices = controls.isEmpty ? matching : controls
        guard let item = choices.first, choices.allSatisfy({ abs($0.box.midY - item.box.midY) < 10 })
        else { return nil }
        return item
    }

    private func toggle(_ badge: Badge, retry: Bool = false) -> Bool {
        surface.activate(badge.node, in: nil, retry: retry)
    }

    private func openModels(_ panel: Panel, badge: Badge) -> Panel? {
        if panel.models { return panel }
        let current = badge.selection.model
        guard let link = button(current, in: panel),
            surface.activate(link.node, in: panel.node, retry: false) else { return nil }
        if let list = waitForPanel(badge, models: true) { return list }
        guard let live = findBadge(near: badge), live.selection == badge.selection,
            let same = self.panel(at: live), !same.models, same.node == panel.node,
            let retry = button(current, in: same),
            surface.activate(retry.node, in: same.node, retry: true) else { return nil }
        return waitForPanel(badge, models: true)
    }

    private func selectModel(_ panel: Panel, badge: Badge, retry: Bool = false) -> String? {
        var menu = panel
        let absent = tr("Нет строки · ", "Model not found · ") + request.target.displayTitle
        for attempt in 0..<3 {
            guard surface.isCurrentWindow else { return tr("Окно Codex изменилось", "Codex window changed") }
            let row = button(request.target, in: menu)
            let down: Bool
            if let row {
                down = row.box.midY > menu.box.midY
                if menu.box.contains(row.box.center) || attempt > 0 ||
                    !surface.reveal(row.node, in: menu.node, down: down) {
                    guard let latest = self.panel(at: badge), latest.models,
                        let match = button(request.target, in: latest),
                        let live = findBadge(near: badge), live.selection == badge.selection
                    else { return tr("Строка модели изменилась", "Model row changed") }
                    return surface.activate(match.node, in: latest.node, retry: retry)
                        ? nil : tr("Нет действия выбора · ", "Cannot select · ") + request.target.displayTitle
                }
            } else {
                let models = request.catalog.models
                let shown = models.indices.filter { index in menu.items.contains { $0.names(models[index]) } }
                guard let target = models.firstIndex(of: request.target), let first = shown.first, let last = shown.last,
                    target < first || target > last else { return absent }
                down = target > last
                guard attempt < 2, surface.reveal(nil, in: menu.node, down: down) else { return absent }
            }
            guard let updated = waitForPanel(badge, models: true) else { return tr("Список моделей закрылся", "Model list closed") }
            menu = updated
        }
        return absent
    }

    private func selectLevel(_ panel: Panel, levels: [PickerOption], precise: Bool = false) -> Bool {
        let box = panel.box
        let persistent = request.target.id == "persistent"
        if let item = panel.items.first(where: { item in
            item.box.midY > box.midY && ["AXRadioButton", "AXButton", "AXToggleButton"].contains(item.role)
                && (item.names(request.target) || (persistent && item.labels.contains("∞")))
        }), box.contains(item.box.center) {
            return surface.activate(item.node, in: panel.node, retry: precise)
        }
        let stops = levels.filter { $0.id != "persistent" }
        let infinity = stops.count < levels.count
        let fraction: CGFloat
        if let index = stops.firstIndex(of: request.target), stops.count > 1 {
            fraction = CGFloat(index) / CGFloat(stops.count - 1)
        } else if persistent && infinity {
            fraction = 1
        } else { return false }
        if !persistent, let slider = panel.items.first(where: { $0.role == "AXSlider" && $0.box.width > 80 }) {
            if !precise, let index = stops.firstIndex(of: request.target),
                surface.setSlider(slider.node, index: index, count: stops.count) { return true }
            let track = slider.box.insetBy(dx: min(14, slider.box.height / 2), dy: 0)
            let point = CGPoint(x: track.minX + fraction * track.width, y: track.midY)
            guard box.contains(point) else { return false }
            return surface.pressScale(slider.node, at: point)
        }
        guard (2.35...2.95).contains(box.width / box.height) else { return false }
        let scale = box.width / 255
        let start = box.minX + 25 * scale
        let end = box.maxX - (infinity ? 62 : 25) * scale
        let x = persistent ? box.maxX - 27 * scale : start + (end - start) * fraction
        let point = CGPoint(x: x, y: box.maxY - 24 * scale)
        return surface.pressScale(panel.node, at: point)
    }

    private func finish(_ badge: Badge, tracking: Node?) -> PickerResult {
        var closed = 0
        var attempts = 0
        var visible = 0
        for _ in 0..<18 {
            pause()
            guard surface.isCurrentWindow else { return .failed(tr("Окно Codex изменилось", "Codex window changed")) }
            guard let live = findBadge(near: badge) else { closed = 0; continue }
            guard live.selection == badge.selection else { return .failed(tr("После закрытия выбор изменился", "Selection changed after closing")) }
            if panel(at: live, tracking: tracking) == nil {
                visible = 0
                closed += 1
                if closed == 3 { return .selected(live.selection) }
                continue
            }
            closed = 0
            visible += 1
            if visible == 2 && attempts == 0 || visible >= 6 && attempts == 1 {
                _ = toggle(live, retry: attempts == 1)
                attempts += 1
                visible = 0
            }
        }
        return .stillOpen(badge.selection)
    }

    func currentSelection() -> PickerSelection? {
        findBadge()?.selection
    }

    func apply() -> PickerResult {
        guard let badge = findBadge() else { return .failed(tr("Не вижу переключатель Codex", "Codex picker not found")) }
        let levels = request.catalog.options(.effort, model: badge.selection.model.id)
        let model = request.target.kind == .model
        guard (model ? request.catalog.models : levels).contains(request.target)
        else { return .failed(tr("Вариант недоступен · ", "Unavailable · ") + request.target.displayTitle) }
        if badge.selection.includes(request.target) { return finish(badge, tracking: nil) }
        var open = panel(at: badge)
        if open == nil && toggle(badge) {
            open = waitForPanel(badge)
        }
        guard let open, surface.isCurrentWindow else { return .failed(tr("Не открылся переключатель Codex", "Could not open Codex picker")) }
        let targetPanel: Panel
        if model {
            if !open.models && button(badge.selection.model, in: open) == nil {
                return .failed(tr("Не вижу кнопку модели под уровнем", "Model button not found"))
            }
            guard let list = openModels(open, badge: badge) else { return .failed(tr("Не вижу полный список моделей", "Full model list not found")) }
            targetPanel = list
            if let error = selectModel(list, badge: badge) { return .failed(error) }
        } else {
            targetPanel = open
            guard !open.models else { return .failed(tr("Открыт список моделей", "Model list is open")) }
            guard selectLevel(open, levels: levels) else { return .failed(tr("Не удалось нажать на шкалу", "Could not adjust effort")) }
        }
        var previous: PickerSelection?
        var unchanged = true
        for attempt in 0..<24 {
            pause()
            guard surface.isCurrentWindow else { return .failed(tr("Окно Codex изменилось", "Codex window changed")) }
            guard let live = findBadge(near: badge) else { previous = nil; unchanged = false; continue }
            unchanged = unchanged && live.selection == badge.selection
            if attempt == 9, unchanged, request.target.id != "persistent",
                let retry = panel(at: live), retry.models == model,
                model || (retry.node == targetPanel.node && retry.box == targetPanel.box) {
                if model {
                    if let error = selectModel(retry, badge: live, retry: true) { return .failed(error) }
                } else {
                    _ = selectLevel(retry, levels: levels, precise: true)
                }
            }
            if live.selection.includes(request.target), model || live.selection.model == badge.selection.model,
                live.selection == previous {
                return finish(live, tracking: targetPanel.node)
            }
            previous = live.selection
        }
        guard let previous else { return .failed(tr("Не вижу результат в Codex", "Could not verify selection")) }
        return .failed(tr("В Codex осталось · ", "Still selected · ") + (model ? previous.model : previous.effort).displayTitle)
    }
}

struct PickerClick {
    let down: CGEvent
    let up: CGEvent

    init?(_ point: CGPoint, windowID: CGWindowID, bounds: CGRect) {
        typealias SetLocation = @convention(c) (CGEvent, CGPoint) -> Void
        guard windowID != 0, bounds.contains(point),
            let windowField = CGEventField(rawValue: 51),
            let symbol = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "CGEventSetWindowLocation"),
            let source = CGEventSource(stateID: .privateState),
            let down = CGEvent(mouseEventSource: source, mouseType: .leftMouseDown,
                               mouseCursorPosition: point, mouseButton: .left),
            let up = CGEvent(mouseEventSource: source, mouseType: .leftMouseUp,
                             mouseCursorPosition: point, mouseButton: .left) else { return nil }
        let setLocation = unsafeBitCast(symbol, to: SetLocation.self)
        let local = CGPoint(x: point.x - bounds.minX, y: point.y - bounds.minY)
        for event in [down, up] {
            for field in [windowField, .mouseEventWindowUnderMousePointer, .mouseEventWindowUnderMousePointerThatCanHandleThisEvent] {
                event.setIntegerValueField(field, value: Int64(windowID))
            }
            setLocation(event, local)
            event.flags = []
            event.setIntegerValueField(.mouseEventClickState, value: 1)
        }
        self.down = down
        self.up = up
    }

    func send(allowed: () -> Bool, post: (CGEvent) -> Void) -> Bool {
        guard allowed() else { return false }
        down.timestamp = DispatchTime.now().uptimeNanoseconds
        post(down)
        up.timestamp = DispatchTime.now().uptimeNanoseconds
        post(up)
        return true
    }
}

extension CodexField: PickerSurface {
    func hit(_ point: CGPoint) -> AXUIElement? { app.hit(point) }
    func frame(_ node: AXUIElement) -> CGRect? { node.bounds }
    func role(_ node: AXUIElement) -> String { node.attribute("AXRole") as? String ?? "" }
    func parent(_ node: AXUIElement) -> AXUIElement? { node.element("AXParent") }
    func children(_ node: AXUIElement) -> [AXUIElement] {
        node.attribute("AXChildren") as? [AXUIElement] ?? []
    }

    func labels(_ node: AXUIElement) -> [String] {
        ["AXTitle", "AXDescription", "AXValue", "AXValueDescription"].compactMap {
            guard let label = node.attribute($0) as? String, !label.isEmpty, label.count < 180 else { return nil }
            return label
        }
    }

    private func ready(_ node: AXUIElement, at point: CGPoint) -> Bool {
        guard isCurrentWindow, editor.bounds != nil, node.bounds?.contains(point) == true,
            node.element("AXWindow") == window || node.belongs(to: window),
            node.attribute("AXEnabled") as? Bool != false, node.attribute("AXHidden") as? Bool != true,
            let hit = hit(point), hit.belongs(to: node), hit.attribute("AXEnabled") as? Bool != false,
            !["AXTextArea", "AXTextField", "AXLink"].contains(role(hit)) else { return false }
        return isCurrentWindow
    }

    private func exposed(_ node: AXUIElement, at point: CGPoint) -> Bool {
        var owner: pid_t = 0
        guard ready(node, at: point),
            let front = AXUIElementCreateSystemWide().hit(point),
            AXUIElementGetPid(front, &owner) == .success, owner == pid,
            front.belongs(to: node) || (front.element("AXWindow") == window && node.belongs(to: front)),
            !CGEventSource.buttonState(.hidSystemState, button: .left),
            !CGEventSource.buttonState(.hidSystemState, button: .right),
            CGEventSource.flagsState(.hidSystemState).intersection([.maskShift, .maskControl, .maskAlternate, .maskCommand]).isEmpty
        else { return false }
        return isCurrentWindow
    }

    func setSlider(_ node: AXUIElement, index: Int, count: Int) -> Bool {
        var writable = DarwinBoolean(false)
        guard role(node) == "AXSlider", let box = node.bounds, (0..<count).contains(index),
            let low = node.attribute("AXMinValue") as? Double, let high = node.attribute("AXMaxValue") as? Double,
            high - low == Double(count - 1),
            AXUIElementIsAttributeSettable(node, kAXValueAttribute as CFString, &writable) == .success,
            writable.boolValue, ready(node, at: box.center) else { return false }
        let value = NSNumber(value: low + Double(index))
        let result = AXUIElementSetAttributeValue(node, kAXValueAttribute as CFString, value)
        return result == .success || result == .cannotComplete
    }

    func supportsPress(_ node: AXUIElement) -> Bool { node.acceptsPress }

    func performPress(_ node: AXUIElement, in menu: AXUIElement?) -> AXError {
        guard isCurrentWindow, editor.bounds != nil,
            node.element("AXWindow") == window || node.belongs(to: window),
            menu.map({ node.belongs(to: $0) }) ?? true,
            node.attribute("AXEnabled") as? Bool != false,
            node.attribute("AXHidden") as? Bool != true,
            isCurrentWindow else { return .invalidUIElement }
        return AXUIElementPerformAction(node, kAXPressAction as CFString)
    }

    func pressScale(_ node: AXUIElement, at point: CGPoint) -> Bool {
        for _ in 0..<12 {
            if CGEventSource.secondsSinceLastEventType(.hidSystemState, eventType: .mouseMoved) >= 0.04 { break }
            Thread.sleep(forTimeInterval: 0.01)
        }
        guard let bounds = window.bounds, bounds.contains(point),
            let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements],
                                                     kCGNullWindowID) as? [[String: Any]] else { return false }
        let matches = windows.compactMap { info -> CGWindowID? in
            guard info[kCGWindowOwnerPID as String] as? pid_t == pid,
                let frame = info[kCGWindowBounds as String] as? [String: Any],
                let rect = CGRect(dictionaryRepresentation: frame as CFDictionary),
                abs(rect.minX - bounds.minX) <= 1, abs(rect.minY - bounds.minY) <= 1,
                abs(rect.width - bounds.width) <= 1, abs(rect.height - bounds.height) <= 1
            else { return nil }
            return info[kCGWindowNumber as String] as? CGWindowID
        }
        guard matches.count == 1, let id = matches.first,
            let click = PickerClick(point, windowID: id, bounds: bounds) else { return false }
        return click.send(allowed: { window.bounds == bounds && exposed(node, at: point) },
                          post: { $0.postToPid(pid) })
    }

    func reveal(_ node: AXUIElement?, in menu: AXUIElement, down: Bool) -> Bool {
        guard isCurrentWindow, menu.element("AXWindow") == window || menu.belongs(to: window) else { return false }
        if let node, node.belongs(to: menu),
            AXUIElementPerformAction(node, "AXScrollToVisible" as CFString) == .success { return true }
        let action = down ? "AXScrollDownByPage" : "AXScrollUpByPage"
        var next: AXUIElement? = menu
        for _ in 0..<4 {
            guard let item = next, isCurrentWindow, let box = item.bounds, box.height < 660 else { break }
            if role(item) == "AXScrollArea" || item == menu {
                if AXUIElementPerformAction(item, action as CFString) == .success { return true }
            }
            next = parent(item)
        }
        return false
    }
}
