import AppKit
import SwiftUI

/// Hosts SettingsView in a normal window. It is created once and reused.
/// The settings form is taller than many screens, so the window fits the screen it
/// opens on, can be resized vertically, and the form scrolls.
@MainActor
final class SettingsWindowController: NSWindowController {
    private static let width: CGFloat = 480
    private static let preferredHeight: CGFloat = 760
    private static let minHeight: CGFloat = 320
    /// Room left above and below the window.
    private static let screenMargin: CGFloat = 40

    convenience init(settings: SettingsStore, updater: Updater) {
        let hosting = NSHostingController(rootView: SettingsView(settings: settings, updater: updater))
        // Don't let SwiftUI size the window to the whole form: it can be taller than the screen.
        hosting.sizingOptions = []

        let window = NSWindow(contentViewController: hosting)
        window.title = "Deep Context Translator Settings"
        window.styleMask = [.titled, .closable, .resizable]
        window.isReleasedWhenClosed = false
        window.contentMinSize = NSSize(width: Self.width, height: Self.minHeight)
        window.contentMaxSize = NSSize(width: Self.width, height: .greatestFiniteMagnitude)
        window.setContentSize(NSSize(width: Self.width, height: Self.preferredHeight))
        self.init(window: window)
    }

    func show() {
        if let window, !window.isVisible {
            fit(window)
            window.center()
        }
        NSApp.activate()
        showWindow(nil)
        window?.makeKeyAndOrderFront(nil)
    }

    /// Shrinks the window to fit the screen's usable height (below the menu bar, above the Dock).
    /// A height the user picked by resizing is kept while it fits.
    private func fit(_ window: NSWindow) {
        guard let screen = window.screen ?? NSScreen.main else { return }
        let available = screen.visibleFrame.height - 2 * Self.screenMargin - window.frame.height
            + window.contentLayoutRect.height
        let current = window.contentLayoutRect.height
        let height = max(Self.minHeight, min(current, available))
        window.setContentSize(NSSize(width: Self.width, height: height))
    }
}
