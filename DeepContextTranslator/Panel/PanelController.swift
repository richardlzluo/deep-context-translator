import AppKit
import Combine
import SwiftUI

/// Shows, positions, resizes and dismisses the translation panel.
@MainActor
final class PanelController {
    let model: PanelModel
    /// Called whenever the panel closes (Esc, click outside, close button).
    var onClose: () -> Void = {}

    private let panel = TranslationPanel.make()
    private let hostingView: NSHostingView<PanelView>
    private var anchor: NSPoint = .zero
    private var monitors: [Any] = []
    private var heightObserver: AnyCancellable?
    /// Once the chat has opened, the panel stays where it is instead of following the anchor,
    /// so the translation doesn't move when the drawer opens or closes.
    private var keepsPosition = false
    /// The size the learner dragged the panel to with the chat open. Kept until the app quits.
    private var chatSize: NSSize?
    private var resizeObserver: NSObjectProtocol?
    /// The smallest the panel can be dragged to with the chat open.
    private static let minChatHeight: CGFloat = 320

    init() {
        let model = PanelModel()
        self.model = model
        hostingView = NSHostingView(rootView: PanelView(model: model))
        // The controller sets the window size itself, from model.contentHeight.
        hostingView.sizingOptions = []
        panel.contentView = hostingView

        model.onClose = { [weak self] in self?.close() }
        model.onToggleChat = { [weak self] in self?.toggleChat() }
        // The learner resized the panel (it's resizable only with the chat open): keep that size.
        resizeObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.didEndLiveResizeNotification, object: panel, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.model.isChatOpen else { return }
                self.chatSize = self.panel.frame.size
                self.keepsPosition = true
                Log.translation.debug("Panel resized to \(Int(self.panel.frame.width))×\(Int(self.panel.frame.height)) with the chat open")
            }
        }
        heightObserver = model.$contentHeight
            .removeDuplicates()
            // Resize after SwiftUI finishes its update, not in the middle of it.
            .receive(on: DispatchQueue.main)
            // Use the latest height, not the queued one, so a stale value can't resize the panel.
            .sink { [weak self] _ in
                guard let self else { return }
                self.layout(contentHeight: self.model.contentHeight)
            }
    }

    var isVisible: Bool { panel.isVisible }

    /// Shows the panel in its loading state next to `point` (screen coordinates, origin bottom-left).
    /// `openChat`: open the chat drawer at once (the "Open the follow-up chat automatically" setting).
    func show(original: String, isFromOCR: Bool, ocrEngine: String? = nil, near point: NSPoint, showExplanation: Bool,
              openChat: Bool = false) {
        model.original = original
        model.isFromOCR = isFromOCR
        model.ocrEngine = ocrEngine
        model.state = .loading
        model.isStreaming = false
        model.speaker.stop()
        model.showExplanation = showExplanation
        model.resetChat()
        model.isChatOpen = openChat
        if openChat { model.chatFocusRequest += 1 }
        keepsPosition = false
        anchor = point
        // Start small: forget the last answer's height and let SwiftUI measure the loading
        // state now, before the panel is on screen, so it opens at its own size and then grows.
        model.contentHeight = 0
        hostingView.layoutSubtreeIfNeeded()
        layout(contentHeight: model.contentHeight, animated: false)
        // Key (so Esc works) but the app is not activated: the source app stays frontmost.
        panel.makeKeyAndOrderFront(nil)
        installMonitors()
    }

    func close() {
        guard panel.isVisible else { return }
        panel.orderOut(nil)
        model.speaker.stop()
        removeMonitors()
        onClose()
    }

    // MARK: - Chat drawer

    private func toggleChat() {
        // Remember where the translation is before the window changes width.
        keepsPosition = true
        model.isChatOpen.toggle()
        if model.isChatOpen {
            model.chatFocusRequest += 1
            // Typing needs the panel key; clicking the button may not have made it so.
            panel.makeKey()
        }
        layout(contentHeight: model.contentHeight, animated: false)
    }

    /// Closes a drawer the learner hasn't used, e.g. one opened automatically for a lookup that failed.
    func closeChatIfUnused() {
        guard model.isChatOpen, model.chatMessages.isEmpty else { return }
        model.isChatOpen = false
        layout(contentHeight: model.contentHeight, animated: false)
    }

    /// The window's top-left corner as it is now. The translation column is always on the left.
    private var topLeft: NSPoint {
        NSPoint(x: panel.frame.minX, y: panel.frame.maxY)
    }

    // MARK: - Layout

    /// Animated while the panel is on screen, so it grows smoothly as the answer streams in.
    private func layout(contentHeight: CGFloat, animated: Bool = true) {
        // Don't fight the learner's drag; the size is read when it ends.
        guard !panel.inLiveResize else { return }
        updateResizability()
        let width = PanelLayout.width
        let height = PanelLayout.height(for: contentHeight)
        let screen = NSScreen.screens.first { NSMouseInRect(anchor, $0.frame, false) } ?? NSScreen.main
        guard let visible = screen?.visibleFrame else { return }
        let margin: CGFloat = 8
        let offset: CGFloat = 12

        // Where the window goes: below-right of the anchor, flipped left or up where there's no
        // room; or, once the learner has used the chat, wherever it is now.
        func topLeft(width: CGFloat, height: CGFloat) -> NSPoint {
            if keepsPosition { return self.topLeft }
            var x = anchor.x + offset
            if x + width > visible.maxX - margin { x = anchor.x - width - offset }
            var top = anchor.y - offset
            if top - height < visible.minY + margin {
                top = min(anchor.y + offset + height, visible.maxY - margin)
            }
            return NSPoint(x: x, y: top)
        }

        if model.isChatOpen {
            // Full height, so the conversation has room. The drawer is always on the right; where
            // there's no room for it, the whole panel moves left.
            // The size the learner last dragged it to, else the smallest that fits the drawer.
            let total = min(max(width + PanelLayout.chatWidth, chatSize?.width ?? 0), visible.width - 2 * margin)
            let height = min(max(Self.minChatHeight, chatSize?.height ?? PanelLayout.maxHeight),
                             visible.height - 2 * margin)
            let corner = topLeft(width: total, height: height)
            let x = max(visible.minX + margin, min(corner.x, visible.maxX - total - margin))
            var top = min(corner.y, visible.maxY - margin)
            if top - height < visible.minY + margin { top = visible.minY + margin + height }
            setFrame(NSRect(x: x, y: top - height, width: total, height: height), animated: false)
            return
        }

        let corner = topLeft(width: width, height: height)
        let x = max(visible.minX + margin, min(corner.x, visible.maxX - width - margin))
        var top = corner.y
        if keepsPosition, top - height < visible.minY + margin { top = visible.minY + margin + height }
        setFrame(NSRect(x: x, y: top - height, width: width, height: height), animated: animated)
    }

    /// With the chat open the panel can be resized from its edges (the drawer takes the extra
    /// width); without it, the size follows the answer.
    private func updateResizability() {
        if model.isChatOpen {
            panel.styleMask.insert(.resizable)
            panel.minSize = NSSize(width: PanelLayout.width + PanelLayout.chatWidth, height: Self.minChatHeight)
            panel.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        } else {
            panel.styleMask.remove(.resizable)
        }
    }

    private func setFrame(_ frame: NSRect, animated: Bool) {
        guard frame != panel.frame else { return }
        if animated, panel.isVisible, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            // A new height mid-animation starts from where the window is now, so it never jumps.
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.18
                context.timingFunction = CAMediaTimingFunction(name: .easeOut)
                context.allowsImplicitAnimation = true
                panel.animator().setFrame(frame, display: true)
            } completionHandler: { [weak self] in
                MainActor.assumeIsolated { self?.panel.invalidateShadow() }
            }
        } else {
            panel.setFrame(frame, display: true)
            panel.invalidateShadow()
        }
    }

    // MARK: - Dismissal

    private func installMonitors() {
        removeMonitors()

        // Esc while the panel is key.
        if let m = NSEvent.addLocalMonitorForEvents(matching: .keyDown, handler: { [weak self] event in
            guard event.keyCode == 53 else { return event } // 53 = Esc
            MainActor.assumeIsolated { self?.close() }
            return nil
        }) { monitors.append(m) }

        // Clicks in this app's other windows (e.g. Settings).
        if let m = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown], handler: { [weak self] event in
            MainActor.assumeIsolated {
                if let self, event.window !== self.panel { self.close() }
            }
            return event
        }) { monitors.append(m) }

        // Clicks in other apps. (Global monitors never see clicks inside our own panel.)
        // Not once the learner is chatting: they may click the page to reread it. Esc or ✕ still close.
        if let m = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown], handler: { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, !self.model.isChatInUse else { return }
                self.close()
            }
        }) { monitors.append(m) }

        // Esc in other apps. Only delivered once Accessibility access is granted.
        if let m = NSEvent.addGlobalMonitorForEvents(matching: .keyDown, handler: { [weak self] event in
            guard event.keyCode == 53 else { return }
            MainActor.assumeIsolated { self?.close() }
        }) { monitors.append(m) }
    }

    private func removeMonitors() {
        monitors.forEach(NSEvent.removeMonitor)
        monitors.removeAll()
    }
}
