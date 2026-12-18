import AppKit

/// The icon in the macOS menu bar (top right of the screen) and its menu.
@MainActor
final class MenuBarController: NSObject {
    private let statusItem: NSStatusItem
    private let onOpenSettings: () -> Void
    private let onTranslateClipboard: () -> Void
    private let onCheckForUpdates: () -> Void
    /// Toggles the hold key; returns true if it is now paused.
    private let onTogglePause: () -> Bool
    private let pauseItem = NSMenuItem(title: "Pause Hold Key", action: #selector(togglePause), keyEquivalent: "")

    init(onOpenSettings: @escaping () -> Void,
         onTranslateClipboard: @escaping () -> Void,
         onCheckForUpdates: @escaping () -> Void,
         onTogglePause: @escaping () -> Bool) {
        self.onOpenSettings = onOpenSettings
        self.onTranslateClipboard = onTranslateClipboard
        self.onCheckForUpdates = onCheckForUpdates
        self.onTogglePause = onTogglePause
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        super.init()

        if let button = statusItem.button {
            // MenuBarIcon is in Assets.xcassets. Template images adapt to light/dark menu bars.
            let image = NSImage(named: "MenuBarIcon")
                ?? NSImage(systemSymbolName: "character.bubble", accessibilityDescription: nil)
            image?.isTemplate = true
            image?.accessibilityDescription = "Deep Context Translator"
            button.image = image
        }

        let menu = NSMenu()
        pauseItem.target = self
        menu.addItem(pauseItem)
        let clipboardItem = NSMenuItem(title: "Translate Clipboard",
                                       action: #selector(translateClipboard),
                                       keyEquivalent: "")
        clipboardItem.target = self
        menu.addItem(clipboardItem)
        menu.addItem(.separator())
        let settingsItem = NSMenuItem(title: "Settings…",
                                      action: #selector(openSettings),
                                      keyEquivalent: ",")
        settingsItem.target = self
        menu.addItem(settingsItem)
        let updatesItem = NSMenuItem(title: "Check for Updates…",
                                     action: #selector(checkForUpdates),
                                     keyEquivalent: "")
        updatesItem.target = self
        menu.addItem(updatesItem)
        menu.addItem(.separator())
        menu.addItem(withTitle: "Quit Deep Context Translator",
                     action: #selector(NSApplication.terminate(_:)),
                     keyEquivalent: "q")
        statusItem.menu = menu
    }

    @objc private func openSettings() {
        onOpenSettings()
    }

    @objc private func togglePause() {
        let paused = onTogglePause()
        pauseItem.title = paused ? "Resume Hold Key" : "Pause Hold Key"
        // A dimmed icon shows at a glance that the hold key is off.
        statusItem.button?.appearsDisabled = paused
    }

    @objc private func checkForUpdates() {
        onCheckForUpdates()
    }

    @objc private func translateClipboard() {
        onTranslateClipboard()
    }
}
