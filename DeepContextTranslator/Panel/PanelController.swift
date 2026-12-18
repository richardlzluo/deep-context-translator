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

    init() {
        let model = PanelModel()
        self.model = model
        hostingView = NSHostingView(rootView: PanelView(model: model))
        // The controller sets the window size itself, from model.contentHeight.
        hostingView.sizingOptions = []
        panel.contentView = hostingView

        model.onClose = { [weak self] in self?.close() }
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
    func show(original: String, isFromOCR: Bool, ocrEngine: String? = nil, near point: NSPoint, showExplanation: Bool) {
        model.original = original
        model.isFromOCR = isFromOCR
        model.ocrEngine = ocrEngine
        model.state = .loading
        model.isStreaming = false
        model.speaker.stop()
        model.showExplanation = showExplanation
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

    // MARK: - Layout

    /// Animated while the panel is on screen, so it grows smoothly as the answer streams in.
    private func layout(contentHeight: CGFloat, animated: Bool = true) {
        let width = PanelLayout.width
        let height = PanelLayout.height(for: contentHeight)
        let screen = NSScreen.screens.first { NSMouseInRect(anchor, $0.frame, false) } ?? NSScreen.main
        guard let visible = screen?.visibleFrame else { return }
        let margin: CGFloat = 8
        let offset: CGFloat = 12

        // Prefer below-right of the anchor; flip left/up when there is no room.
        var x = anchor.x + offset
        if x + width > visible.maxX - margin { x = anchor.x - width - offset }
        x = max(visible.minX + margin, min(x, visible.maxX - width - margin))

        var top = anchor.y - offset
        if top - height < visible.minY + margin {
            top = min(anchor.y + offset + height, visible.maxY - margin)
        }

        let frame = NSRect(x: x, y: top - height, width: width, height: height)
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
        if let m = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown], handler: { [weak self] _ in
            MainActor.assumeIsolated { self?.close() }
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
