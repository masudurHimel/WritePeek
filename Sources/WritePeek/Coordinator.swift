import AppKit
import Combine
import SwiftUI

/// What the floating window shows.
enum Stage: Equatable {
    case hidden, buttons, working, result
    case notice(String, action: String?)
}

/// Ties it together: a selection brings the buttons, a button brings a result,
/// and the result can replace the selection.
@MainActor
final class Coordinator: ObservableObject {
    let settings: AppSettings
    private let watcher = SelectionWatcher()
    private let hotKey = HotKey()
    private let claude = ClaudeRunner()
    private let tester = ClaudeRunner() // the test in Settings never gets in the way of a rewrite
    private lazy var panel = FloatingPanel(coordinator: self)
    private var bag: Set<AnyCancellable> = []

    @Published private(set) var stage = Stage.hidden { didSet { if stage != .hidden { face = stage } } }
    @Published private(set) var face = Stage.buttons // what is drawn: stays while the window fades away
    static let ease = Animation.easeOut(duration: 0.22)
    @Published private(set) var kind = RewriteKind.polish
    @Published private(set) var output = ""
    @Published private(set) var problem = ""
    @Published private(set) var finished = false
    @Published private(set) var replacing = false
    @Published private(set) var copied = false
    @Published private(set) var trusted = TextAccess.isTrusted
    @Published private(set) var blocked: Set<String> = [] // apps macOS keeps WritePeek out of
    @Published private(set) var shortcutTaken = false
    @Published var recording = false { didSet { listen() } }

    private(set) var selection: Selection?
    private var closedOn: Selection? // the same selection isn't offered again after it was closed
    private var tries: [String] = []
    private var turn = 0
    private var glance = 0 // changes with every sign that a selection being read may be gone
    private var byHotKey = false
    private var noticeAction: (() -> Void)?
    private var hideTimer: Timer?
    private var trustTimer: Timer?
    var openSettings: ((SettingsTab?) -> Void)?

    init(settings: AppSettings) {
        self.settings = settings
        watcher.onMaybeSelected = { [weak self] app, made in
            if made { self?.closedOn = nil }
            self?.look(at: app)
        }
        watcher.onStale = { [weak self] in
            guard let self else { return }
            self.glance += 1
            if self.stage == .buttons { self.hide() }
        }
        hotKey.onPress = { [weak self] in self?.hotKeyPressed() }
        settings.objectWillChange.receive(on: DispatchQueue.main).sink { [weak self] in self?.listen() }.store(in: &bag)
        NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didActivateApplicationNotification)
            .compactMap { $0.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication }
            .sink { [weak self] in self?.prepare($0) }.store(in: &bag)
        listen()
        checkTrust()
    }

    // MARK: Listening

    private var heard: (Shortcut, Bool)?

    private func listen() {
        if stage == .buttons, let selection, settings.paused || !trusted || !settings.apps.isOn(selection.bundle) || !settings.always && !byHotKey { hide() }
        watch()
        let wanted = (settings.shortcut, !recording)
        if let heard, heard == wanted { return }
        heard = wanted
        if recording { hotKey.unregister() } else { shortcutTaken = !hotKey.register(settings.shortcut) }
    }

    /// In hotkey mode it runs only while the buttons are up, to take them away.
    private func watch() {
        watcher.looks = settings.always
        if trusted, !settings.paused, settings.always || stage == .buttons { watcher.start() } else { watcher.stop() }
    }

    /// macOS doesn't tell when the person turns Accessibility on or off, so look now and then.
    private func checkTrust() {
        let now = TextAccess.isTrusted
        if now != trusted { trusted = now; listen() }
        trustTimer?.invalidate()
        trustTimer = Timer.scheduledTimer(withTimeInterval: now ? 30 : 1.5, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.checkTrust() }
        }
    }

    func askForTrust() {
        TextAccess.askForTrust()
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") { NSWorkspace.shared.open(url) }
        checkTrust()
    }

    private func remember(_ answer: Result<Selection, ReadFailure>, _ bundle: String) {
        if case .failure(.blocked) = answer { blocked.insert(bundle) } else { blocked.remove(bundle) }
    }

    /// Asks Electron apps and browsers early to describe their text, so that the first selection already works.
    private func prepare(_ app: NSRunningApplication) {
        guard trusted, !settings.paused, settings.apps.isOn(app.bundleIdentifier ?? "") else { return }
        TextAccess.queue.async { TextAccess.wake(app) }
    }

    // MARK: A selection

    private func look(at app: NSRunningApplication, again: Int = 2) {
        guard settings.always, !settings.paused, settings.apps.isOn(app.bundleIdentifier ?? ""), !replacing, stage != .working, stage != .result else { return }
        let me = glance
        TextAccess.queue.async { [weak self] in
            let woke = TextAccess.wake(app)
            let answer = TextAccess.read(app)
            DispatchQueue.main.async {
                self?.remember(answer, app.bundleIdentifier ?? "")
                guard let self, self.glance == me, self.stage != .working, self.stage != .result, !self.replacing else { return }
                guard case .success(let found) = answer, found.text.filter(\.isLetter).count > 1 else {
                    if case .failure(.nothing) = answer { self.closedOn = nil }
                    if woke, again > 0 { DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { if self.glance == me { self.look(at: app, again: again - 1) } } }
                    return
                }
                if let closed = self.closedOn, closed.text == found.text, closed.range == found.range, closed.pid == found.pid { return }
                self.offer(found, hotKey: false)
            }
        }
    }

    private func hotKeyPressed() {
        guard !replacing else { return }
        if stage == .buttons || stage == .working { return panel.makeKey() } // P, R and Esc now work
        let leaving = stage != .hidden
        if leaving { hide() } // an earlier result or notice makes way for the new selection
        if settings.paused { return notice("WritePeek is paused", action: "Resume") { [weak self] in self?.settings.paused = false; self?.close() } }
        guard TextAccess.isTrusted else { openSettings?(.permissions); return }
        guard let app = NSWorkspace.shared.frontmostApplication, app.processIdentifier != ProcessInfo.processInfo.processIdentifier else { return }
        let bundle = app.bundleIdentifier ?? "", name = app.localizedName ?? "this app"
        guard settings.apps.isOn(bundle) else {
            return notice("WritePeek is off in \(name)", action: "Turn on", seconds: 8) { [weak self] in self?.settings.apps.chosen[bundle] = true; self?.hotKeyPressed() }
        }
        turn += 1
        let me = turn
        TextAccess.queue.asyncAfter(deadline: .now() + (leaving ? FloatingPanel.fade + 0.04 : 0)) { [weak self] in
            let answer = TextAccess.readOrCopy(app)
            DispatchQueue.main.async {
                self?.remember(answer, bundle)
                guard let self, self.turn == me else { return }
                switch answer {
                case .success(let found): self.offer(found, hotKey: true)
                case .failure(.nothing): self.notice("Select some text first")
                case .failure(.password): self.notice("A password field is active, so nothing was read")
                case .failure(.tooLong): self.notice("That’s too long. Select up to about 2,000 words")
                case .failure(.noAccess): self.openSettings?(.permissions)
                case .failure(.blocked): self.notice("macOS isn’t letting WritePeek into \(name)", action: "Allow", seconds: 8) { [weak self] in self?.close(); self?.askForTrust() }
                }
            }
        }
    }

    private func offer(_ found: Selection, hotKey: Bool) {
        guard NSWorkspace.shared.frontmostApplication?.processIdentifier == found.pid else { return }
        turn += 1
        byHotKey = hotKey
        selection = found
        closedOn = nil
        tries = []
        output = ""; problem = ""; finished = false; copied = false
        claude.warmUp(settings.model)
        show(.buttons, takeKeys: hotKey)
    }

    // MARK: The floating window

    private func show(_ next: Stage, takeKeys: Bool = false) {
        hideTimer?.invalidate()
        let fresh = stage == .hidden || next == .buttons
        withAnimation(panel.isShown ? Self.ease : nil) { stage = next }
        watch()
        panel.present(near: selection?.rect, place: fresh, takeKeys: takeKeys)
    }

    private func hide() {
        hideTimer?.invalidate()
        turn += 1
        stage = .hidden
        watch()
        panel.dismiss()
    }

    func close() {
        claude.cancel()
        closedOn = selection
        hide()
    }

    private func notice(_ text: String, action: String? = nil, seconds: Double = 5, _ perform: (() -> Void)? = nil) {
        noticeAction = perform
        if stage == .hidden { selection = nil }
        show(.notice(text, action: action))
        say(text)
        hideTimer = Timer.scheduledTimer(withTimeInterval: seconds, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.close() }
        }
    }

    func performNotice() { noticeAction?() }

    /// For VoiceOver, as the floating window doesn't take over.
    private func say(_ text: String) {
        NSAccessibility.post(element: panel, notification: .announcementRequested, userInfo: [.announcement: text, .priority: NSAccessibilityPriorityLevel.high.rawValue])
    }

    // MARK: Rewriting

    func rewrite(_ next: RewriteKind) {
        guard let selection, !replacing else { return }
        turn += 1
        let me = turn
        if next != kind { tries = [] }
        withAnimation(Self.ease) { kind = next; output = ""; problem = ""; finished = false; copied = false }
        show(.working, takeKeys: true)
        let earlier = Array(tries.suffix(3)), tag = Prompt.freshTag(avoiding: ([selection.text] + earlier).joined())
        let message = Prompt.message(kind: next, rules: settings.rules(for: next), text: selection.text, earlier: earlier, tag: tag)
        claude.rewrite(message: message, model: settings.model, onText: { [weak self] text in
            guard let self, self.turn == me else { return }
            withAnimation(self.output.isEmpty ? Self.ease : nil) { self.output = text }
            self.panel.resize()
        }, onEnd: { [weak self] result in
            guard let self, self.turn == me else { return }
            switch result {
            case .success(let answer):
                self.output = Prompt.tidy(answer, original: selection.text, tag: tag)
                if self.output.isEmpty { self.problem = RewriteError.empty.message; break }
                self.tries.append(self.output)
                if self.output == selection.text { self.problem = "Nothing to change. It already reads well." } else { self.finished = true }
            case .failure(let error):
                self.output = ""
                self.problem = error.message
            }
            self.show(.result)
            self.say(self.problem.isEmpty ? "\(next.done): \(self.output)" : self.problem)
            // Only while the person is still in that app: never pull them back from another one.
            if self.finished, !self.settings.showFirst, selection.editable == .yes, NSWorkspace.shared.frontmostApplication?.processIdentifier == selection.pid { self.replace(byItself: true) }
        })
    }

    func tryAgain() { rewrite(kind) }

    var canReplace: Bool { finished && selection?.editable != .no }

    func replace(byItself: Bool = false) {
        guard canReplace, !replacing, let selection else { return }
        replacing = true
        problem = ""
        let me = turn, text = output
        panel.dismiss(leave: false)
        TextAccess.queue.asyncAfter(deadline: .now() + FloatingPanel.fade) { [panel, weak self] in
            _ = TextAccess.keysAreUp() // while Return is still down, it must not reach the app
            let goOn = DispatchQueue.main.sync { () -> Bool in
                guard let self else { return false }
                guard self.turn == me else { self.replacing = false; return false } // closed in the meantime
                panel.orderOut(nil) // gives the keyboard back to the app
                return true
            }
            guard goOn else { return }
            usleep(80_000)
            let answer = TextAccess.replace(selection, with: text, comeBack: !byItself)
            DispatchQueue.main.async {
                guard let self else { return }
                self.replacing = false
                guard self.turn == me else { return }
                guard let failure = answer else {
                    self.close()
                    return self.say("Text replaced")
                }
                if case .notInFront = failure, byItself {} else { self.problem = failure.message(selection.appName) }
                self.show(.result)
            }
        }
    }

    func copy() {
        NSPasteboard.general.clearContents()
        copied = NSPasteboard.general.setString(output, forType: .string)
        guard copied else { return }
        let me = turn
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak self] in // long enough to read "Copied"
            if let self, self.turn == me, self.stage == .result, !self.replacing { self.close() }
        }
    }

    // MARK: Settings’ own test

    @Published private(set) var trial = ""
    @Published private(set) var trying = false

    func tryClaude() {
        trying = true
        trial = ""
        let text = "i am checking if the app are working good on my mac", began = Date(), tag = Prompt.freshTag(avoiding: text)
        tester.rewrite(message: Prompt.message(kind: .polish, rules: settings.rules(for: .polish), text: text, earlier: [], tag: tag), model: settings.model, onText: { _ in }, onEnd: { [weak self] result in
            guard let self else { return }
            self.trying = false
            switch result {
            case .success(let answer): self.trial = "“\(Prompt.tidy(answer, original: text, tag: tag))” in \(String(format: "%.1f", Date().timeIntervalSince(began))) seconds"
            case .failure(let error): self.trial = error.message
            }
        })
    }

    /// Where the floating window is, for the self-test's real clicks.
    var panelFrame: CGRect { panel.frame }

    /// Puts sample content on screen, for `--pictures`.
    func pose(_ stage: Stage, kind: RewriteKind = .polish, output: String = "", problem: String = "", finished: Bool = false, selection: Selection? = nil, trusted: Bool = true) {
        trustTimer?.invalidate()
        self.stage = stage; self.kind = kind; self.output = output; self.problem = problem
        self.finished = finished; self.selection = selection; self.trusted = trusted
    }

    func shutDown() {
        tester.cancel()
        claude.cancel()
        claude.coolDown()
        watcher.stop()
        hotKey.unregister()
    }
}
