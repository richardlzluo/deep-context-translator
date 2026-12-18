import Foundation
import Security

/// Unpacks a downloaded release, checks it's this app signed by the same developer team,
/// and swaps it in for the running copy. The relaunch happens in `Updater`.
enum UpdateInstaller {
    enum Failure: LocalizedError {
        case runningFromBuildFolder
        case notWritable(String)
        case tool(String, String)
        case noApp
        case wrongApp(String)
        case wrongVersion(found: String, expected: String)
        case unsigned
        case signature(String)

        var errorDescription: String? {
            switch self {
            case .runningFromBuildFolder:
                return "This copy runs from Xcode's build folder, so it can't replace itself. Install the release from GitHub into Applications instead."
            case .notWritable(let folder):
                return "Can't write to \(folder), so the app can't be replaced there."
            case .tool(let name, let message):
                return "\(name) failed: \(message)"
            case .noApp:
                return "The download doesn't contain an app."
            case .wrongApp(let bundleID):
                return "The download is a different app (\(bundleID))."
            case .wrongVersion(let found, let expected):
                return "The download is version \(found), not \(expected)."
            case .unsigned:
                return "This copy of the app isn't signed, so it can't check the update's signature."
            case .signature(let message):
                return "The update isn't signed by the same developer: \(message)"
            }
        }
    }

    static var currentVersionString: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"
    }

    static var currentVersion: AppVersion { AppVersion(currentVersionString) ?? AppVersion("0")! }

    /// Why this copy can't update itself in place, or nil if it can.
    static var cannotInstallReason: String? {
        let bundleURL = Bundle.main.bundleURL
        if bundleURL.path.contains("/DerivedData/") || bundleURL.path.contains("/build/") {
            return Failure.runningFromBuildFolder.errorDescription
        }
        let folder = bundleURL.deletingLastPathComponent().path
        if !FileManager.default.isWritableFile(atPath: folder) {
            return Failure.notWritable(folder).errorDescription
        }
        return nil
    }

    /// A scratch folder on the same volume as the app, so the swap is a rename.
    static func makeWorkFolder() throws -> URL {
        try FileManager.default.url(for: .itemReplacementDirectory, in: .userDomainMask,
                                    appropriateFor: Bundle.main.bundleURL, create: true)
    }

    /// Unpacks `archive` (.zip or .dmg) in `workFolder`, checks the app inside, and returns it.
    static func prepare(archive: URL, in workFolder: URL, expectedVersion: AppVersion) async throws -> URL {
        let extracted = workFolder.appendingPathComponent("extracted", isDirectory: true)
        try FileManager.default.createDirectory(at: extracted, withIntermediateDirectories: true)

        if archive.pathExtension.lowercased() == "dmg" {
            let mountPoint = workFolder.appendingPathComponent("mount", isDirectory: true)
            try FileManager.default.createDirectory(at: mountPoint, withIntermediateDirectories: true)
            try await run("/usr/bin/hdiutil", ["attach", archive.path, "-nobrowse", "-readonly", "-noautoopen",
                                               "-mountpoint", mountPoint.path, "-quiet"])
            defer { Task.detached { try? await run("/usr/bin/hdiutil", ["detach", mountPoint.path, "-quiet", "-force"]) } }
            guard let app = findApp(in: mountPoint) else { throw Failure.noApp }
            try await run("/usr/bin/ditto", [app.path, extracted.appendingPathComponent(app.lastPathComponent).path])
        } else {
            try await run("/usr/bin/ditto", ["-x", "-k", archive.path, extracted.path])
        }

        guard let app = findApp(in: extracted) else { throw Failure.noApp }
        let info = Bundle(url: app)?.infoDictionary ?? [:]
        let bundleID = info["CFBundleIdentifier"] as? String ?? "unknown"
        guard bundleID == Bundle.main.bundleIdentifier else { throw Failure.wrongApp(bundleID) }
        let versionString = info["CFBundleShortVersionString"] as? String ?? "?"
        guard AppVersion(versionString) == expectedVersion else {
            throw Failure.wrongVersion(found: versionString, expected: expectedVersion.description)
        }
        try verifySignature(of: app)
        return app
    }

    /// Replaces the running app's bundle with `newApp`. The running copy keeps working
    /// from memory until it quits.
    static func replaceRunningApp(with newApp: URL) throws {
        _ = try FileManager.default.replaceItemAt(Bundle.main.bundleURL, withItemAt: newApp)
    }

    // MARK: - Signature

    /// The update must be valid and signed by the same team, with the same bundle ID.
    /// Matching the team (not the exact certificate) keeps working when a certificate is renewed.
    static func verifySignature(of app: URL) throws {
        guard let team = ownTeamIdentifier(), let bundleID = Bundle.main.bundleIdentifier else {
            throw Failure.unsigned
        }
        let text = "anchor apple generic and identifier \"\(bundleID)\" and certificate leaf[subject.OU] = \"\(team)\""
        var requirement: SecRequirement?
        guard SecRequirementCreateWithString(text as CFString, [], &requirement) == errSecSuccess,
              let requirement else {
            throw Failure.signature("couldn't build the signing requirement")
        }
        var code: SecStaticCode?
        guard SecStaticCodeCreateWithPath(app as CFURL, [], &code) == errSecSuccess, let code else {
            throw Failure.signature("couldn't read the signature")
        }
        let flags = SecCSFlags(rawValue: kSecCSCheckAllArchitectures | kSecCSStrictValidate | kSecCSCheckNestedCode)
        var error: Unmanaged<CFError>?
        let status = SecStaticCodeCheckValidityWithErrors(code, flags, requirement, &error)
        guard status == errSecSuccess else {
            let message = error?.takeRetainedValue().localizedDescription
                ?? (SecCopyErrorMessageString(status, nil) as String?) ?? "status \(status)"
            throw Failure.signature(message)
        }
    }

    private static func ownTeamIdentifier() -> String? {
        var code: SecCode?
        var staticCode: SecStaticCode?
        guard SecCodeCopySelf([], &code) == errSecSuccess, let code,
              SecCodeCopyStaticCode(code, [], &staticCode) == errSecSuccess, let staticCode else { return nil }
        var info: CFDictionary?
        guard SecCodeCopySigningInformation(staticCode, SecCSFlags(rawValue: kSecCSSigningInformation), &info) == errSecSuccess
        else { return nil }
        return (info as? [String: Any])?[kSecCodeInfoTeamIdentifier as String] as? String
    }

    // MARK: - Helpers

    private static func findApp(in folder: URL) -> URL? {
        let items = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        return items.first { $0.pathExtension == "app" }
    }

    /// Runs a command-line tool and waits for it, off the main thread.
    private static func run(_ tool: String, _ arguments: [String]) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            let process = Process()
            process.executableURL = URL(fileURLWithPath: tool)
            process.arguments = arguments
            let errors = Pipe()
            process.standardError = errors
            process.standardOutput = FileHandle.nullDevice
            process.terminationHandler = { process in
                if process.terminationStatus == 0 {
                    continuation.resume()
                } else {
                    let output = String(data: errors.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8)?
                        .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                    let name = URL(fileURLWithPath: tool).lastPathComponent
                    continuation.resume(throwing: Failure.tool(name, output.isEmpty ? "exit status \(process.terminationStatus)" : output))
                }
            }
            do {
                try process.run()
            } catch {
                continuation.resume(throwing: error)
            }
        }
    }
}
