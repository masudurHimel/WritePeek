import AppKit
import ApplicationServices
import Carbon.HIToolbox
import os

struct Selection: Equatable {
    enum Editable { case yes, maybe, no }

    var pid: pid_t
    var bundle: String
    var appName: String
    var text: String
    /// Where in its field the text sits; nil when the app doesn't say.
    var range: NSRange?
    /// Screen position with the origin at the top left, as Accessibility gives it.
    var rect: CGRect?
    var editable: Editable
    var viaCopy = false
}

enum ReadFailure: Error, Equatable { case nothing, password, tooLong, noAccess, blocked }

enum ReplaceFailure: Error {
    case changed, notInFront, closed, password, keysHeld, noEffect, noAccess, blocked

    func message(_ app: String) -> String {
        switch self {
        case .changed: "The selected text has changed, so nothing was replaced. Copy this instead."
        case .notInFront: "Couldn’t switch back to \(app), so nothing was replaced. Copy this instead."
        case .closed: "\(app) was closed, so nothing was replaced. Copy this instead."
        case .password: "A password field is active, so nothing was replaced. Copy this instead."
        case .keysHeld: "A key was held down, so nothing was replaced. Try Replace again, or copy this."
        case .noEffect: "\(app) didn’t take the new text. Copy this instead."
        case .noAccess: "macOS isn’t letting WritePeek paste. Turn it on in Settings, under Permissions, or copy this."
        case .blocked: "macOS isn’t letting WritePeek into \(app). Allow it in System Settings, or copy this."
        }
    }
}

/// Reads and replaces the selected text of other apps. Call it off the main
/// thread, one call at a time (see `queue`): an app that hangs can hold it up.
enum TextAccess {
    static let queue = DispatchQueue(label: "app.writepeek.text", qos: .userInitiated)
    static let longest = 12_000

    static var isTrusted: Bool { AXIsProcessTrusted() }

    /// Since macOS 27.3 an app can be on the list and still be kept out of some apps. Those answer every question with this error.
    static func isBlocked(_ pid: pid_t) -> Bool {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.6)
        var result: CFTypeRef?
        return AXUIElementCopyAttributeValue(app, kAXFocusedUIElementAttribute as CFString, &result) == .apiDisabled
    }

    static func askForTrust() {
        _ = AXIsProcessTrustedWithOptions([kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary)
    }

    // MARK: Accessibility helpers

    private static func value(_ element: AXUIElement, _ name: String) -> CFTypeRef? {
        var result: CFTypeRef?
        return AXUIElementCopyAttributeValue(element, name as CFString, &result) == .success ? result : nil
    }

    private static func value(_ element: AXUIElement, _ name: String, _ argument: CFTypeRef) -> CFTypeRef? {
        var result: CFTypeRef?
        return AXUIElementCopyParameterizedAttributeValue(element, name as CFString, argument, &result) == .success ? result : nil
    }

    private static func rect(_ value: CFTypeRef?) -> CGRect? {
        guard let value, CFGetTypeID(value) == AXValueGetTypeID() else { return nil }
        var rect = CGRect.zero
        guard AXValueGetValue(value as! AXValue, .cgRect, &rect), rect.width > 0, rect.height > 0 else { return nil }
        return rect
    }

    private static func range(_ value: CFTypeRef?) -> NSRange? {
        guard let value, CFGetTypeID(value) == AXValueGetTypeID() else { return nil }
        var range = CFRange()
        guard AXValueGetValue(value as! AXValue, .cfRange, &range) else { return nil }
        return NSRange(location: range.location, length: range.length)
    }

    private static func settable(_ element: AXUIElement, _ name: String) -> Bool {
        var result = DarwinBoolean(false)
        return AXUIElementIsAttributeSettable(element, name as CFString, &result) == .success && result.boolValue
    }

    static func focusedElement(_ pid: pid_t) -> AXUIElement? {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.6)
        guard let element = value(app, kAXFocusedUIElementAttribute), CFGetTypeID(element) == AXUIElementGetTypeID() else { return nil }
        let focused = element as! AXUIElement
        AXUIElementSetMessagingTimeout(focused, 0.6)
        return focused
    }

    static func wholeText(_ pid: pid_t) -> String? { focusedElement(pid).flatMap { value($0, kAXValueAttribute) as? String } }

    // MARK: Waking apps that keep their text to themselves

    private static var woken: Set<pid_t> = []
    private static let browsers = ["com.google.Chrome", "com.microsoft.edgemac", "com.brave.Browser", "company.thebrowser.", "com.vivaldi.", "com.operasoftware.", "org.chromium."]

    /// Electron apps and Chrome-type browsers describe their text to helpers only after being asked to. True if just asked.
    @discardableResult
    static func wake(_ app: NSRunningApplication) -> Bool {
        let pid = app.processIdentifier
        guard !woken.contains(pid) else { return false }
        let bundle = app.bundleIdentifier ?? ""
        var attribute: String?
        if browsers.contains(where: bundle.hasPrefix) { attribute = "AXEnhancedUserInterface" }
        else if let url = app.bundleURL, FileManager.default.fileExists(atPath: url.path + "/Contents/Frameworks/Electron Framework.framework") { attribute = "AXManualAccessibility" }
        guard let attribute else { woken.insert(pid); return false }
        let element = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(element, 0.6)
        // An app that is still starting doesn't answer; it is asked again the next time.
        let answer = AXUIElementSetAttributeValue(element, attribute as CFString, kCFBooleanTrue)
        if answer == .apiDisabled { return false } // macOS keeps WritePeek out of this app, for now
        if answer != .cannotComplete { woken.insert(pid) }
        return true
    }

    // MARK: Reading

    private static let textRoles: Set<String> = [kAXTextAreaRole, kAXTextFieldRole, kAXComboBoxRole, "AXSearchField"]

    static func read(_ app: NSRunningApplication) -> Result<Selection, ReadFailure> {
        guard isTrusted else { return .failure(.noAccess) }
        guard !IsSecureEventInputEnabled() else { return .failure(.password) }
        var found = Selection(pid: app.processIdentifier, bundle: app.bundleIdentifier ?? "", appName: app.localizedName ?? "this app", text: "", range: nil, rect: nil, editable: .maybe)
        guard let element = focusedElement(app.processIdentifier) else { return .failure(isBlocked(app.processIdentifier) ? .blocked : .nothing) }
        let role = value(element, kAXRoleAttribute) as? String ?? ""
        if value(element, kAXSubroleAttribute) as? String == kAXSecureTextFieldSubrole || role == kAXSecureTextFieldSubrole { return .failure(.password) }

        found.text = value(element, kAXSelectedTextAttribute) as? String ?? ""
        if !found.text.isEmpty, let raw = value(element, kAXSelectedTextRangeAttribute) {
            found.range = range(raw)
            found.rect = rect(value(element, kAXBoundsForRangeParameterizedAttribute, raw))
        }
        if found.text.isEmpty || found.rect == nil, let marker = value(element, "AXSelectedTextMarkerRange") { // Safari, Mail, Chrome pages
            if found.text.isEmpty { found.text = value(element, "AXStringForTextMarkerRange", marker) as? String ?? "" }
            if !found.text.isEmpty { found.rect = rect(value(element, "AXBoundsForTextMarkerRange", marker)) }
        }
        if role.isEmpty { found.editable = .maybe }
        else if settable(element, kAXValueAttribute) { found.editable = .yes }
        else if textRoles.contains(role) { found.editable = settable(element, kAXSelectedTextAttribute) ? .yes : .maybe }
        else { found.editable = .no }
        return check(found)
    }

    private static func check(_ found: Selection) -> Result<Selection, ReadFailure> {
        if found.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return .failure(.nothing) }
        return found.text.utf16.count > longest ? .failure(.tooLong) : .success(found)
    }

    /// For the hotkey: Accessibility first, then a copy that puts the clipboard back.
    static func readOrCopy(_ app: NSRunningApplication) -> Result<Selection, ReadFailure> {
        let first = read(app)
        guard case .failure(.nothing) = first else { return first }
        if wake(app) { // it needs a moment to describe its text for the first time
            var now = first
            if until(0.8, { now = read(app); if case .success = now { return true }; return false }) { return now }
        }
        let text = copySelection(app.processIdentifier)
        return check(Selection(pid: app.processIdentifier, bundle: app.bundleIdentifier ?? "", appName: app.localizedName ?? "this app", text: text, range: nil, rect: nil, editable: .maybe, viaCopy: true))
    }

    // MARK: Clipboard and keys

    private static func snapshot() -> [NSPasteboardItem] {
        (NSPasteboard.general.pasteboardItems ?? []).map { item in
            let copy = NSPasteboardItem()
            for type in item.types { if let data = item.data(forType: type) { copy.setData(data, forType: type) } }
            return copy
        }
    }

    private static func restore(_ items: [NSPasteboardItem]) {
        NSPasteboard.general.clearContents()
        if !items.isEmpty { NSPasteboard.general.writeObjects(items) }
    }

    static func until(_ seconds: Double, _ test: () -> Bool) -> Bool {
        let end = Date().addingTimeInterval(seconds)
        while true {
            if test() { return true }
            if Date() >= end { return false }
            usleep(30_000)
        }
    }

    /// Keys pressed for a hotkey or a button must be up before others are sent, or they would mix.
    static func keysAreUp() -> Bool {
        until(1.5) {
            CGEventSource.flagsState(.combinedSessionState).intersection([.maskCommand, .maskShift, .maskAlternate, .maskControl]).isEmpty
                && ![kVK_Return, kVK_ANSI_KeypadEnter].contains { CGEventSource.keyState(.combinedSessionState, key: CGKeyCode($0)) }
        }
    }

    /// Only ever to one app. macOS 27.3 drops keys sent to the whole system by an app that is allowed in some apps only.
    private static func post(_ key: Int, to pid: pid_t) {
        for down in [true, false] {
            let event = CGEvent(keyboardEventSource: nil, virtualKey: CGKeyCode(key), keyDown: down)
            event?.flags = .maskCommand
            event?.postToPid(pid)
        }
    }

    private static let log = Logger(subsystem: "app.writepeek.WritePeek", category: "text") // says what happened, never the text

    /// Copy or Paste in an app: its own menu item, or the keys if it has none.
    private struct Command {
        let pid: pid_t, name: String, key: Int, item: AXUIElement?

        func send() {
            if let item {
                let answer = AXUIElementPerformAction(item, kAXPressAction as CFString)
                TextAccess.log.notice("\(name, privacy: .public) from the menu: \(answer.rawValue)")
                if answer == .success || answer == .cannotComplete { return } // a slow app may still do it, so never twice
            }
            sendKeys()
        }

        func sendKeys() {
            TextAccess.log.notice("\(name, privacy: .public) with keys")
            TextAccess.post(key, to: pid)
        }
    }

    private static func children(_ element: AXUIElement) -> [AXUIElement] { value(element, kAXChildrenAttribute) as? [AXUIElement] ?? [] }

    private static func command(_ letter: String, usual: Int, in pid: pid_t) -> Command {
        AXUIElementSetMessagingTimeout(AXUIElementCreateSystemWide(), 0.6) // for the menu items too
        var item: AXUIElement?
        if let bar = value(AXUIElementCreateApplication(pid), kAXMenuBarAttribute), CFGetTypeID(bar) == AXUIElementGetTypeID() {
            search: for title in children(bar as! AXUIElement).dropFirst() { // the first is the Apple menu
                for entry in children(title).flatMap(children) {
                    guard (value(entry, kAXMenuItemCmdCharAttribute) as? String)?.lowercased() == letter,
                          value(entry, kAXMenuItemCmdModifiersAttribute) as? Int ?? 0 == 0 else { continue } // 0 is Command alone
                    if value(entry, kAXEnabledAttribute) as? Bool ?? true { item = entry }
                    break search
                }
            }
        }
        return Command(pid: pid, name: letter, key: key(letter, usual: usual), item: item)
    }

    /// The key that gives this letter with Command on the current keyboard layout: Z and V aren't in the same place on all of them.
    private static func key(_ letter: String, usual: Int) -> Int {
        DispatchQueue.main.sync { // the layout can be read on the main thread only
            guard let source = TISCopyCurrentKeyboardLayoutInputSource()?.takeRetainedValue(), let raw = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData) else { return usual }
            let data = Unmanaged<CFData>.fromOpaque(raw).takeUnretainedValue() as Data
            return data.withUnsafeBytes { bytes -> Int in
                guard let layout = bytes.baseAddress?.assumingMemoryBound(to: UCKeyboardLayout.self) else { return usual }
                func gives(_ code: Int) -> Bool {
                    var dead: UInt32 = 0, length = 0, text = [UniChar](repeating: 0, count: 4)
                    let status = UCKeyTranslate(layout, UInt16(code), UInt16(kUCKeyActionDown), UInt32(cmdKey >> 8), UInt32(LMGetKbdType()), OptionBits(kUCKeyTranslateNoDeadKeysMask), &dead, 4, &length, &text)
                    return status == noErr && String(utf16CodeUnits: text, count: length).lowercased() == letter
                }
                return gives(usual) ? usual : (0..<51).first(where: gives) ?? usual
            }
        }
    }

    private static func copySelection(_ pid: pid_t) -> String {
        guard keysAreUp(), !IsSecureEventInputEnabled() else { return "" }
        let copy = command("c", usual: kVK_ANSI_C, in: pid)
        let saved = snapshot(), board = NSPasteboard.general
        defer { restore(saved) }
        board.clearContents()
        let count = board.changeCount
        copy.send()
        if !until(0.6, { board.changeCount != count }) {
            if copy.item != nil { copy.sendKeys() } // copying twice does no harm
            guard until(1.2, { board.changeCount != count }) else { return "" }
        }
        usleep(60_000)
        return board.string(forType: .string) ?? ""
    }

    // MARK: Replacing

    private static func isInFront(_ pid: pid_t) -> Bool { NSWorkspace.shared.frontmostApplication?.processIdentifier == pid }

    private static func bringToFront(_ selection: Selection) -> ReplaceFailure? {
        guard let app = NSRunningApplication(processIdentifier: selection.pid), !app.isTerminated, app.bundleIdentifier ?? "" == selection.bundle else { return .closed }
        if isInFront(selection.pid) { return nil }
        AXUIElementSetAttributeValue(AXUIElementCreateApplication(selection.pid), kAXFrontmostAttribute as CFString, kCFBooleanTrue)
        app.activate()
        return until(2) { isInFront(selection.pid) } ? nil : .notInFront
    }

    /// Hands over the new text when the app asks for it, and remembers that it did.
    private final class Delivery: NSObject, NSPasteboardItemDataProvider {
        private let text: String, lock = NSLock()
        private var taken = false
        var wasTaken: Bool { lock.withLock { taken } }
        init(_ text: String) { self.text = text }

        func pasteboard(_ pasteboard: NSPasteboard?, item: NSPasteboardItem, provideDataForType type: NSPasteboard.PasteboardType) {
            item.setString(text, forType: type)
            lock.withLock { taken = true }
        }
    }

    /// Pastes over the selection, only if it is still the same text in the same place. Gives nil when it worked.
    /// With `comeBack` off it stays out if the person has gone to another app.
    static func replace(_ selection: Selection, with text: String, comeBack: Bool) -> ReplaceFailure? {
        guard isTrusted else { return .noAccess }
        guard comeBack || isInFront(selection.pid) else { return .notInFront }
        if let problem = bringToFront(selection) { return problem }
        guard let app = NSRunningApplication(processIdentifier: selection.pid) else { return .closed }
        guard !isBlocked(selection.pid) else { return .blocked }
        let paste = command("v", usual: kVK_ANSI_V, in: selection.pid)
        // Everything slow comes first. After the checks below, nothing may wait before the paste.
        guard keysAreUp() else { return .keysHeld }
        guard !IsSecureEventInputEnabled() else { return .password }
        let same = { () -> Bool in
            guard case .success(let now) = read(app) else { return false }
            return now.text == selection.text && (selection.range == nil || now.range == selection.range)
        }
        if selection.viaCopy, copySelection(selection.pid) != selection.text { return .changed }

        let saved = snapshot(), board = NSPasteboard.general, delivery = Delivery(text)
        let mine = DispatchQueue.main.sync { () -> Int in // the text is asked for on the main thread
            let item = NSPasteboardItem()
            item.setDataProvider(delivery, forTypes: [.string])
            item.setData(Data(), forType: NSPasteboard.PasteboardType("org.nspasteboard.TransientType")) // clipboard managers skip it
            board.clearContents()
            board.writeObjects([item])
            return board.changeCount
        }
        func putBack() { if board.changeCount == mine { restore(saved) } } // leave it if something newer was copied
        func stop(_ failure: ReplaceFailure) -> ReplaceFailure { putBack(); return failure }

        if !selection.viaCopy, !until(0.8, same) { return stop(.changed) }
        guard isInFront(selection.pid) else { return stop(.notInFront) }
        guard !IsSecureEventInputEnabled() else { return stop(.password) }
        guard CGEventSource.flagsState(.combinedSessionState).intersection([.maskCommand, .maskShift, .maskAlternate, .maskControl]).isEmpty else { return stop(.keysHeld) }
        paste.send()

        // A slow app may read the clipboard late, so the old contents wait until it has.
        _ = until(3) { delivery.wasTaken }
        usleep(400_000)
        let changed = selection.viaCopy || until(1.5) { !same() }
        putBack()
        log.notice("paste: taken \(delivery.wasTaken), changed \(changed)")
        if !changed || !delivery.wasTaken { return .noEffect }
        if selection.viaCopy, isInFront(selection.pid), copySelection(selection.pid) == selection.text { return .noEffect }
        return nil
    }

}

/// Where a window of the given size goes: just below the selection, or above it if there is no room.
enum Placement {
    /// `rect` has a top-left origin. `screens` and the result use AppKit's bottom-left origin.
    static func origin(for size: CGSize, selection rect: CGRect?, mouse: CGPoint, screens: [(frame: CGRect, visible: CGRect)]) -> CGPoint {
        let top = screens.first?.frame.maxY ?? 0 // the first screen holds the origin of both systems
        var anchor = CGRect(x: mouse.x - 24, y: mouse.y - 10, width: 1, height: 24)
        if let rect, rect.height < 420 {
            let flipped = CGRect(x: rect.minX, y: top - rect.maxY, width: rect.width, height: rect.height)
            if screens.contains(where: { $0.frame.contains(CGPoint(x: flipped.minX + 1, y: flipped.minY + 1)) }) { anchor = flipped }
        }
        let area = (screens.first { $0.frame.contains(CGPoint(x: anchor.minX + 1, y: anchor.midY)) } ?? screens.first { $0.frame.contains(mouse) } ?? screens.first)?.visible
            ?? CGRect(x: 0, y: 0, width: 1280, height: 800)
        let gap: CGFloat = 8
        var y = anchor.minY - gap - size.height
        if y < area.minY { y = min(anchor.maxY + gap, area.maxY - size.height) }
        return CGPoint(x: max(area.minX + 4, min(anchor.minX, area.maxX - size.width - 4)), y: max(area.minY, y))
    }
}
