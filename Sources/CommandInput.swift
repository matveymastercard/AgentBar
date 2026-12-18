import AppKit
import Carbon.HIToolbox

struct ComposerValue {
    let value: String
    let selection: CFRange?
    let placeholder: String?
    let count: Int?
    let emptyEditor: Bool

    var text: String? {
        guard !value.isEmpty else {
            return (count ?? 0) > 0 || (selection?.length ?? 0) > 0 ? nil : ""
        }
        let atStart = selection?.location == 0 && selection?.length == 0
        let lineBreak = ["\n", "\r", "\r\n", "\u{200B}", "\u{FEFF}"].contains(value)
        if lineBreak && (selection?.length ?? 0) == 0 { return "" }
        let hint = placeholder.map {
            !$0.isEmpty && (value == $0 || value == $0 + "\n")
        } ?? false
        if hint || emptyEditor || count == 0 {
            guard atStart || (selection == nil && count == 0) else { return nil }
            return ""
        }
        return value
    }
}

enum CommandCheck {
    case ready, updating, changed, lostFocus, menu, unreadable, noFocus

    static func compare(_ value: String?, with command: String) -> CommandCheck {
        guard let value else { return .unreadable }
        if value == command { return .ready }
        if command.hasPrefix(value) || ["\n", "\r", "\r\n", "\u{200B}", "\u{FEFF}"].contains(value) {
            return .updating
        }
        return .changed
    }

    var notice: String {
        switch self {
        case .menu: return tr("Enter отменён · список не связан с полем", "Enter canceled · unrelated menu")
        case .noFocus: return tr("Enter отменён · курсор не найден", "Enter canceled · no cursor")
        case .lostFocus: return tr("Enter отменён · фокус ушёл", "Enter canceled · focus changed")
        case .unreadable: return tr("Enter отменён · поле недоступно", "Enter canceled · input unavailable")
        case .changed: return tr("Enter отменён · текст изменился", "Enter canceled · text changed")
        case .updating: return tr("Enter отменён · ввод не завершён", "Enter canceled · input incomplete")
        case .ready: return tr("Enter отменён · поле обновляется", "Enter canceled · input updating")
        }
    }
}

protocol CommandField {
    var commandLanguage: Language { get }
    func text() -> String?
    func type(_ command: String) -> Bool
    func check(_ command: String) -> CommandCheck
    func choose(_ request: PickerRequest) -> PickerResult
    func enter(ifTextIs command: String) -> Bool
}

struct CommandInput {
    let command: String
    let submit: Bool
    var choice: PickerRequest?
    var didSelect: ((PickerSelection) -> Void)?

    func apply(to field: CommandField, pause: () -> Void = { Thread.sleep(forTimeInterval: 0.012) }) -> String {
        guard let item = BarCommand.named(self.command) else { return tr("Неизвестная команда", "Unknown command") }
        if case .picker(let kind) = item.mode {
            guard let choice, choice.target.kind == kind else { return tr("Открой список на Touch Bar", "Open the list on the Touch Bar") }
            switch field.choose(choice) {
            case .failed(let reason): return reason
            case .stillOpen(let selection):
                guard selection.includes(choice.target) else { return tr("Проверь выбор в Codex", "Check the selection in Codex") }
                didSelect?(selection)
                return tr("Выбрано · меню осталось открытым", "Selected · menu still open")
            case .selected(let selection):
                guard selection.includes(choice.target) else { return tr("Проверь выбор в Codex", "Check the selection in Codex") }
                didSelect?(selection)
                return tr("Выбрано · ", "Selected · ") + choice.target.displayTitle
            }
        }
        guard choice == nil else { return tr("Проверь выбор в Codex", "Check the selection in Codex") }
        guard let draft = field.text() else { return tr("Проверь поле сообщения в Codex", "Check the message field in Codex") }
        let command = item.filter(for: field.commandLanguage)
        guard draft.isEmpty || draft == command else { return tr("В поле уже есть черновик", "Draft already in the message field") }
        if draft.isEmpty {
            guard field.type(command) else { return tr("Ввод отменён · проверь фокус", "Input canceled · check focus") }
        }
        if submit && item.mode != .manual {
            var matches = 0
            var last = CommandCheck.updating
            for _ in 0..<60 {
                pause()
                last = field.check(command)
                switch last {
                case .ready:
                    matches += 1
                    if matches >= 3 {
                        guard field.enter(ifTextIs: command) else { return tr("Enter отменён · поле изменилось", "Enter canceled · field changed") }
                        return self.command + " · Enter"
                    }
                case .updating, .menu, .unreadable, .noFocus: matches = 0
                case .changed, .lostFocus: return last.notice
                }
            }
            return last.notice
        }
        if draft.isEmpty {
            for _ in 0..<35 {
                pause()
                guard let current = field.text() else { continue }
                if current == command { break }
                guard command.hasPrefix(current) else { return tr("Ввод остановлен · текст изменился", "Input stopped · text changed") }
            }
        }
        guard field.text() == command else { return tr("Проверь текст в Codex", "Check the text in Codex") }
        return item.mode == .manual ? self.command + tr(" · продолжи в Codex", " · continue in Codex") : self.command + tr(" в поле ввода", " inserted")
    }
}

struct CommandKey {
    private static let codes: [Character: Int] = [
        "/": kVK_ANSI_Slash, "a": kVK_ANSI_A, "b": kVK_ANSI_B, "c": kVK_ANSI_C, "d": kVK_ANSI_D,
        "e": kVK_ANSI_E, "f": kVK_ANSI_F, "g": kVK_ANSI_G, "h": kVK_ANSI_H, "i": kVK_ANSI_I,
        "j": kVK_ANSI_J, "k": kVK_ANSI_K, "l": kVK_ANSI_L, "m": kVK_ANSI_M, "n": kVK_ANSI_N,
        "o": kVK_ANSI_O, "p": kVK_ANSI_P, "q": kVK_ANSI_Q, "r": kVK_ANSI_R, "s": kVK_ANSI_S,
        "t": kVK_ANSI_T, "u": kVK_ANSI_U, "v": kVK_ANSI_V, "w": kVK_ANSI_W, "x": kVK_ANSI_X,
        "y": kVK_ANSI_Y, "z": kVK_ANSI_Z, " ": kVK_Space,
        "й": kVK_ANSI_Q, "ц": kVK_ANSI_W, "у": kVK_ANSI_E, "к": kVK_ANSI_R,
        "е": kVK_ANSI_T, "н": kVK_ANSI_Y, "г": kVK_ANSI_U, "ш": kVK_ANSI_I, "щ": kVK_ANSI_O,
        "з": kVK_ANSI_P, "х": kVK_ANSI_LeftBracket, "ъ": kVK_ANSI_RightBracket,
        "ф": kVK_ANSI_A, "ы": kVK_ANSI_S, "в": kVK_ANSI_D, "а": kVK_ANSI_F,
        "п": kVK_ANSI_G, "р": kVK_ANSI_H, "о": kVK_ANSI_J, "л": kVK_ANSI_K, "д": kVK_ANSI_L,
        "ж": kVK_ANSI_Semicolon, "э": kVK_ANSI_Quote, "я": kVK_ANSI_Z, "ч": kVK_ANSI_X,
        "с": kVK_ANSI_C, "м": kVK_ANSI_V, "и": kVK_ANSI_B, "т": kVK_ANSI_N, "ь": kVK_ANSI_M,
        "б": kVK_ANSI_Comma, "ю": kVK_ANSI_Period,
    ]
    let down: CGEvent
    let up: CGEvent

    init?(_ character: Character?) {
        let code: CGKeyCode
        if let character {
            guard let key = Self.codes[character] else { return nil }
            code = CGKeyCode(key)
        } else {
            code = CGKeyCode(kVK_Return)
        }
        guard let down = CGEvent(keyboardEventSource: nil, virtualKey: code, keyDown: true),
            let up = CGEvent(keyboardEventSource: nil, virtualKey: code, keyDown: false) else { return nil }
        for event in [down, up] {
            event.flags = []
            if let character {
                let units = Array(String(character).utf16)
                event.keyboardSetUnicodeString(stringLength: units.count, unicodeString: units)
            }
        }
        self.down = down
        self.up = up
    }
}

extension AXUIElement {
    func attribute(_ name: String) -> CFTypeRef? {
        var result: CFTypeRef?
        guard AXUIElementCopyAttributeValue(self, name as CFString, &result) == .success else { return nil }
        return result
    }

    func element(_ name: String) -> AXUIElement? {
        guard let value = attribute(name), CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
        return (value as! AXUIElement)
    }

    var currentWindow: AXUIElement? {
        if let window = element("AXFocusedWindow") { return window }
        guard let main = element("AXMainWindow"),
            element("AXFocusedUIElement")?.element("AXWindow") == main else { return nil }
        return main
    }

    var selection: CFRange? {
        guard let value = attribute("AXSelectedTextRange"), CFGetTypeID(value) == AXValueGetTypeID()
        else { return nil }
        var range = CFRange()
        guard AXValueGetValue(value as! AXValue, .cfRange, &range) else { return nil }
        return range
    }

    func commandValue(length: Int) -> String? {
        let value = attribute("AXValue") as? String
        if let value, !value.isEmpty { return value }
        guard attribute("AXNumberOfCharacters") as? Int == length else { return value }
        var range = CFRange(location: 0, length: length)
        var result: CFTypeRef?
        guard let parameter = AXValueCreate(.cfRange, &range),
            AXUIElementCopyParameterizedAttributeValue(
                self, "AXStringForRange" as CFString, parameter, &result) == .success
        else { return value }
        return result as? String
    }

    func controlsSuggestion(_ active: AXUIElement) -> Bool {
        if element("AXActiveDescendant") == active { return true }
        guard let linked = attribute("AXLinkedUIElements") as? [AXUIElement], !linked.isEmpty
        else { return false }
        var candidate: AXUIElement? = active
        for _ in 0..<8 {
            guard let node = candidate, let role = node.attribute("AXRole") as? String,
                !["AXWebArea", "AXWindow", "AXSheet", "AXDialog"].contains(role) else { break }
            if linked.contains(node) { return true }
            candidate = node.element("AXParent")
        }
        return false
    }

    var acceptsPress: Bool {
        var actions: CFArray?
        guard AXUIElementCopyActionNames(self, &actions) == .success else { return false }
        return (actions as? [String])?.contains(kAXPressAction as String) == true
    }

    var bounds: CGRect? {
        guard let point = attribute("AXPosition"), CFGetTypeID(point) == AXValueGetTypeID(),
            let size = attribute("AXSize"), CFGetTypeID(size) == AXValueGetTypeID() else { return nil }
        var rect = CGRect.zero
        guard AXValueGetValue(point as! AXValue, .cgPoint, &rect.origin),
            AXValueGetValue(size as! AXValue, .cgSize, &rect.size), !rect.isEmpty else { return nil }
        return rect
    }

    func hit(_ point: CGPoint) -> AXUIElement? {
        var node: AXUIElement?
        guard AXUIElementCopyElementAtPosition(self, Float(point.x), Float(point.y), &node) == .success
        else { return nil }
        return node
    }

    func belongs(to ancestor: AXUIElement) -> Bool {
        var current: AXUIElement? = self
        for _ in 0..<40 {
            guard let node = current else { return false }
            if node == ancestor { return true }
            current = node.element("AXParent")
        }
        return false
    }

    var marksEmptyEditor: Bool {
        var node = self
        for _ in 0..<4 {
            let classes = node.attribute("AXDOMClassList") as? [String] ?? []
            if classes.contains(where: {
                ["is-editor-empty", "is-empty", "ProseMirror-trailingBreak", "ghost-text", "inline-suggestion"].contains($0)
            }) {
                return true
            }
            guard let children = node.attribute("AXChildren") as? [AXUIElement],
                children.count == 1, let child = children.first else { break }
            node = child
        }
        return false
    }

    func isComposer(atFocus: Bool = false) -> Bool {
        guard let role = attribute("AXRole") as? String else { return false }
        let classes = attribute("AXDOMClassList") as? [String] ?? []
        let hint = atFocus && role == "AXTextArea" ? attribute("AXPlaceholderValue") as? String : nil
        guard CodexField.matches(role: role, classes: classes, id: attribute("AXDOMIdentifier") as? String,
                                 focusedHint: hint),
            attribute("AXEnabled") as? Bool != false else { return false }
        var parent = element("AXParent")
        for _ in 0..<40 {
            guard let node = parent else { break }
            let role = node.attribute("AXRole") as? String
            if role == "AXSheet" || node.attribute("AXSubrole") as? String == "AXDialog" { return false }
            if role == "AXWebArea" {
                let url = node.attribute("AXURL")
                let scheme = (url as? URL)?.scheme ?? (url as? String).flatMap { URL(string: $0)?.scheme }
                return CodexField.isAppDocument(scheme)
            }
            parent = node.element("AXParent")
        }
        return false
    }

    func composerAtFocus() -> AXUIElement? {
        if isComposer(atFocus: true) { return self }
        guard let role = attribute("AXRole") as? String,
            ["AXStaticText", "AXGroup", "AXParagraph"].contains(role) else { return nil }
        if let editor = element("AXEditableAncestor"), editor.isComposer(atFocus: true) { return editor }
        var parent = element("AXParent")
        for _ in 0..<6 {
            guard let node = parent, let role = node.attribute("AXRole") as? String,
                ["AXGroup", "AXTextArea", "AXTextField", "AXParagraph"].contains(role) else { break }
            if node.isComposer(atFocus: true) { return node }
            parent = node.element("AXParent")
        }
        return nil
    }

    func findComposer(until deadline: TimeInterval) -> AXUIElement? {
        var pending = [self]
        for _ in 0..<600 {
            guard let node = pending.popLast(), ProcessInfo.processInfo.systemUptime < deadline else { break }
            guard let role = node.attribute("AXRole") as? String else { continue }
            if ["AXTextArea", "AXTextField", "AXGroup"].contains(role), node.isComposer() { return node }
            if ["AXStaticText", "AXButton", "AXImage", "AXLink", "AXToolbar", "AXMenu", "AXSheet",
                "AXOutline", "AXRow", "AXTable", "AXList"].contains(role) { continue }
            if let children = node.attribute("AXChildren") as? [AXUIElement] {
                pending.append(contentsOf: children.suffix(600))
            }
        }
        return nil
    }
}

struct CodexField: CommandField {
    static let bundleID = "com.openai.codex"
    let pid: pid_t
    let app: AXUIElement
    let window: AXUIElement
    let editor: AXUIElement

    var commandLanguage: Language {
        if let selected = Language(rawValue: UserDefaults.standard.string(forKey: "commandLanguage") ?? "") {
            return selected
        }
        let hint = editor.attribute("AXPlaceholderValue") as? String
        var next: AXUIElement? = editor
        for _ in 0..<32 {
            guard let node = next else { break }
            if let detected = Language.detect(hint: hint, language: node.attribute("AXLanguage") as? String) {
                return detected
            }
            if node.attribute("AXRole") as? String == "AXWebArea" { break }
            next = node.element("AXParent")
        }
        return .interface
    }

    static func matches(role: String, classes: [String], id: String?, focusedHint: String? = nil) -> Bool {
        guard ["AXTextArea", "AXTextField", "AXGroup"].contains(role) else { return false }
        if classes.contains("ProseMirror") || id == "prompt-textarea" { return true }
        guard role == "AXTextArea", classes.isEmpty, let hint = focusedHint?.lowercased() else { return false }
        return Language.detect(hint: hint, language: nil) != nil
    }

    static func isAppDocument(_ scheme: String?) -> Bool {
        guard let scheme else { return true }
        return ["app", "codex", "chatgpt", "file"].contains(scheme.lowercased())
    }

    static func prepare(_ pid: pid_t) -> AXUIElement {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.4)
        _ = app.attribute("AXRole")
        if app.attribute("AXManualAccessibility") as? Bool != true {
            let result = AXUIElementSetAttributeValue(app, "AXManualAccessibility" as CFString, kCFBooleanTrue)
            if result == .attributeUnsupported {
                AXUIElementSetAttributeValue(app, "AXEnhancedUserInterface" as CFString, kCFBooleanTrue)
            }
        }
        return app
    }

    static func liveSelection(_ catalog: ModelCatalog) -> PickerSelection? {
        guard let front = NSWorkspace.shared.frontmostApplication, front.bundleIdentifier == bundleID,
            let model = catalog.models.first, AXIsProcessTrusted() else { return nil }
        let pid = front.processIdentifier
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.15)
        guard let window = app.currentWindow else { return nil }
        let focused = app.element("AXFocusedUIElement") ?? window.element("AXFocusedUIElement")
        guard let editor = focused?.composerAtFocus()
            ?? window.findComposer(until: ProcessInfo.processInfo.systemUptime + 0.18) else { return nil }
        let field = CodexField(pid: pid, app: app, window: window, editor: editor)
        let request = PickerRequest(target: model, catalog: catalog)
        let selection = NativePicker(surface: field, request: request).currentSelection()
        return field.isCurrentWindow ? selection : nil
    }

    static func perform(_ input: CommandInput, pid: pid_t, launching: Bool) -> String {
        let app = prepare(pid)
        let start = ProcessInfo.processInfo.systemUptime
        let deadline = start + (launching ? 8 : 2.5)
        var active = !launching
        var originalWindow: AXUIElement?
        var hadFocus = false
        var nextSearch = start + 0.15
        repeat {
            if NSWorkspace.shared.frontmostApplication?.processIdentifier == pid {
                active = true
                if let window = app.currentWindow {
                    if let originalWindow, window != originalWindow { return tr("Окно Codex изменилось", "Codex window changed") }
                    originalWindow = window
                    let focused = app.element("AXFocusedUIElement") ?? window.element("AXFocusedUIElement")
                    hadFocus = hadFocus || focused != nil
                    let atFocus = focused?.composerAtFocus()
                    var target = atFocus
                    let now = ProcessInfo.processInfo.systemUptime
                    if target == nil && now >= nextSearch {
                        target = window.findComposer(until: min(deadline, now + 0.65))
                        nextSearch = ProcessInfo.processInfo.systemUptime + 0.25
                    }
                    if let editor = target {
                        let field = CodexField(pid: pid, app: app, window: window, editor: editor)
                        guard field.isCurrentWindow else { return tr("Окно Codex изменилось", "Codex window changed") }
                        if atFocus == nil && input.choice == nil {
                            let latest = app.element("AXFocusedUIElement") ?? window.element("AXFocusedUIElement")
                            guard latest == focused else { continue }
                            AXUIElementSetAttributeValue(editor, "AXFocused" as CFString, kCFBooleanTrue)
                            for _ in 0..<8 {
                                if field.focused { break }
                                Thread.sleep(forTimeInterval: 0.04)
                            }
                        }
                        return input.apply(to: field)
                    }
                }
            } else if active {
                return tr("Ввод отменён · Codex неактивен", "Input canceled · Codex inactive")
            }
            Thread.sleep(forTimeInterval: 0.06)
        } while ProcessInfo.processInfo.systemUptime < deadline
        if originalWindow == nil { return tr("Окно Codex недоступно", "Codex window unavailable") }
        return hadFocus ? tr("Не распознано поле чата Codex", "Codex message field not found") : tr("Codex не сообщил, где курсор", "No cursor reported by Codex")
    }

    var isCurrentWindow: Bool {
        guard let front = NSWorkspace.shared.frontmostApplication else { return false }
        return front.processIdentifier == pid && front.bundleIdentifier == Self.bundleID
            && app.currentWindow == window
    }

    private func insideEditor(_ active: AXUIElement) -> Bool {
        return active == editor || active.composerAtFocus() == editor
    }

    private var focused: Bool {
        guard isCurrentWindow, let active = app.element("AXFocusedUIElement") ?? window.element("AXFocusedUIElement")
        else { return false }
        return insideEditor(active)
    }

    func text() -> String? {
        guard focused, let value = editor.attribute("AXValue") as? String else { return nil }
        let snapshot = ComposerValue(
            value: value, selection: editor.selection,
            placeholder: editor.attribute("AXPlaceholderValue") as? String,
            count: editor.attribute("AXNumberOfCharacters") as? Int,
            emptyEditor: !value.isEmpty && editor.marksEmptyEditor)
        guard editor.attribute("AXValue") as? String == value, focused else { return nil }
        return snapshot.text
    }

    func type(_ command: String) -> Bool {
        let keys = command.compactMap { CommandKey($0) }
        guard !keys.isEmpty, keys.count == command.count, text() == "",
            (editor.selection?.length ?? 0) == 0, focused else { return false }
        for key in keys {
            key.down.postToPid(pid)
            key.up.postToPid(pid)
        }
        return true
    }

    func check(_ command: String) -> CommandCheck {
        guard isCurrentWindow else { return .lostFocus }
        guard let active = app.element("AXFocusedUIElement") ?? window.element("AXFocusedUIElement")
        else { return .noFocus }
        if !insideEditor(active) {
            let role = active.attribute("AXRole") as? String ?? ""
            guard ["AXMenuItem", "AXList", "AXListBox", "AXRow", "AXOption", "AXStaticText", "AXGroup", "AXMenu"]
                .contains(role) else { return .lostFocus }
            guard editor.attribute("AXFocused") as? Bool == true
                || active.element("AXEditableAncestor") == editor
                || editor.controlsSuggestion(active) else { return .menu }
        }
        let raw = editor.commandValue(length: command.utf16.count)
        return .compare(raw, with: command)
    }

    func enter(ifTextIs command: String) -> Bool {
        guard let key = CommandKey(nil), check(command) == .ready, isCurrentWindow else { return false }
        key.down.postToPid(pid)
        key.up.postToPid(pid)
        return true
    }

    func choose(_ request: PickerRequest) -> PickerResult {
        NativePicker(surface: self, request: request).apply()
    }
}
