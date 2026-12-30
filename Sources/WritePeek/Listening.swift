import AppKit
import Carbon.HIToolbox

/// One system-wide hotkey.
@MainActor
final class HotKey {
    private var reference: EventHotKeyRef?
    private var handler: EventHandlerRef?
    var onPress: (() -> Void)?

    init() {
        var type = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, _, context in
            guard let context else { return noErr }
            let hotKey = Unmanaged<HotKey>.fromOpaque(context).takeUnretainedValue()
            MainActor.assumeIsolated { hotKey.onPress?() }
            return noErr
        }, 1, &type, Unmanaged.passUnretained(self).toOpaque(), &handler)
    }

    /// False if macOS refuses the keys, usually because another app has them.
    @discardableResult
    func register(_ shortcut: Shortcut) -> Bool {
        unregister()
        let id = EventHotKeyID(signature: 0x5752_504B, id: 1) // "WRPK"
        return RegisterEventHotKey(shortcut.keyCode, shortcut.carbonModifiers, id, GetApplicationEventTarget(), 0, &reference) == noErr
    }

    func unregister() {
        if let reference { UnregisterEventHotKey(reference) }
        reference = nil
    }
}

/// Notices when text may have been selected in another app. It looks only after
/// a mouse press or a selecting key, and never keeps or reads what is typed.
@MainActor
final class SelectionWatcher {
    /// The flag says whether the person just made a selection, by dragging, a double-click or a selecting key.
    var onMaybeSelected: ((NSRunningApplication, Bool) -> Void)?
    /// Something happened that makes buttons on screen stale: typing, scrolling, a press or another app.
    var onStale: (() -> Void)?
    /// Off in hotkey mode, where it only tells when buttons are stale.
    var looks = true
    private var monitors: [Any] = []
    private var observer: NSObjectProtocol?
    private var pending: DispatchWorkItem?
    private var pressedAt = CGPoint.zero

    func start() {
        guard monitors.isEmpty else { return }
        add([.leftMouseDown, .rightMouseDown, .scrollWheel]) { [weak self] event in
            if event.type == .leftMouseDown { self?.pressedAt = NSEvent.mouseLocation }
            self?.stale()
        }
        add([.leftMouseUp]) { [weak self] event in
            guard let self else { return }
            let now = NSEvent.mouseLocation, dragged = hypot(now.x - self.pressedAt.x, now.y - self.pressedAt.y) > 3
            self.lookSoon(made: dragged || event.clickCount > 1 || event.modifierFlags.contains(.shift))
        }
        add([.keyDown]) { [weak self] event in
            self?.stale()
            if Self.selects(event) { self?.lookSoon(made: true) }
        }
        observer = NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.stale() }
        }
    }

    func stop() {
        monitors.forEach(NSEvent.removeMonitor)
        monitors = []
        if let observer { NSWorkspace.shared.notificationCenter.removeObserver(observer) }
        observer = nil
        pending?.cancel()
    }

    private func add(_ mask: NSEvent.EventTypeMask, _ action: @escaping @MainActor (NSEvent) -> Void) {
        if let monitor = NSEvent.addGlobalMonitorForEvents(matching: mask, handler: { event in MainActor.assumeIsolated { action(event) } }) { monitors.append(monitor) }
    }

    /// Shift with a moving key, or Command-A.
    static func selects(_ event: NSEvent) -> Bool {
        let moving: Set<Int> = [kVK_LeftArrow, kVK_RightArrow, kVK_UpArrow, kVK_DownArrow, kVK_Home, kVK_End, kVK_PageUp, kVK_PageDown]
        if moving.contains(Int(event.keyCode)) { return event.modifierFlags.contains(.shift) }
        return event.modifierFlags.contains(.command) && event.charactersIgnoringModifiers?.lowercased() == "a"
    }

    private func stale() {
        pending?.cancel()
        onStale?()
    }

    private func lookSoon(made: Bool) {
        pending?.cancel()
        guard looks else { return }
        let work = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated {
                guard let app = NSWorkspace.shared.frontmostApplication, app.processIdentifier != ProcessInfo.processInfo.processIdentifier else { return }
                self?.onMaybeSelected?(app, made)
            }
        }
        pending = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12, execute: work) // the app needs a moment to update its selection
    }
}
