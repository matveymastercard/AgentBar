import AppKit
import ServiceManagement

final class AgentBar: NSObject, NSApplicationDelegate, NSMenuDelegate {
    let source: AgentSource = CodexSource()
    let panel = TouchPanel()
    let desktop = CodexField.bundleID
    private var sending = false
    private var chosen: PickerSelection?
    private var pickerStatus: String?
    private var sessionStamp: Date?
    let settings = UserDefaults.standard
    private var status: NSStatusItem!
    private var polling = false
    private var lastPoll = Date.distantPast
    private var ticks = 0
    private var lastFace = Face.eyes
    private var isCodex: Bool { NSWorkspace.shared.frontmostApplication?.bundleIdentifier == desktop }
    private var automatic: Bool { !settings.bool(forKey: "showManually") }

    func applicationDidFinishLaunching(_ notification: Notification) {
        if let id = Bundle.main.bundleIdentifier,
            let previous = NSRunningApplication.runningApplications(withBundleIdentifier: id).first(where: {
                $0 != .current
            })
        {
            previous.activate()
            NSApp.terminate(nil)
            return
        }
        status = NSStatusBar.system.statusItem(withLength: 29)
        status.button?.image = Mascot.image(22)
        status.button?.toolTip = "AgentBar"
        let menu = NSMenu()
        menu.delegate = self
        status.menu = menu
        let strip = panel.strip
        strip.onChoice = { [weak self, weak strip] option in
            guard let self, let strip else { return }
            let request = PickerRequest(target: option, catalog: strip.state.catalog)
            var input = CommandInput(command: option.kind.rawValue, submit: false, choice: request)
            input.didSelect = { [weak self] selected in
                DispatchQueue.main.async {
                    guard let self else { return }
                    self.chosen = selected
                    self.panel.strip.state = self.displayState(self.panel.strip.state)
                }
            }
            self.send(input, from: strip)
        }
        strip.onCommand = { [weak self, weak strip] command, submit in
            guard let self, let strip else { return }
            self.send(CommandInput(command: command, submit: submit), from: strip)
        }
        panel.installLauncher()
        NSWorkspace.shared.notificationCenter.addObserver(
            self, selector: #selector(changed),
            name: NSWorkspace.didActivateApplicationNotification, object: nil)
        NSWorkspace.shared.notificationCenter.addObserver(
            self, selector: #selector(woke),
            name: NSWorkspace.didWakeNotification, object: nil)
        let timer = Timer(timeInterval: 0.125, repeats: true) { [weak self] _ in self?.refresh() }
        RunLoop.main.add(timer, forMode: .common)
        changed()
        refresh()
    }

    func applicationWillTerminate(_ notification: Notification) {
        panel.hide()
        panel.removeLauncher()
    }
    @objc func woke() {
        panel.installLauncher()
        changed()
    }
    @objc func changed() {
        if let app = NSWorkspace.shared.frontmostApplication, app.bundleIdentifier == desktop,
            AXIsProcessTrusted() {
            let pid = app.processIdentifier
            DispatchQueue.global(qos: .utility).async { _ = CodexField.prepare(pid) }
        }
        if automatic && isCodex { panel.show() } else { panel.hide() }
    }
    private func displayState(_ snapshot: Snapshot) -> Snapshot {
        var state = snapshot
        if let chosen {
            state.model = chosen.model.id
            state.effort = chosen.effort.id
        }
        return state
    }

    private func refresh() {
        let now = Date()
        panel.strip.animatePicker = panel.visible
        let visible = panel.visible
        if !polling && now.timeIntervalSince(lastPoll) > (visible ? 0.65 : 3) {
            let readSelection = visible && isCodex && !sending
            let previous = chosen
            polling = true
            lastPoll = now
            DispatchQueue.global(qos: .utility).async { [weak self] in
                guard let self else { return }
                let s = self.source.read(now: now)
                let live = readSelection ? CodexField.liveSelection(s.catalog) : nil
                DispatchQueue.main.async {
                    if self.sessionStamp != s.started {
                        self.chosen = nil
                        self.sessionStamp = s.started
                    }
                    if let live, self.isCodex, !self.sending, self.chosen == previous || self.chosen == nil {
                        self.chosen = live
                    }
                    self.panel.strip.state = self.displayState(s)
                    self.status.button?.toolTip = "Codex · " + s.activity.title + " · " + s.project
                    self.polling = false
                }
            }
        }
        ticks += 1
        let activity = panel.strip.state.activity
        let face = Face(activity, frame: ticks)
        if face != lastFace {
            lastFace = face
            panel.updateLauncher(face)
            status.button?.image = face == .eyes ? Mascot.image(22) : Mascot.image(22, .thinking, ticks % 8)
        }
        if visible {
            let strip = panel.strip
            strip.frameIndex = ticks
            if strip.state.activity != .idle || ticks % 4 == 0 { strip.needsDisplay = true }
        }
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        func add(_ name: String, _ selector: Selector? = nil, _ checked: Bool = false) {
            let item = menu.addItem(withTitle: name, action: selector, keyEquivalent: "")
            item.target = self
            item.state = checked ? .on : .off
        }
        if let pickerStatus {
            add(pickerStatus)
            menu.addItem(.separator())
        }
        if panel.available {
            add(panel.visible ? tr("Скрыть с Touch Bar", "Hide from Touch Bar") : tr("Показать на Touch Bar", "Show on Touch Bar"), #selector(toggle))
            add(tr("Показывать при переходе в Codex", "Show When Switching to Codex"), #selector(toggleAuto), automatic)
        }
        languageMenu(menu, title: tr("Язык", "Language"), key: "uiLanguage", automatic: tr("Системный", "System"))
        languageMenu(menu, title: tr("Язык команд Codex", "Codex Command Language"),
                     key: "commandLanguage", automatic: tr("Автоматически", "Automatic"))
        if !AXIsProcessTrusted() { add(tr("Разрешить ввод команд…", "Allow Command Input…"), #selector(authorize)) }
        if #available(macOS 13.0, *) {
            add(tr("Запускать при входе", "Open at Login"), #selector(login), SMAppService.mainApp.status == .enabled)
        }
        menu.addItem(.separator())
        add(tr("Завершить AgentBar", "Quit AgentBar"), #selector(quit))
    }
    private func languageMenu(_ menu: NSMenu, title: String, key: String, automatic: String) {
        let options = NSMenu(title: title)
        let selected = settings.string(forKey: key) ?? "auto"
        for (code, label) in [("auto", automatic), ("ru", "Русский"), ("en", "English")] {
            let item = options.addItem(withTitle: label, action: #selector(setLanguage(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = (key, code)
            item.state = code == selected ? .on : .off
        }
        menu.addItem(withTitle: title, action: nil, keyEquivalent: "").submenu = options
    }

    @objc func setLanguage(_ sender: NSMenuItem) {
        guard let (key, code) = sender.representedObject as? (String, String) else { return }
        settings.set(code, forKey: key)
        guard key == "uiLanguage" else { return }
        pickerStatus = nil
        panel.strip.notice = nil
        panel.strip.needsDisplay = true
        panel.updateLauncher(lastFace)
        let s = panel.strip.state
        status.button?.toolTip = "Codex · " + s.activity.title + " · " + s.project
    }

    @objc func toggle() {
        if panel.visible { panel.hide() } else { panel.show() }
    }
    @objc func toggleAuto() {
        settings.set(automatic, forKey: "showManually")
        changed()
    }
    @objc func quit() { NSApp.terminate(nil) }
    @available(macOS 13.0, *)
    @objc func login() {
        do {
            if SMAppService.mainApp.status == .enabled {
                try SMAppService.mainApp.unregister()
            } else {
                try SMAppService.mainApp.register()
                if SMAppService.mainApp.status == .requiresApproval {
                    SMAppService.openSystemSettingsLoginItems()
                }
            }
        } catch { NSAlert(error: error).runModal() }
    }
    @objc func authorize() {
        let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        _ = AXIsProcessTrustedWithOptions([key: true] as CFDictionary)
    }
    private func send(_ input: CommandInput, from strip: Strip) {
        guard source.commands.contains(input.command) else { return }
        guard !sending else { strip.showNotice(tr("Дождись завершения ввода", "Wait for input to finish")); return }
        guard AXIsProcessTrusted() else {
            strip.showNotice(tr("Меню маскота → Разрешить ввод команд…", "Mascot menu → Allow Command Input…"))
            return
        }
        let workspace = NSWorkspace.shared
        guard let url = workspace.urlForApplication(withBundleIdentifier: desktop) else {
            strip.showNotice(tr("Codex не найден", "Codex not found"))
            return
        }
        sending = true
        let earliest = ProcessInfo.processInfo.systemUptime + (input.choice == nil ? 0 : 0.65)
        func finish(_ message: String) {
            let delay = max(0, earliest - ProcessInfo.processInfo.systemUptime)
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
                self.sending = false
                if let choice = input.choice {
                    self.pickerStatus = choice.target.kind.rawValue + " · " + message
                }
                strip.showNotice(message)
            }
        }
        func perform(_ app: NSRunningApplication, launching: Bool) {
            guard app.bundleIdentifier == self.desktop else { finish(tr("Codex не найден", "Codex not found")); return }
            let pid = app.processIdentifier
            DispatchQueue.global(qos: .userInitiated).async {
                let message = CodexField.perform(input, pid: pid, launching: launching)
                DispatchQueue.main.async { finish(message) }
            }
        }
        if let app = workspace.frontmostApplication, app.bundleIdentifier == desktop {
            perform(app, launching: false)
        } else {
            strip.showNotice(tr("Открываю Codex…", "Opening Codex…"))
            let config = NSWorkspace.OpenConfiguration()
            config.activates = true
            workspace.openApplication(at: url, configuration: config) { app, _ in
                DispatchQueue.main.async {
                    guard let app else { finish(tr("Не удалось открыть Codex", "Could not open Codex")); return }
                    perform(app, launching: true)
                }
            }
        }
    }
}

@main struct Main {
    static func main() {
        let app = NSApplication.shared
        _ = app.setActivationPolicy(.accessory)
        let delegate = AgentBar()
        app.delegate = delegate
        withExtendedLifetime(delegate) { app.run() }
    }
}
