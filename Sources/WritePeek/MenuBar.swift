import AppKit

/// WritePeek's place in the menu bar: pause, switch off in the app in front, a new version, Settings, Quit.
@MainActor
final class MenuBar: NSObject, NSMenuDelegate {
    private let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    private let settings: AppSettings
    private let coordinator: Coordinator
    private let updates: UpdateModel
    private let openSettings: (SettingsTab?) -> Void

    init(settings: AppSettings, coordinator: Coordinator, updates: UpdateModel, openSettings: @escaping (SettingsTab?) -> Void) {
        self.settings = settings
        self.coordinator = coordinator
        self.updates = updates
        self.openSettings = openSettings
        super.init()
        item.button?.image = Self.nib
        item.button?.setAccessibilityLabel("WritePeek")
        item.button?.toolTip = "WritePeek"
        let menu = NSMenu()
        menu.delegate = self
        item.menu = menu
        refresh()
    }

    /// Dimmed while no buttons would appear.
    func refresh() { item.button?.appearsDisabled = settings.paused || !coordinator.trusted }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        if !coordinator.trusted { add(menu, "Finish Setup…", #selector(finishSetup)) }
        add(menu, settings.paused ? "Resume WritePeek" : "Pause WritePeek", #selector(togglePause))
        if let app = NSWorkspace.shared.frontmostApplication, let bundle = app.bundleIdentifier, bundle != Bundle.main.bundleIdentifier {
            let entry = add(menu, "Turn \(settings.apps.isOn(bundle) ? "Off" : "On") in \(app.localizedName ?? "This App")", #selector(toggleApp(_:)))
            entry.representedObject = bundle
            if coordinator.trusted, settings.apps.isOn(bundle), coordinator.blocked.contains(bundle) {
                add(menu, "Allow in \(app.localizedName ?? "This App") in System Settings…", #selector(allow))
            }
        }
        menu.addItem(.separator())
        if let version = updates.availableVersion { add(menu, "Get WritePeek \(version)…", #selector(getUpdate)) }
        add(menu, "Settings…", #selector(showSettings), ",")
        add(menu, "Quit WritePeek", #selector(quit), "q")
    }

    @discardableResult
    private func add(_ menu: NSMenu, _ title: String, _ action: Selector, _ key: String = "") -> NSMenuItem {
        let entry = NSMenuItem(title: title, action: action, keyEquivalent: key)
        entry.target = self
        menu.addItem(entry)
        return entry
    }

    @objc private func finishSetup() { openSettings(.permissions) }
    @objc private func allow() { coordinator.askForTrust() }
    @objc private func getUpdate() { updates.openReleasePage() }
    @objc private func togglePause() { settings.paused.toggle() }
    @objc private func showSettings() { openSettings(nil) }
    @objc private func quit() { NSApp.terminate(nil) }
    @objc private func toggleApp(_ sender: NSMenuItem) {
        guard let bundle = sender.representedObject as? String else { return }
        settings.apps.chosen[bundle] = !settings.apps.isOn(bundle)
    }

    /// The pen nib of the app icon, as a template image that follows the menu bar's color.
    static let nib: NSImage = {
        let image = NSImage(size: NSSize(width: 18, height: 18), flipped: true) { _ in
            let path = NSBezierPath()
            func line(_ points: [(CGFloat, CGFloat)], closed: Bool = false) {
                path.move(to: NSPoint(x: points[0].0, y: points[0].1))
                points.dropFirst().forEach { path.line(to: NSPoint(x: $0.0, y: $0.1)) }
                if closed { path.close() }
            }
            line([(4, 20), (7, 10), (14, 6), (18, 10), (14, 17)], closed: true)
            line([(4, 20), (11, 13)])
            line([(14, 6), (16, 4), (20, 8), (18, 10)])
            path.transform(using: AffineTransform(scale: 18.0 / 24))
            path.lineWidth = 1.5
            path.lineJoinStyle = .round
            path.lineCapStyle = .round
            NSColor.black.setStroke()
            path.stroke()
            return true
        }
        image.isTemplate = true
        return image
    }()
}
