import AppKit

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let settings = SettingsStore()
    private lazy var updater = Updater(settings: settings)
    private var menuBar: MenuBarController?
    private var settingsWindow: SettingsWindowController?
    private var coordinator: LookupCoordinator?
    private var servicesProvider: ServicesProvider?
    private lazy var acquirer = TextAcquirer(settings: settings)
    private var holdKeyMonitor: HoldKeyMonitor?
    /// The lookup started by the hold key, so a new press replaces a slow one.
    private var holdKeyTask: Task<Void, Never>?

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Menu bar only: no Dock icon and not in the app switcher (also set by LSUIElement in project.yml).
        // Settings opens from the menu bar icon's menu.
        NSApp.setActivationPolicy(.accessory)
        NSApp.mainMenu = MainMenu.build(appDelegate: self)

        let coordinator = LookupCoordinator(settings: settings, openSettings: { [weak self] in
            self?.showSettings()
        })
        self.coordinator = coordinator

        // Hold key: hold Left ⌥ (configurable) to translate the word under the pointer, or the selection.
        let monitor = HoldKeyMonitor(
            holdKey: { [settings] in settings.holdKey },
            holdTime: { [settings] in settings.holdTime }
        )
        monitor.onTrigger = { [weak self] in self?.lookUpFromHoldKey() }
        monitor.start()
        holdKeyMonitor = monitor

        menuBar = MenuBarController(
            onOpenSettings: { [weak self] in self?.showSettings() },
            onTranslateClipboard: { [weak self] in self?.translateClipboard() },
            onCheckForUpdates: { [weak self] in self?.updater.checkForUpdates(userInitiated: true) },
            onTogglePause: { [weak monitor] in
                guard let monitor else { return false }
                monitor.isPaused.toggle()
                return monitor.isPaused
            }
        )

        // Services menu → "Deep Context Translate".
        // The surrounding text is read from the source app first (M2), then translated.
        let provider = ServicesProvider { [weak self, weak coordinator] text in
            guard let self else { return }
            Task { @MainActor in
                let target = await self.acquirer.target(forServicesText: text)
                coordinator?.lookUp(target)
            }
        }
        servicesProvider = provider
        NSApp.servicesProvider = provider
        NSUpdateDynamicServices()

        // New releases on GitHub: checked once a day if allowed in Settings.
        updater.start()

        // First launch (or the key was removed): go straight to Settings.
        if !settings.hasAPIKey {
            showSettings()
        }
    }

    // Opening the app again (e.g. double-clicking it in Finder) while it's running shows Settings.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag { showSettings() }
        return true
    }

    // Closing Settings must not quit the app; it lives in the menu bar.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    @objc func showSettings() {
        if settingsWindow == nil {
            settingsWindow = SettingsWindowController(settings: settings, updater: updater)
        }
        settingsWindow?.show()
    }

    private func lookUpFromHoldKey() {
        holdKeyTask?.cancel()
        holdKeyTask = Task { [weak self] in
            guard let self, let target = await self.acquirer.targetForHoldKey() else { return }
            guard !Task.isCancelled else { return }
            self.coordinator?.lookUp(target)
        }
    }

    /// Menu bar → Translate Clipboard. Handy for testing without the Services menu.
    private func translateClipboard() {
        let text = NSPasteboard.general.string(forType: .string)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !text.isEmpty else {
            NSSound.beep()
            return
        }
        coordinator?.lookUp(TextTarget(text: text, source: .clipboard))
    }
}
