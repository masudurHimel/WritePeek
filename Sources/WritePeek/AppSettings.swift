import AppKit
import Carbon.HIToolbox

struct Shortcut: Codable, Equatable {
    var keyCode: UInt32
    var modifiers: UInt // NSEvent.ModifierFlags, device independent
    var key: String

    static let standard = Shortcut(keyCode: UInt32(kVK_ANSI_C), modifiers: NSEvent.ModifierFlags([.command, .shift]).rawValue, key: "C")

    var flags: NSEvent.ModifierFlags { NSEvent.ModifierFlags(rawValue: modifiers) }

    var label: String {
        var parts: [String] = []
        if flags.contains(.control) { parts.append("⌃") }
        if flags.contains(.option) { parts.append("⌥") }
        if flags.contains(.shift) { parts.append("⇧") }
        if flags.contains(.command) { parts.append("⌘") }
        return (parts + [key]).joined(separator: " ")
    }

    var carbonModifiers: UInt32 {
        var value = 0
        if flags.contains(.control) { value |= controlKey }
        if flags.contains(.option) { value |= optionKey }
        if flags.contains(.shift) { value |= shiftKey }
        if flags.contains(.command) { value |= cmdKey }
        return UInt32(value)
    }

    /// At least two modifier keys and a letter or number, so that it can't shadow ordinary typing.
    init?(keyCode: UInt16, flags: NSEvent.ModifierFlags, characters: String?) {
        let kept = flags.intersection([.command, .shift, .option, .control])
        let count = [NSEvent.ModifierFlags.command, .shift, .option, .control].filter(kept.contains).count
        guard count >= 2, let key = characters?.uppercased(), key.count == 1, key.first?.isLetter == true || key.first?.isNumber == true else { return nil }
        self.init(keyCode: UInt32(keyCode), modifiers: kept.rawValue, key: key)
    }

    init(keyCode: UInt32, modifiers: UInt, key: String) {
        self.keyCode = keyCode; self.modifiers = modifiers; self.key = key
    }
}

/// Which apps WritePeek works in: only those the person switched on.
struct AppRules: Codable, Equatable {
    var chosen: [String: Bool] = [:]
    func isOn(_ bundle: String) -> Bool { chosen[bundle] ?? false }
}

@MainActor
final class AppSettings: ObservableObject {
    private let store: UserDefaults
    private var loading = true

    /// Off: the buttons come only with the hotkey.
    @Published var always = false { didSet { save(always, "always") } }
    @Published var showFirst = true { didSet { save(showFirst, "showFirst") } }
    @Published var paused = false { didSet { save(paused, "paused") } }
    @Published var model = ClaudeModel.haiku { didSet { save(model.rawValue, "model") } }
    @Published var shortcut = Shortcut.standard { didSet { save(try? JSONEncoder().encode(shortcut), "shortcut") } }
    @Published var apps = AppRules() { didSet { save(try? JSONEncoder().encode(apps), "apps") } }
    @Published var checksForUpdates = false { didSet { save(checksForUpdates, "checksForUpdates") } }
    var lastUpdateCheck: Date? {
        get { store.object(forKey: "lastUpdateCheck") as? Date }
        set { save(newValue, "lastUpdateCheck") }
    }
    /// nil means the instructions that come with the app.
    @Published var polishRules: String? { didSet { save(polishRules, "polishRules") } }
    @Published var rephraseRules: String? { didSet { save(rephraseRules, "rephraseRules") } }

    init(store: UserDefaults = .standard) {
        self.store = store
        always = store.object(forKey: "always") as? Bool ?? false
        showFirst = store.object(forKey: "showFirst") as? Bool ?? true
        paused = store.bool(forKey: "paused")
        model = store.string(forKey: "model").flatMap(ClaudeModel.init) ?? .haiku
        if let data = store.data(forKey: "shortcut"), let value = try? JSONDecoder().decode(Shortcut.self, from: data) { shortcut = value }
        if let data = store.data(forKey: "apps"), let value = try? JSONDecoder().decode(AppRules.self, from: data) { apps = value }
        checksForUpdates = store.bool(forKey: "checksForUpdates")
        polishRules = store.string(forKey: "polishRules")
        rephraseRules = store.string(forKey: "rephraseRules")
        loading = false
    }

    private func save(_ value: Any?, _ key: String) {
        guard !loading else { return }
        if let value { store.set(value, forKey: key) } else { store.removeObject(forKey: key) }
    }

    /// What the editor shows: exactly what was typed.
    func text(for kind: RewriteKind) -> String { (kind == .polish ? polishRules : rephraseRules) ?? kind.defaultRules }

    /// What Claude gets: an emptied editor means the instructions that come with the app.
    func rules(for kind: RewriteKind) -> String {
        let text = text(for: kind)
        return text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? kind.defaultRules : text
    }

    /// nil goes back to the instructions that come with the app.
    func setRules(_ text: String?, for kind: RewriteKind) {
        let value = text == kind.defaultRules ? nil : text
        if kind == .polish { polishRules = value } else { rephraseRules = value }
    }
}
