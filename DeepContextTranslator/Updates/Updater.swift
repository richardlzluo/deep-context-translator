import AppKit
import Combine

/// Checks GitHub for a newer release, once a day if allowed in Settings or when asked
/// from the menu, and offers to install it and relaunch.
@MainActor
final class Updater: ObservableObject {
    enum Status: Equatable {
        case idle
        case checking
        case upToDate
        case available(String)
        case installing(String)
        case failed(String)
    }

    @Published private(set) var status: Status = .idle

    var isBusy: Bool {
        switch status {
        case .checking, .installing: return true
        default: return false
        }
    }

    static let checkInterval: TimeInterval = 24 * 60 * 60
    /// Wait a little after launch, so the first check doesn't compete with logging in.
    private static let firstCheckDelay: TimeInterval = 30

    private let settings: SettingsStore
    private var timer: Timer?

    init(settings: SettingsStore) {
        self.settings = settings
    }

    /// Starts the automatic checks. Each hour it checks whether a day has passed since the last check.
    func start() {
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.firstCheckDelay) { [weak self] in
            self?.checkIfDue()
        }
        timer = Timer.scheduledTimer(withTimeInterval: 60 * 60, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.checkIfDue() }
        }
    }

    private func checkIfDue() {
        guard settings.automaticallyChecksForUpdates, !isBusy else { return }
        if let last = settings.lastUpdateCheck, Date().timeIntervalSince(last) < Self.checkInterval { return }
        checkForUpdates(userInitiated: false)
    }

    /// Asks GitHub for the latest release. A check you asked for always shows the outcome;
    /// an automatic one only speaks up when there's an update you haven't skipped.
    func checkForUpdates(userInitiated: Bool) {
        guard !isBusy else { return }
        status = .checking
        let client = GitHubReleases()
        Task {
            do {
                let release = try await client.latest()
                settings.lastUpdateCheck = Date()
                let current = UpdateInstaller.currentVersion
                let decision = UpdateDecision.evaluate(release, currentVersion: current,
                                                       skippedVersion: settings.skippedUpdateVersion,
                                                       userInitiated: userInitiated)
                Log.updates.info("Update check (\(userInitiated ? "asked" : "automatic", privacy: .public)): latest \(release.tagName, privacy: .public), running \(current.description, privacy: .public) → \(String(describing: decision), privacy: .public)")
                switch decision {
                case .upToDate, .skipped:
                    status = .upToDate
                    if userInitiated { showUpToDate(latest: release) }
                case .noAppAsset:
                    status = .failed("Release \(release.tagName) has no .zip or .dmg attached.")
                    if userInitiated { showError("Release \(release.tagName) has no app attached (.zip or .dmg).", release: release) }
                case .available:
                    let version = release.version?.description ?? release.tagName
                    status = .available(version)
                    offer(release, version: version)
                }
            } catch is CancellationError {
                status = .idle
            } catch {
                Log.updates.error("Update check failed: \(error.localizedDescription, privacy: .public)")
                status = .failed(error.localizedDescription)
                if userInitiated { showError(error.localizedDescription, release: nil) }
            }
        }
    }

    // MARK: - Alerts

    private func offer(_ release: GitHubRelease, version: String) {
        let alert = NSAlert()
        alert.messageText = "Deep Context Translator \(version) is available"
        var info = "You have version \(UpdateInstaller.currentVersionString)."
        if let notes = release.notesSummary() { info += "\n\n\(notes)" }
        let blocker = UpdateInstaller.cannotInstallReason
        if let blocker { info += "\n\n\(blocker)" }
        alert.informativeText = info
        alert.addButton(withTitle: blocker == nil ? "Install and Relaunch" : "Open Release Page")
        alert.addButton(withTitle: "Later")
        alert.addButton(withTitle: "Skip This Version")
        NSApp.activate()
        switch alert.runModal() {
        case .alertFirstButtonReturn:
            if blocker == nil {
                install(release, version: version)
            } else {
                NSWorkspace.shared.open(release.htmlURL)
            }
        case .alertThirdButtonReturn:
            settings.skippedUpdateVersion = version
            Log.updates.info("Skipping version \(version, privacy: .public)")
        default:
            break
        }
    }

    private func showUpToDate(latest: GitHubRelease) {
        let alert = NSAlert()
        alert.messageText = "You're up to date"
        alert.informativeText = "Version \(UpdateInstaller.currentVersionString) is the newest (latest release: \(latest.tagName))."
        NSApp.activate()
        alert.runModal()
    }

    private func showError(_ message: String, release: GitHubRelease?) {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "Couldn't update Deep Context Translator"
        alert.informativeText = message
        alert.addButton(withTitle: "OK")
        alert.addButton(withTitle: "Open Release Page")
        NSApp.activate()
        if alert.runModal() == .alertSecondButtonReturn {
            NSWorkspace.shared.open(release?.htmlURL ?? GitHubReleases.releasesPage)
        }
    }

    // MARK: - Install

    private func install(_ release: GitHubRelease, version: String) {
        guard let asset = release.appAsset, let expected = release.version else { return }
        status = .installing(version)
        let client = GitHubReleases()
        Task {
            var workFolder: URL?
            do {
                let folder = try UpdateInstaller.makeWorkFolder()
                workFolder = folder
                Log.updates.info("Downloading \(asset.name, privacy: .public) (\(asset.size) bytes)")
                let archive = try await client.download(asset, into: folder)
                let app = try await UpdateInstaller.prepare(archive: archive, in: folder, expectedVersion: expected)
                try UpdateInstaller.replaceRunningApp(with: app)
                try? FileManager.default.removeItem(at: folder)
                Log.updates.info("Installed \(version, privacy: .public); relaunching")
                relaunch()
            } catch {
                if let workFolder { try? FileManager.default.removeItem(at: workFolder) }
                Log.updates.error("Update to \(version, privacy: .public) failed: \(error.localizedDescription, privacy: .public)")
                status = .failed(error.localizedDescription)
                showError(error.localizedDescription, release: release)
            }
        }
    }

    /// Starts a tiny shell that waits for this process to quit, then opens the new copy.
    private func relaunch() {
        let script = "while /bin/kill -0 \"$1\" 2>/dev/null; do /bin/sleep 0.2; done; /usr/bin/open \"$2\""
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = ["-c", script, "sh",
                             String(ProcessInfo.processInfo.processIdentifier), Bundle.main.bundleURL.path]
        do {
            try process.run()
        } catch {
            Log.updates.error("Couldn't start the relaunch helper: \(error.localizedDescription, privacy: .public)")
        }
        NSApp.terminate(nil)
    }
}
