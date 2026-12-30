import AppKit
import SwiftUI

extension Color {
    init(light: UInt32, dark: UInt32) {
        self.init(nsColor: NSColor(name: nil) { appearance in
            let hex = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light
            return NSColor(srgbRed: CGFloat(hex >> 16 & 0xFF) / 255, green: CGFloat(hex >> 8 & 0xFF) / 255, blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
        })
    }
}

enum Look {
    static let ink = Color(light: 0x10201E, dark: 0xEDF4F1)
    static let muted = Color(light: 0x4D615D, dark: 0xA3B8B2)
    static let line = Color(light: 0xD5DFDC, dark: 0x2C3B38)
    static let panel = Color(light: 0xFFFFFF, dark: 0x1B2624)
    static let soft = Color(light: 0xEEF3F1, dark: 0x24322F)
    static let accent = Color(light: 0xC63D1F, dark: 0xFF8465)
    static let onAccent = Color(light: 0xFFFFFF, dark: 0x2A0D05)
    static let toggle = Color(light: 0x0C7A64, dark: 0x2A9C83)
    static let good = Color(light: 0x0C6B58, dark: 0x6FD3BB)
}

/// A press works even though the window isn't in front.
private final class FirstClickView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

/// Floats over every app and every desktop without taking the person out of the app they are in.
final class FloatingPanel: NSPanel {
    static let fade = 0.14
    private static let huge = CGSize(width: 4000, height: 4000)

    private unowned let coordinator: Coordinator
    private var target = NSRect.zero // where the frame is going while it is animated
    private var movingUntil = Date.distantPast
    private var showing = 0

    @MainActor
    init(coordinator: Coordinator) {
        self.coordinator = coordinator
        super.init(contentRect: NSRect(x: 0, y: 0, width: 250, height: 50), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        let host = FirstClickView(rootView: FloatingView(coordinator: coordinator))
        host.sizingOptions = [] // the window sets the size, so that it can be animated
        contentView = host
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        level = .popUpMenu
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        isFloatingPanel = true
        hidesOnDeactivate = false
        becomesKeyOnlyIfNeeded = true
        isMovableByWindowBackground = true
        animationBehavior = .none
        isReleasedWhenClosed = false
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
    override func sendEvent(_ event: NSEvent) {
        if event.type == .keyDown, event.keyCode == 53 { return MainActor.assumeIsolated { coordinator.close() } } // Esc
        if event.type == .keyDown, event.isARepeat { return } // a key held down counts once
        super.sendEvent(event)
    }

    /// The app behind still looks active, so ⌘Q and ⌘W here must not quit WritePeek.
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if super.performKeyEquivalent(with: event) { return true }
        guard event.modifierFlags.contains(.command), let key = event.charactersIgnoringModifiers?.lowercased(), ["q", "w", "m", ","].contains(key) else { return false }
        if key == "w" { MainActor.assumeIsolated { coordinator.close() } }
        return true
    }

    private var placedAbove = false
    private(set) var isShown = false

    /// The size of what the window is about to show, without any animation still going on.
    @MainActor
    static func size(_ coordinator: Coordinator) -> CGSize {
        NSHostingController(rootView: FloatingContent(coordinator: coordinator)).sizeThatFits(in: huge)
    }

    @MainActor
    func present(near rect: CGRect?, place: Bool, takeKeys: Bool) {
        showing += 1
        let me = showing
        DispatchQueue.main.async { [self] in
            guard showing == me, coordinator.stage != .hidden, !coordinator.replacing else { return }
            if place {
                let size = Self.size(coordinator)
                let screens = NSScreen.screens.map { (frame: $0.frame, visible: $0.visibleFrame) }
                let origin = Placement.origin(for: size, selection: rect, mouse: NSEvent.mouseLocation, screens: screens)
                move(to: NSRect(origin: origin, size: size), animated: false)
                placedAbove = rect.map { (screens.first?.frame.maxY ?? 0) - $0.minY <= origin.y } ?? false
            } else { resize() }
            if !isVisible { alphaValue = 0 }
            isShown = true
            orderFrontRegardless()
            if takeKeys { makeKey() }
            NSAnimationContext.runAnimationGroup { $0.duration = Self.fade; animator().alphaValue = 1 }
        }
    }

    /// Fades away. With `leave` off it stays there, unseen, and keeps the keyboard until it is ordered out.
    @MainActor
    func dismiss(leave: Bool = true) {
        showing += 1
        isShown = false
        guard isVisible else { return }
        let me = showing
        NSAnimationContext.runAnimationGroup { $0.duration = Self.fade; animator().alphaValue = 0 }
        guard leave else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.fade) { [self] in if showing == me { orderOut(nil) } }
    }

    /// Follows the content, keeping the edge next to the selection where it is.
    @MainActor
    func resize() {
        guard coordinator.stage != .hidden, !coordinator.replacing else { return }
        let now = Date() < movingUntil ? target : frame
        var size = Self.size(coordinator)
        // While an answer is on its way the window only grows. It settles once the answer is complete.
        if coordinator.stage == .working, isShown, size.width == now.width { size.height = max(size.height, now.height) }
        guard size != now.size else { return }
        var next = NSRect(x: now.minX, y: placedAbove ? now.minY : now.maxY - size.height, width: size.width, height: size.height)
        if let area = (screen ?? NSScreen.main)?.visibleFrame {
            next.origin.x = max(area.minX + 4, min(next.minX, area.maxX - size.width - 4))
            next.origin.y = max(area.minY + 4, min(next.minY, area.maxY - size.height - 4))
        }
        move(to: next, animated: isShown)
    }

    @MainActor
    private func move(to next: NSRect, animated: Bool) {
        target = next
        guard animated, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else {
            movingUntil = .distantPast
            // Also ends an animation that is still going.
            NSAnimationContext.runAnimationGroup { $0.duration = 0; animator().setFrame(next, display: true) }
            setFrame(next, display: true)
            return invalidateShadow()
        }
        let seconds = 0.22
        movingUntil = Date().addingTimeInterval(seconds)
        NSAnimationContext.runAnimationGroup {
            $0.duration = seconds
            $0.timingFunction = CAMediaTimingFunction(name: .easeOut)
            animator().setFrame(next, display: true)
        } completionHandler: { [weak self] in MainActor.assumeIsolated { self?.invalidateShadow() } }
    }
}

struct FilledButton: ButtonStyle {
    var filled = true
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 15, weight: .semibold))
            .padding(.horizontal, 14).frame(height: 40)
            .foregroundStyle(filled ? Look.onAccent : Look.ink)
            .background(RoundedRectangle(cornerRadius: 10).fill(filled ? Look.accent : Look.panel))
            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(filled ? .clear : Look.line))
            .opacity(configuration.isPressed ? 0.7 : 1)
            .contentShape(Rectangle())
    }
}

private struct BarButton: ButtonStyle {
    var color = Look.ink
    @State private var over = false
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 15, weight: .semibold))
            .padding(.horizontal, 13).frame(height: 40)
            .foregroundStyle(color)
            .background(RoundedRectangle(cornerRadius: 9).fill(over || configuration.isPressed ? Look.soft : .clear))
            .contentShape(Rectangle())
            .onHover { over = $0 }
    }
}

/// Grey lines where the answer will be.
private struct Waiting: View {
    @Environment(\.accessibilityReduceMotion) private var still
    @State private var dim = false
    var body: some View {
        VStack(alignment: .leading, spacing: 11) {
            ForEach([412.0, 354, 226], id: \.self) { RoundedRectangle(cornerRadius: 7).fill(Look.soft).frame(width: $0, height: 13) }
        }
        .padding(.vertical, 6)
        .opacity(dim ? 0.45 : 1)
        .onAppear { if !still { withAnimation(.easeInOut(duration: 1).repeatForever(autoreverses: true)) { dim = true } } }
        .accessibilityLabel("Waiting for Claude")
    }
}

/// The card. It fills the window, which grows and shrinks around the content.
struct FloatingView: View {
    @ObservedObject var coordinator: Coordinator

    var body: some View {
        FloatingContent(coordinator: coordinator)
            .frame(minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity, alignment: .topLeading)
            .background(Look.panel)
            .clipShape(RoundedRectangle(cornerRadius: 14))
            .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(Look.line))
    }
}

struct FloatingContent: View {
    @ObservedObject var coordinator: Coordinator

    var body: some View {
        ZStack(alignment: .topLeading) {
            switch coordinator.face {
            case .hidden, .buttons: buttons.transition(.opacity)
            case .working, .result: result.transition(.opacity)
            case .notice(let text, let action): notice(text, action).transition(.opacity)
            }
        }
        .fixedSize()
    }

    private var buttons: some View {
        HStack(spacing: 2) {
            button(.polish, key: "p")
            button(.rephrase, key: "r")
        }
        .padding(4)
    }

    private func button(_ kind: RewriteKind, key: KeyEquivalent) -> some View {
        Button { coordinator.rewrite(kind) } label: {
            HStack(spacing: 8) { Image(systemName: kind.symbol).font(.system(size: 14, weight: .semibold)); Text(kind.title) }
        }
        .buttonStyle(BarButton()).keyboardShortcut(key, modifiers: [])
    }

    private func notice(_ text: String, _ action: String?) -> some View {
        HStack(spacing: 4) {
            Text(text).font(.system(size: 15)).foregroundStyle(Look.ink).padding(.leading, 16).padding(.trailing, action == nil ? 12 : 0)
            if let action { Button(action) { coordinator.performNotice() }.buttonStyle(BarButton(color: Look.accent)) }
        }
        .frame(height: 48).padding(.trailing, 4)
    }

    private var working: Bool { coordinator.face == .working }

    private var result: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                if working { ProgressView().controlSize(.small).frame(width: 16, height: 16) }
                else { Image(systemName: coordinator.kind.symbol).font(.system(size: 14, weight: .semibold)).frame(width: 16) }
                Text(working ? (coordinator.output.isEmpty ? "Thinking…" : coordinator.kind.working + "…") : coordinator.output.isEmpty ? coordinator.kind.title : coordinator.kind.done).font(.system(size: 15, weight: .semibold))
                Spacer()
                Button { coordinator.close() } label: { Image(systemName: "xmark").font(.system(size: 13, weight: .semibold)).frame(width: 40, height: 40).contentShape(Rectangle()) }
                    .buttonStyle(.plain).padding(.trailing, -8).accessibilityLabel(working ? "Cancel" : "Close")
            }
            Group {
                if !coordinator.output.isEmpty { answer } else if working { Waiting() }
            }
            .padding(.top, 4).padding(.bottom, working ? 0 : coordinator.output.isEmpty ? 0 : 14)
            if !coordinator.problem.isEmpty {
                Text(coordinator.problem).font(.system(size: coordinator.output.isEmpty ? 17 : 14)).foregroundStyle(coordinator.output.isEmpty ? Look.ink : Look.muted)
                    .fixedSize(horizontal: false, vertical: true).padding(.bottom, 14)
            }
            if !working { actions }
        }
        .foregroundStyle(Look.ink)
        .padding(EdgeInsets(top: 8, leading: 14, bottom: 14, trailing: 14))
        .frame(width: 440, alignment: .leading)
    }

    private static let tallest: CGFloat = 320

    /// Long answers scroll, so that the buttons below stay on screen.
    @ViewBuilder private var answer: some View {
        let shown = coordinator.output.trimmingCharacters(in: .whitespacesAndNewlines)
        let text = Text(shown).font(.system(size: 17)).lineSpacing(4).textSelection(.enabled)
            .frame(maxWidth: .infinity, alignment: .leading).fixedSize(horizontal: false, vertical: true)
        if Self.height(shown) > Self.tallest {
            ScrollView { text.padding(.trailing, 10) }.frame(width: 412, height: Self.tallest).defaultScrollAnchor(working ? .bottom : .top)
        } else { text }
    }

    static func height(_ text: String) -> CGFloat {
        let style = NSMutableParagraphStyle()
        style.lineSpacing = 4
        return (text as NSString).boundingRect(with: NSSize(width: 412, height: CGFloat.greatestFiniteMagnitude), options: [.usesLineFragmentOrigin, .usesFontLeading],
                                               attributes: [.font: NSFont.systemFont(ofSize: 17), .paragraphStyle: style]).height
    }

    @ViewBuilder private var actions: some View {
        let replaces = coordinator.canReplace, answered = !coordinator.output.isEmpty
        HStack(spacing: 6) {
            if replaces { Button("Replace") { coordinator.replace() }.buttonStyle(FilledButton()).keyboardShortcut(.defaultAction) }
            if answered { Button(coordinator.copied ? "Copied" : "Copy") { coordinator.copy() }.buttonStyle(FilledButton(filled: !replaces)) }
            Button("Try again") { coordinator.tryAgain() }.buttonStyle(FilledButton(filled: !answered))
        }
        if coordinator.finished, coordinator.problem.isEmpty, let selection = coordinator.selection, selection.editable != .yes {
            Text(selection.editable == .no ? "This text can’t be edited, so there is no Replace." : "If this text can be edited, Replace pastes over the selection.")
                .font(.system(size: 14)).foregroundStyle(Look.muted).fixedSize(horizontal: false, vertical: true).padding(.top, 10)
        }
    }
}
