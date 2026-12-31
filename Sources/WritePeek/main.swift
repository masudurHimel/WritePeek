import AppKit
import Combine
import SwiftUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private let settings = AppSettings()
    private let model = SettingsModel()
    private lazy var updates = UpdateModel(settings: settings)
    private var coordinator: Coordinator!
    private var menuBar: MenuBar!
    private var window: NSWindow?
    private var bag: Set<AnyCancellable> = []

    func applicationDidFinishLaunching(_ notification: Notification) {
        coordinator = Coordinator(settings: settings)
        coordinator.openSettings = { [weak self] in self?.showSettings($0) }
        menuBar = MenuBar(settings: settings, coordinator: coordinator, updates: updates) { [weak self] in self?.showSettings($0) }
        settings.objectWillChange.merge(with: coordinator.objectWillChange).receive(on: DispatchQueue.main)
            .sink { [weak self] in self?.menuBar.refresh() }.store(in: &bag)
        NSApp.mainMenu = menu()
        model.loadApps()
        // Without a Dock icon, a window on the first start is what shows that WritePeek is there.
        if !coordinator.trusted { showSettings(.permissions) }
        if CommandLine.arguments.contains("--selftest") { SelfTest.run(coordinator, settings) }
    }

    /// Opening the app again, from Finder or Spotlight.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        showSettings(nil)
        return false
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
    func applicationWillTerminate(_ notification: Notification) { coordinator.shutDown() }

    @objc private func openSettings() { showSettings(nil) }

    private func showSettings(_ tab: SettingsTab?) {
        if let tab { model.tab = tab }
        if window == nil {
            let next = NSWindow(contentRect: NSRect(origin: .zero, size: SettingsView.size), styleMask: [.titled, .closable, .miniaturizable], backing: .buffered, defer: false)
            next.title = "WritePeek"
            next.contentView = NSHostingView(rootView: SettingsView(model: model, settings: settings, coordinator: coordinator, updates: updates))
            next.isReleasedWhenClosed = false
            next.collectionBehavior = [.moveToActiveSpace] // comes to the desktop the person is on
            next.center()
            NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: next, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.coordinator.recording = false } // or the hotkey would stay off
            }
            window = next
        }
        model.loadApps()
        NSApp.activate()
        window?.makeKeyAndOrderFront(nil)
        window?.orderFrontRegardless()
    }

    /// Never on screen, as WritePeek is menu bar only, but it makes ⌘C, ⌘V, ⌘W and the like work in Settings.
    private func menu() -> NSMenu {
        let main = NSMenu()
        func add(_ title: String, _ items: [NSMenuItem]) {
            let holder = NSMenuItem(), menu = NSMenu(title: title)
            items.forEach(menu.addItem)
            holder.submenu = menu
            main.addItem(holder)
        }
        func item(_ title: String, _ action: Selector, _ key: String, _ flags: NSEvent.ModifierFlags = .command) -> NSMenuItem {
            let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
            item.keyEquivalentModifierMask = flags
            return item
        }
        let settingsItem = item("Settings…", #selector(openSettings), ",")
        settingsItem.target = self
        add("WritePeek", [settingsItem, item("Quit WritePeek", #selector(NSApplication.terminate(_:)), "q")])
        add("Edit", [
            item("Undo", Selector(("undo:")), "z"), item("Redo", Selector(("redo:")), "z", [.command, .shift]),
            item("Cut", #selector(NSText.cut(_:)), "x"), item("Copy", #selector(NSText.copy(_:)), "c"),
            item("Paste", #selector(NSText.paste(_:)), "v"), item("Select All", #selector(NSText.selectAll(_:)), "a"),
        ])
        add("Window", [item("Close", #selector(NSWindow.performClose(_:)), "w"), item("Minimize", #selector(NSWindow.performMiniaturize(_:)), "m")])
        return main
    }
}

signal(SIGPIPE, SIG_IGN) // writing to a `claude` that has just ended must not end WritePeek too

MainActor.assumeIsolated {
    let arguments = CommandLine.arguments
    // `WritePeek --rewrite polish` reads text from standard input, for timing Claude without the interface.
    if let at = arguments.firstIndex(of: "--rewrite"), at + 1 < arguments.count, let kind = RewriteKind(rawValue: arguments[at + 1]) {
        SelfTest.rewriteFromInput(kind)
    }
    let app = NSApplication.shared
    app.setActivationPolicy(.accessory)
    // `WritePeek --pictures folder` draws every screen into image files.
    if let at = arguments.firstIndex(of: "--pictures"), at + 1 < arguments.count {
        SelfTest.pictures(URL(fileURLWithPath: arguments[at + 1], isDirectory: true))
    }
    let delegate = AppDelegate()
    app.delegate = delegate
    withExtendedLifetime(delegate) { app.run() }
}
