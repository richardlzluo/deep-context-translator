import AppKit

/// A borderless floating panel that does not activate the app when shown,
/// so the app you are reading stays frontmost (like Spotlight).
final class TranslationPanel: NSPanel {
    static func make() -> TranslationPanel {
        let panel = TranslationPanel(contentRect: NSRect(x: 0, y: 0, width: PanelLayout.width, height: 120),
                                     styleMask: [.borderless, .nonactivatingPanel],
                                     backing: .buffered,
                                     defer: false)
        panel.isFloatingPanel = true
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.isMovableByWindowBackground = true
        return panel
    }

    // Borderless windows refuse key status by default; the panel needs it so
    // Esc and text selection work.
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}
