import AppKit

final class LauncherButton: NSButton {
    override func draw(_ dirtyRect: NSRect) {
        ink(isHighlighted ? 0x595959 : 0x363636).setFill()
        bounds.fill()
        guard let image, let context = NSGraphicsContext.current?.cgContext else { return }
        let frame = NSRect(
            x: bounds.midX - image.size.width / 2, y: bounds.midY - image.size.height / 2,
            width: image.size.width, height: image.size.height)
        context.beginTransparencyLayer(auxiliaryInfo: nil)
        image.draw(
            in: backingAlignedRect(
                frame, options: [.alignMinXNearest, .alignMinYNearest, .alignWidthNearest, .alignHeightNearest]),
            from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
        NSColor.white.setFill()
        bounds.fill(using: .sourceIn)
        context.endTransparencyLayer()
    }
}

final class TouchPanel: NSObject, NSTouchBarDelegate {
    private let bar = NSTouchBar()
    let strip = Strip(frame: NSRect(x: 0, y: 0, width: 700, height: 30))
    private let identifier = NSTouchBarItem.Identifier("local.agentbar.panel")
    private let showSelector = NSSelectorFromString("presentSystemModalTouchBar:systemTrayItemIdentifier:")
    private let hideSelector = NSSelectorFromString("minimizeSystemModalTouchBar:")
    private let addSelector = NSSelectorFromString("addSystemTrayItem:")
    private let removeSelector = NSSelectorFromString("removeSystemTrayItem:")
    private let launcherID = NSTouchBarItem.Identifier("local.agentbar.launcher")
    private(set) var launcher: NSCustomTouchBarItem?
    private typealias Presence = @convention(c) (NSString, Bool) -> Void
    private static let setPresence: Presence? = {
        guard
            let library = dlopen(
                "/System/Library/PrivateFrameworks/DFRFoundation.framework/DFRFoundation", RTLD_LAZY),
            let symbol = dlsym(library, "DFRElementSetControlStripPresenceForIdentifier")
        else { return nil }
        return unsafeBitCast(symbol, to: Presence.self)
    }()
    private var presented = false
    private var visibilityObservation: NSKeyValueObservation?
    var visible: Bool { bar.isVisible }
    var available: Bool {
        class_getClassMethod(NSTouchBar.self, showSelector) != nil
            && class_getClassMethod(NSTouchBar.self, hideSelector) != nil
    }
    override init() {
        super.init()
        bar.delegate = self
        bar.defaultItemIdentifiers = [identifier]
        bar.principalItemIdentifier = identifier
        visibilityObservation = bar.observe(\.isVisible, options: [.new]) { [weak self] _, change in
            guard change.newValue == false else { return }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak self] in
                guard let self, self.launcher != nil, !self.visible else { return }
                self.strip.cancelPress()
                self.presented = false
                self.installLauncher()
            }
        }
    }

    static func launcherIcon(_ face: Face = .eyes) -> NSImage {
        let image = NSImage(size: NSSize(width: 24, height: 22), flipped: true) { _ in
            guard let c = NSGraphicsContext.current?.cgContext else { return false }
            c.saveGState()
            defer { c.restoreGState() }
            c.setFillColor(NSColor.black.cgColor)
            for (x, y, w, h) in [
                (1, 5, 12, 12), (5, 1, 11, 12), (10, 2, 10, 12), (11, 5, 12, 12), (2, 8, 20, 11),
            ] {
                c.addEllipse(in: CGRect(x: x, y: y, width: w, height: h))
                c.fillPath()
            }
            c.setBlendMode(.clear)
            c.addPath(
                CGPath(
                    roundedRect: CGRect(x: 6, y: 7, width: 15, height: 10),
                    cornerWidth: 3, cornerHeight: 3, transform: nil))
            c.fillPath()
            c.setBlendMode(.normal)
            c.setLineCap(.round)
            c.setLineWidth(1.5)
            c.setStrokeColor(NSColor.black.cgColor)
            switch face {
            case .eyes:
                for x: CGFloat in [8.5, 15] {
                    c.move(to: CGPoint(x: x, y: 11.5))
                    c.addQuadCurve(to: CGPoint(x: x + 3.5, y: 11.5), control: CGPoint(x: x + 1.75, y: 14.5))
                    c.strokePath()
                }
            case .prompt(let cursor):
                c.setLineJoin(.round)
                c.move(to: CGPoint(x: 9, y: 9.5))
                c.addLine(to: CGPoint(x: 12.5, y: 12))
                c.addLine(to: CGPoint(x: 9, y: 14.5))
                if cursor {
                    c.move(to: CGPoint(x: 14.5, y: 14.5))
                    c.addLine(to: CGPoint(x: 18, y: 14.5))
                }
                c.strokePath()
            }
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = tr("Открыть AgentBar", "Open AgentBar")
        return image
    }

    func updateLauncher(_ face: Face) {
        guard let button = launcher?.view as? NSButton else { return }
        button.image = Self.launcherIcon(face)
        button.setAccessibilityLabel(tr("Открыть AgentBar", "Open AgentBar"))
    }

    private func register(_ item: NSTouchBarItem, using selector: Selector) {
        guard let method = class_getClassMethod(NSTouchBarItem.self, selector) else { return }
        typealias Change = @convention(c) (AnyClass, Selector, NSTouchBarItem) -> Void
        unsafeBitCast(method_getImplementation(method), to: Change.self)(NSTouchBarItem.self, selector, item)
    }

    func installLauncher() {
        guard available, let presence = Self.setPresence,
            class_getClassMethod(NSTouchBarItem.self, addSelector) != nil,
            class_getClassMethod(NSTouchBarItem.self, removeSelector) != nil
        else { return }
        if launcher == nil {
            let item = NSCustomTouchBarItem(identifier: launcherID)
            let button = LauncherButton(image: Self.launcherIcon(), target: self, action: #selector(show))
            button.isBordered = false
            button.setAccessibilityLabel(tr("Открыть AgentBar", "Open AgentBar"))
            item.view = button
            launcher = item
            register(item, using: addSelector)
        }
        presence(launcherID.rawValue as NSString, true)
    }

    func removeLauncher() {
        guard let item = launcher else { return }
        Self.setPresence?(launcherID.rawValue as NSString, false)
        register(item, using: removeSelector)
        launcher = nil
    }
    func touchBar(_ touchBar: NSTouchBar, makeItemForIdentifier id: NSTouchBarItem.Identifier)
        -> NSTouchBarItem?
    {
        guard id == identifier else { return nil }
        let item = NSCustomTouchBarItem(identifier: id)
        strip.heightAnchor.constraint(equalToConstant: 30).isActive = true
        item.view = strip
        return item
    }
    @objc func show() {
        guard available, !visible, let method = class_getClassMethod(NSTouchBar.self, showSelector) else {
            return
        }
        typealias Present = @convention(c) (AnyClass, Selector, NSTouchBar, NSString?) -> Void
        let trayID = launcher.map { $0.identifier.rawValue as NSString }
        unsafeBitCast(method_getImplementation(method), to: Present.self)(
            NSTouchBar.self, showSelector, bar, trayID)
        presented = true
    }
    func hide() {
        strip.cancelPress()
        guard presented, let method = class_getClassMethod(NSTouchBar.self, hideSelector) else { return }
        typealias Dismiss = @convention(c) (AnyClass, Selector, NSTouchBar) -> Void
        unsafeBitCast(method_getImplementation(method), to: Dismiss.self)(NSTouchBar.self, hideSelector, bar)
        presented = false
    }
}
