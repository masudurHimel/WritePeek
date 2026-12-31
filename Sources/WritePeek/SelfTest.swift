import AppKit
import Carbon.HIToolbox
import SwiftUI

/// Checks the app on a real Mac, where unit tests can't reach.
/// `open -n WritePeek.app --args --selftest` opens a sample in TextEdit, and in Chrome
/// if it is installed, and goes through the whole flow with real clicks and key
/// presses. It takes the mouse and keyboard for about a minute and writes what it saw
/// to ~/Library/Application Support/WritePeek/selftest.txt.
@MainActor
enum SelfTest {
    private static let folder = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("WritePeek", isDirectory: true)
    private static var lines: [String] = []

    private static func note(_ name: String, _ passed: Bool, _ detail: String = "") {
        lines.append("\(passed ? "PASS" : "FAIL")  \(name)\(detail.isEmpty ? "" : ": " + detail)")
        try? lines.joined(separator: "\n").appending("\n").write(to: folder.appendingPathComponent("selftest.txt"), atomically: true, encoding: .utf8)
    }

    private static func sleep(_ seconds: Double) async { try? await Task.sleep(for: .seconds(seconds)) }

    private static func wait(_ seconds: Double, _ test: () -> Bool) async -> Bool {
        let end = Date().addingTimeInterval(seconds)
        while Date() < end { if test() { return true }; await sleep(0.05) }
        return test()
    }

    private static func press(_ key: Int, _ flags: CGEventFlags = .maskCommand) async {
        await withCheckedContinuation { done in TextAccess.queue.async { _ = TextAccess.keysAreUp()
            for down in [true, false] {
                let event = CGEvent(keyboardEventSource: nil, virtualKey: CGKeyCode(key), keyDown: down)
                event?.flags = flags
                event?.post(tap: .cghidEventTap)
            }
            done.resume()
        } }
    }

    /// `point` has a top-left origin.
    private static func click(_ point: CGPoint, times: Int = 1) async {
        for count in 1...times {
            for type in [CGEventType.leftMouseDown, .leftMouseUp] {
                let event = CGEvent(mouseEventSource: nil, mouseType: type, mouseCursorPosition: point, mouseButton: .left)
                event?.setIntegerValueField(.mouseEventClickState, value: Int64(count))
                event?.post(tap: .cghidEventTap)
                await sleep(0.03)
            }
        }
    }

    /// A place in the floating window: `x` from its left, or from its right if negative.
    private static func inPanel(_ coordinator: Coordinator, x: CGFloat) -> CGPoint {
        let frame = coordinator.panelFrame, top = NSScreen.screens.first?.frame.maxY ?? 0
        return CGPoint(x: x < 0 ? frame.maxX + x : frame.minX + x, y: top - frame.midY)
    }

    static func run(_ coordinator: Coordinator, _ settings: AppSettings) {
        Task {
            lines = []
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            note("Accessibility is on", coordinator.trusted)
            guard coordinator.trusted else { return }
            let was = (settings.always, settings.showFirst, settings.paused), apps = settings.apps
            for bundle in ["com.apple.TextEdit", "com.google.Chrome"] { settings.apps.chosen[bundle] = true }
            (settings.always, settings.showFirst, settings.paused) = (true, true, false)
            let text = "hey guys, i was thinking may be we can meet on friday evening if everyone are free"

            let plain = folder.appendingPathComponent("selftest-sample.txt")
            try? text.write(to: plain, atomically: true, encoding: .utf8)
            await flow("TextEdit", URL(fileURLWithPath: "/System/Applications/TextEdit.app"), plain, text, coordinator, settings)
            if let chrome = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.google.Chrome") {
                let page = folder.appendingPathComponent("selftest-sample.html")
                try? "<!DOCTYPE html><meta charset=utf-8><title>WritePeek self-test</title><textarea autofocus style='font:18px sans-serif;width:800px;height:120px'>\(text)</textarea>".write(to: page, atomically: true, encoding: .utf8)
                await flow("Chrome", chrome, page, text, coordinator, settings)
            }
            (settings.always, settings.showFirst, settings.paused) = was
            settings.apps = apps
            note("Finished", true)
        }
    }

    private static func flow(_ name: String, _ editor: URL, _ file: URL, _ text: String, _ coordinator: Coordinator, _ settings: AppSettings) async {
        func check(_ what: String, _ passed: Bool, _ detail: String = "") { note("\(name): \(what)", passed, detail) }
        coordinator.close()
        settings.always = true
        guard let app = try? await NSWorkspace.shared.open([file], withApplicationAt: editor, configuration: NSWorkspace.OpenConfiguration()) else { return check("opens", false) }
        let pid = app.processIdentifier
        func isFront() -> Bool { NSWorkspace.shared.frontmostApplication?.processIdentifier == pid }
        func content() -> String? { TextAccess.wholeText(pid) }
        TextAccess.queue.async { TextAccess.wake(app) }
        let opened = await wait(12) { isFront() && content() == text }
        check("opens the sample", opened, opened ? "" : TextAccess.isBlocked(pid) ? "macOS isn’t letting WritePeek into \(name)" : "found: \(content()?.prefix(80) ?? "nothing")")
        guard opened else { return } // never type into something else
        await sleep(0.8)
        let before = NSPasteboard.general.string(forType: .string)

        // Always, with the keyboard, then with the mouse.
        await press(kVK_ANSI_A)
        check("buttons appear after ⌘A", await wait(4) { coordinator.stage == .buttons })
        check("the right text is read", coordinator.selection?.text == text, coordinator.selection.map { "editable \($0.editable), position \($0.rect.map { "\($0)" } ?? "none")" } ?? "nothing read")
        await press(kVK_RightArrow, [])
        check("buttons go away when the selection does", await wait(2) { coordinator.stage == .hidden })
        guard let rect = coordinator.selection?.rect else { return check("position is known", false) }
        await sleep(0.7)
        await click(CGPoint(x: rect.minX + 60, y: rect.minY + min(rect.height / 2, 10)), times: 3)
        check("buttons appear after a triple-click", await wait(4) { coordinator.stage == .buttons })
        await sleep(0.3)
        let top = NSScreen.screens.first?.frame.maxY ?? 0, frame = coordinator.panelFrame
        let gap = (top - frame.maxY) - (coordinator.selection?.rect?.maxY ?? 0)
        check("buttons sit just below the text", abs(gap - 8) < 2, "\(gap) points below")

        guard coordinator.stage == .buttons else { return }
        var began = Date()
        await click(inPanel(coordinator, x: 60))
        check("Polish starts on a click", await wait(1) { coordinator.stage == .working || coordinator.stage == .result })
        _ = await wait(30) { !coordinator.output.isEmpty || coordinator.stage == .result }
        let first = Date().timeIntervalSince(began)
        _ = await wait(60) { coordinator.stage == .result }
        check("Polish answers", coordinator.finished, String(format: "first words %.1f s, all %.1f s: ", first, Date().timeIntervalSince(began)) + (coordinator.output.isEmpty ? coordinator.problem : coordinator.output))
        check("the app stays in front", isFront())
        guard coordinator.finished else { return coordinator.close() }
        let polished = coordinator.output

        await sleep(0.4)
        await press(kVK_Return, [])
        check("Return replaces the text", await wait(6) { content() == polished }, coordinator.problem)
        check("the window goes away", await wait(4) { coordinator.stage == .hidden })
        await sleep(0.6)
        check("the clipboard is put back", NSPasteboard.general.string(forType: .string) == before)
        await press(kVK_ANSI_Z)
        check("⌘Z brings the old text back", await wait(4) { content() == text }, content() == text ? "" : content() ?? "")

        // The same text again after closing it, and pausing while the buttons show.
        await press(kVK_ANSI_A)
        _ = await wait(4) { coordinator.stage == .buttons }
        coordinator.close()
        await sleep(0.3)
        await press(kVK_ANSI_A)
        check("the same text can be selected again", await wait(4) { coordinator.stage == .buttons })
        settings.paused = true
        check("Pause takes the buttons away", await wait(1) { coordinator.stage == .hidden })
        settings.paused = false

        // Hotkey only.
        settings.always = false
        coordinator.close()
        await sleep(0.5)
        await press(kVK_ANSI_A)
        await sleep(0.9)
        check("no buttons by themselves in hotkey mode", coordinator.stage == .hidden)
        let shortcut = settings.shortcut
        await press(Int(shortcut.keyCode), CGEventFlags(rawValue: UInt64(shortcut.modifiers)))
        check("the hotkey brings the buttons", await wait(4) { coordinator.stage == .buttons })
        guard coordinator.stage == .buttons else { return }
        await sleep(0.3)
        await click(CGPoint(x: rect.minX + 60, y: rect.minY + min(rect.height / 2, 10)))
        check("a click elsewhere takes them away", await wait(1) { coordinator.stage == .hidden })
        await sleep(0.7)
        await press(kVK_ANSI_A)
        await press(Int(shortcut.keyCode), CGEventFlags(rawValue: UInt64(shortcut.modifiers)))
        _ = await wait(4) { coordinator.stage == .buttons }
        await sleep(0.3)
        began = Date()
        await press(kVK_ANSI_R, [])
        _ = await wait(60) { coordinator.stage == .result }
        check("R rephrases", coordinator.finished && coordinator.kind == .rephrase, String(format: "%.1f s: ", Date().timeIntervalSince(began)) + (coordinator.output.isEmpty ? coordinator.problem : coordinator.output))
        await press(kVK_Escape, [])
        check("Esc closes", await wait(2) { coordinator.stage == .hidden })
        check("the text is as it was", content() == text)
        settings.always = true
    }

    /// A message being written, with its text selected and the floating window below it.
    private struct Scene: View {
        let text: String, coordinator: Coordinator, size: CGSize
        var body: some View {
            VStack(alignment: .leading, spacing: 10) {
                Text(selected).font(.system(size: 17)).lineSpacing(5).frame(width: 440, alignment: .leading)
                    .padding(16).background(RoundedRectangle(cornerRadius: 12).fill(Look.panel)).overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Look.line))
                FloatingView(coordinator: coordinator).frame(width: size.width, height: size.height).shadow(color: .black.opacity(0.18), radius: 14, y: 6).padding(.leading, 16)
            }
            .foregroundStyle(Look.ink).padding(28).background(RoundedRectangle(cornerRadius: 18).fill(Look.soft))
        }

        private var selected: AttributedString {
            var all = AttributedString(text)
            all.backgroundColor = Color(light: 0xB9D7FB, dark: 0x2F5688)
            return all
        }
    }

    /// Draws the app's screens with sample content into PNG files, light and dark. The README uses them.
    static func pictures(_ folder: URL) -> Never {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let name = "app.writepeek.pictures", store = UserDefaults(suiteName: name) ?? .standard
        store.removePersistentDomain(forName: name)
        let settings = AppSettings(store: store), coordinator = Coordinator(settings: settings), model = SettingsModel(), updates = UpdateModel(settings: settings)
        // Only apps that every Mac has, so that nobody's own apps end up in a picture.
        let sample = ["com.apple.iCal", "com.apple.mail", "com.apple.MobileSMS", "com.apple.Notes", "com.apple.reminders", "com.apple.TextEdit"]
        model.apps = InstalledApp.all().filter { sample.contains($0.id) }
        for id in ["com.apple.mail", "com.apple.MobileSMS", "com.apple.Notes"] { settings.apps.chosen[id] = true }

        func draw(_ name: String, _ view: some View) {
            for dark in [false, true] {
                let host = NSHostingView(rootView: view)
                let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 10, height: 10), styleMask: .borderless, backing: .buffered, defer: false)
                window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
                window.backgroundColor = .clear
                window.contentView = host
                window.setContentSize(host.fittingSize)
                RunLoop.main.run(until: Date().addingTimeInterval(0.4))
                window.setContentSize(host.fittingSize)
                host.layoutSubtreeIfNeeded()
                guard let image = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { continue }
                host.cacheDisplay(in: host.bounds, to: image)
                try? image.representation(using: .png, properties: [:])?.write(to: folder.appendingPathComponent("\(name)-\(dark ? "dark" : "light").png"))
            }
        }
        let draft = "hey guys, i was thinking may be we can meet on friday evening if everyone are free"
        let answer = "Hey guys, I was thinking we could meet on Friday evening if everyone’s free."
        let selection = Selection(pid: 0, bundle: "", appName: "Messages", text: draft, range: nil, rect: nil, editable: .yes)
        func scene(_ name: String) { draw(name, Scene(text: draft, coordinator: coordinator, size: FloatingPanel.size(coordinator))) }
        coordinator.pose(.buttons); scene("buttons")
        coordinator.pose(.working); scene("thinking")
        coordinator.pose(.result, output: answer, finished: true, selection: selection); scene("result")
        coordinator.pose(.notice("WritePeek is off in Messages", action: "Turn on")); scene("notice")
        for tab in SettingsTab.allCases where tab != .permissions && tab != .updates { // these differ between versions of macOS and of WritePeek
            coordinator.pose(.hidden)
            model.tab = tab
            draw("settings-\(tab.rawValue.lowercased())", SettingsView(model: model, settings: settings, coordinator: coordinator, updates: updates).clipShape(RoundedRectangle(cornerRadius: 12)).overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Look.line)))
        }
        store.removePersistentDomain(forName: name)
        exit(0)
    }

    static func rewriteFromInput(_ kind: RewriteKind) -> Never {
        let text = String(decoding: FileHandle.standardInput.readDataToEndOfFile(), as: UTF8.self)
        let settings = AppSettings(), runner = ClaudeRunner()
        let model = ProcessInfo.processInfo.environment["WRITEPEEK_MODEL"].flatMap(ClaudeModel.init) ?? .haiku
        let warm = CommandLine.arguments.contains("--warm")
        nonisolated(unsafe) var began = Date(), first: TimeInterval?
        let go = { @MainActor @Sendable in
            began = Date()
            let tag = Prompt.freshTag(avoiding: text)
            runner.rewrite(message: Prompt.message(kind: kind, rules: settings.rules(for: kind), text: text, earlier: [], tag: tag), model: model, onText: { _ in
                if first == nil { first = Date().timeIntervalSince(began) }
            }, onEnd: { result in
                let times = String(format: "[%@%@] first words %.2f s, all %.2f s\n", model.rawValue, warm ? ", warm" : "", first ?? -1, Date().timeIntervalSince(began))
                FileHandle.standardError.write(Data(times.utf8))
                switch result {
                case .success(let answer): print(Prompt.tidy(answer, original: text, tag: tag)); exit(0)
                case .failure(let error): print(error.message); exit(1)
                }
            })
        }
        if warm { runner.warmUp(model); DispatchQueue.main.asyncAfter(deadline: .now() + 2, execute: go) } else { go() }
        withExtendedLifetime(runner) { RunLoop.main.run() }
        exit(1)
    }
}
