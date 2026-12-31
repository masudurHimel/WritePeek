import AppKit
import SwiftUI

enum SettingsTab: String, CaseIterable { case general = "General", apps = "Apps", writing = "Writing", permissions = "Permissions", updates = "Updates" }

struct InstalledApp: Identifiable, Equatable {
    let id: String // bundle identifier
    let name: String
    let path: String

    static func all(running: [URL] = []) -> [InstalledApp] {
        let files = FileManager.default
        var found: [String: InstalledApp] = [:]
        func add(_ path: String) {
            guard let id = Bundle(path: path)?.bundleIdentifier, found[id] == nil else { return }
            let shown = files.displayName(atPath: path)
            found[id] = InstalledApp(id: id, name: shown.hasSuffix(".app") ? String(shown.dropLast(4)) : shown, path: path)
        }
        func look(_ folder: String, deep: Bool) {
            for name in (try? files.contentsOfDirectory(atPath: folder)) ?? [] {
                let path = folder + "/" + name
                if name.hasSuffix(".app") { add(path) } else if deep, !name.hasPrefix(".") { look(path, deep: false) }
            }
        }
        ["/Applications", "/System/Applications", files.homeDirectoryForCurrentUser.path + "/Applications"].forEach { look($0, deep: true) }
        add("/System/Library/CoreServices/Finder.app")
        running.forEach { add($0.path) } // apps kept elsewhere
        found[Bundle.main.bundleIdentifier ?? ""] = nil
        return found.values.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }
}

@MainActor
final class SettingsModel: ObservableObject {
    @Published var tab = SettingsTab.general
    @Published var apps: [InstalledApp] = []

    func loadApps() {
        let running = NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular }.compactMap(\.bundleURL)
        DispatchQueue.global(qos: .userInitiated).async {
            let found = InstalledApp.all(running: running)
            DispatchQueue.main.async { self.apps = found }
        }
    }
}

/// Two choices side by side, as in the design.
private struct Pair: View {
    let first: String, second: String
    @Binding var isFirst: Bool
    var body: some View {
        HStack(spacing: 2) { part(first, true); part(second, false) }
            .padding(3).background(RoundedRectangle(cornerRadius: 11).fill(Look.soft)).fixedSize()
    }

    private func part(_ title: String, _ value: Bool) -> some View {
        Button { isFirst = value } label: {
            Text(title).font(.system(size: 13, weight: .semibold)).padding(.horizontal, 12).frame(height: 32)
                .background { if isFirst == value { RoundedRectangle(cornerRadius: 8).fill(Look.panel).shadow(color: .black.opacity(0.2), radius: 1.5, y: 1) } }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain).accessibilityAddTraits(isFirst == value ? .isSelected : [])
    }
}

struct SettingsView: View {
    static let size = CGSize(width: 760, height: 560)

    @ObservedObject var model: SettingsModel
    @ObservedObject var settings: AppSettings
    @ObservedObject var coordinator: Coordinator
    @ObservedObject var updates: UpdateModel
    @State private var query = ""

    var body: some View {
        HStack(spacing: 0) {
            sidebar
            Rectangle().fill(Look.line).frame(width: 1)
            VStack(alignment: .leading, spacing: 6) {
                Text(model.tab.rawValue).font(.system(size: 22, weight: .bold))
                switch model.tab {
                case .general: general
                case .apps: apps
                case .writing: writing
                case .permissions: permissions
                case .updates: updateChecks
                }
            }
            .padding(EdgeInsets(top: 22, leading: 26, bottom: 20, trailing: 26)).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .foregroundStyle(Look.ink).background(Look.panel)
        .frame(width: Self.size.width, height: Self.size.height)
        .tint(Look.toggle)
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 2) {
            ForEach(SettingsTab.allCases, id: \.self) { tab in
                Button { model.tab = tab } label: {
                    Text(tab.rawValue).font(.system(size: 15, weight: .semibold))
                        .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 14).frame(height: 40)
                        .foregroundStyle(model.tab == tab ? Look.onAccent : Look.ink)
                        .background(RoundedRectangle(cornerRadius: 10).fill(model.tab == tab ? Look.accent : .clear))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain).accessibilityAddTraits(model.tab == tab ? .isSelected : [])
            }
            Spacer()
            Text(!coordinator.trusted ? "Not set up yet" : settings.paused ? "Paused" : "Running")
                .font(.system(size: 13)).foregroundStyle(Look.muted).padding(.horizontal, 14).padding(.bottom, 4)
        }
        .padding(EdgeInsets(top: 12, leading: 10, bottom: 12, trailing: 10)).frame(width: 180)
    }

    private func row(_ title: String, _ detail: String, line: Bool = true, @ViewBuilder _ control: () -> some View) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 14) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.system(size: 15, weight: .semibold))
                    Text(detail).font(.system(size: 13)).foregroundStyle(Look.muted).fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 8)
                control()
            }
            .frame(minHeight: 44).padding(.vertical, 13)
            if line { Rectangle().fill(Look.line).frame(height: 1) }
        }
    }

    // MARK: General

    private var general: some View {
        VStack(spacing: 0) {
            row("Show the buttons", settings.always ? "Each time you select text. The hotkey works too." : "Only when you press the hotkey.") {
                Pair(first: "Always", second: "Only with hotkey", isFirst: $settings.always)
            }
            row("Hotkey", coordinator.recording ? "Press at least two of ⌘ ⇧ ⌥ ⌃, then a letter or number. Esc cancels." : coordinator.shortcutTaken ? "Another app uses these keys. Choose others." : "Shows the buttons for the selected text.") {
                ShortcutField(shortcut: $settings.shortcut, recording: $coordinator.recording)
            }
            row("Claude model", "Haiku is the fastest. Sonnet and Opus take longer and use more of your plan.") {
                Picker("Claude model", selection: $settings.model) { ForEach(ClaudeModel.allCases) { Text($0.label).tag($0) } }.labelsHidden().controlSize(.large).fixedSize()
            }
            row("After I press a button", settings.showFirst ? "You choose Replace, Copy or Try again." : "Your text changes at once. ⌘Z in the app brings it back.") {
                Pair(first: "Show result first", second: "Replace right away", isFirst: $settings.showFirst)
            }
            row("Pause WritePeek", "No buttons until you turn this off.", line: false) { Toggle("Pause WritePeek", isOn: $settings.paused).toggleStyle(.switch).labelsHidden() }
        }
    }

    // MARK: Apps

    private var apps: some View {
        VStack(alignment: .leading, spacing: 8) {
            TextField("Search apps", text: $query).textFieldStyle(.plain).font(.system(size: 15)).padding(.horizontal, 12).frame(height: 38)
                .background(RoundedRectangle(cornerRadius: 10).fill(Look.soft)).overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Look.line))
            let shown = model.apps.filter { query.isEmpty || $0.name.localizedCaseInsensitiveContains(query) }
            if shown.isEmpty { Text(model.apps.isEmpty ? "Looking for your apps…" : "No app with that name.").font(.system(size: 13)).foregroundStyle(Look.muted).padding(.vertical, 8) }
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(shown) { app in
                        HStack(spacing: 14) {
                            Image(nsImage: NSWorkspace.shared.icon(forFile: app.path)).resizable().frame(width: 34, height: 34)
                            Text(app.name).font(.system(size: 15, weight: .semibold))
                            Spacer()
                            Toggle(app.name, isOn: Binding(get: { settings.apps.isOn(app.id) }, set: { settings.apps.chosen[app.id] = $0 })).toggleStyle(.switch).labelsHidden()
                        }
                        .padding(.vertical, 8).padding(.trailing, 12)
                        Rectangle().fill(Look.line).frame(height: 1)
                    }
                }
            }
            Text("WritePeek works only in the apps you turn on. Password fields are always skipped.").font(.system(size: 13)).foregroundStyle(Look.muted).padding(.top, 4)
        }
    }

    // MARK: Writing

    private var writing: some View {
        VStack(alignment: .leading, spacing: 10) {
            editor(.polish).frame(maxHeight: .infinity)
            editor(.rephrase).frame(height: 120)
        }
    }

    private func editor(_ kind: RewriteKind) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(kind.title).font(.system(size: 15, weight: .semibold))
                Spacer()
                Button("Reset") { settings.setRules(nil, for: kind) }.disabled((kind == .polish ? settings.polishRules : settings.rephraseRules) == nil)
            }
            .frame(height: 30)
            TextEditor(text: Binding(get: { settings.text(for: kind) }, set: { settings.setRules($0, for: kind) }))
                .font(.system(size: 14)).scrollContentBackground(.hidden).padding(8)
                .background(RoundedRectangle(cornerRadius: 10).fill(Look.soft)).overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Look.line))
                .accessibilityLabel("\(kind.title) instructions")
        }
    }

    // MARK: Permissions

    /// macOS 27.3 renamed the permission and gives it app by app.
    private var perApp: Bool { if #available(macOS 27.3, *) { true } else { false } }

    private var accessNote: String {
        switch (perApp, coordinator.trusted) {
        case (true, true): "WritePeek works in the apps you allowed in macOS. Set each app you write in to Always."
        case (true, false): "Add WritePeek to the list that opens, press Choose Apps and set each app you write in to Always. After an update, remove WritePeek with − and add it again."
        case (false, true): "Reads the selected text and pastes the result."
        case (false, false): "Turn on WritePeek in the list that opens. If it is already on there, turn it off and on again."
        }
    }

    private var permissions: some View {
        VStack(spacing: 0) {
            row(perApp ? "System & App Protection Override" : "Accessibility in macOS", accessNote) {
                if coordinator.trusted {
                    if perApp { Button("Choose apps") { coordinator.askForTrust() }.buttonStyle(FilledButton(filled: false)) }
                    else { Text("Ready").font(.system(size: 15, weight: .semibold)).foregroundStyle(Look.good) }
                }
                else { Button("Open the setting") { coordinator.askForTrust() }.buttonStyle(FilledButton()) }
            }
            row("Claude", ClaudeRunner.locate() == nil ? "Claude Code isn’t installed on this Mac. WritePeek reaches Claude through it." : coordinator.trial.isEmpty ? "Uses your own Claude Code sign-in. No API key." : coordinator.trial) {
                Button(coordinator.trying ? "Asking…" : coordinator.trial.isEmpty ? "Test" : "Test again") { coordinator.tryClaude() }
                    .buttonStyle(FilledButton(filled: false)).disabled(coordinator.trying || ClaudeRunner.locate() == nil)
            }
            row("What goes to Claude", "Only the text you selected, and only after you press Polish or Rephrase.", line: false) { EmptyView() }
        }
    }

    // MARK: Updates

    private var updateChecks: some View {
        VStack(spacing: 0) {
            row("WritePeek", updates.status) {
                if updates.availableVersion != nil { Button("Get the update") { updates.openReleasePage() }.buttonStyle(FilledButton()) }
                else { Button("Check now") { Task { await updates.checkNow() } }.buttonStyle(FilledButton(filled: false)).disabled(updates.isChecking) }
            }
            row("Check once a day", "Asks GitHub for the latest version number. Nothing about you or your text is sent.") {
                Toggle("Check once a day", isOn: $settings.checksForUpdates).toggleStyle(.switch).labelsHidden()
            }
            row("Installing an update", "You download it from the release page. Then remove WritePeek from the macOS permission list and add it again.", line: false) { EmptyView() }
        }
    }
}

/// Shows the hotkey, and records a new one.
private struct ShortcutField: View {
    @Binding var shortcut: Shortcut
    @Binding var recording: Bool
    @State private var monitor: Any?

    var body: some View {
        HStack(spacing: 8) {
            Text(recording ? "Press keys" : shortcut.label).font(.system(size: 14, weight: .semibold))
                .padding(.horizontal, 10).frame(height: 32).background(RoundedRectangle(cornerRadius: 7).fill(Look.soft))
            Button(recording ? "Cancel" : "Change") { recording ? stop() : start() }.buttonStyle(FilledButton(filled: false))
        }
        .onDisappear(perform: stop)
        .onChange(of: recording) { if !recording { stop() } }
    }

    private func start() {
        recording = true
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            guard recording else { return event }
            if event.keyCode == 53 { stop(); return nil }
            let plain = event.characters(byApplyingModifiers: []) ?? event.charactersIgnoringModifiers
            if let next = Shortcut(keyCode: event.keyCode, flags: event.modifierFlags, characters: plain) { shortcut = next; stop() }
            return nil
        }
    }

    private func stop() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        if recording { recording = false }
    }
}
