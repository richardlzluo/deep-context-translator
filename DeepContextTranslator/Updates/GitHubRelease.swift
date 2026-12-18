import Foundation

/// A release on GitHub, as `GET /repos/{owner}/{repo}/releases/latest` returns it.
struct GitHubRelease: Decodable, Equatable {
    struct Asset: Decodable, Equatable {
        let id: Int
        let name: String
        /// The API URL of the asset.
        let url: URL
        /// The download link.
        let browserDownloadURL: URL
        let size: Int

        enum CodingKeys: String, CodingKey {
            case id, name, url, size
            case browserDownloadURL = "browser_download_url"
        }
    }

    let tagName: String
    let name: String?
    let body: String?
    let htmlURL: URL
    let draft: Bool
    let prerelease: Bool
    let assets: [Asset]

    enum CodingKeys: String, CodingKey {
        case name, body, draft, prerelease, assets
        case tagName = "tag_name"
        case htmlURL = "html_url"
    }

    /// The version in the tag, e.g. 0.2.0 for "v0.2.0".
    var version: AppVersion? { AppVersion(tagName) }

    /// The app to install: a .zip is preferred (nothing to mount), then a .dmg.
    /// Made by scripts/release.sh as DeepContextTranslator-<version>.zip / .dmg.
    var appAsset: Asset? {
        assets.first { $0.name.lowercased().hasSuffix(".zip") }
            ?? assets.first { $0.name.lowercased().hasSuffix(".dmg") }
    }

    /// The release notes, shortened for an alert.
    func notesSummary(maxLength: Int = 600) -> String? {
        guard let body = body?.trimmingCharacters(in: .whitespacesAndNewlines), !body.isEmpty else { return nil }
        guard body.count > maxLength else { return body }
        return String(body.prefix(maxLength)).trimmingCharacters(in: .whitespacesAndNewlines) + "…"
    }

    static func decode(_ data: Data) throws -> GitHubRelease {
        try JSONDecoder().decode(GitHubRelease.self, from: data)
    }
}

/// A dotted version number such as 0.2.0. A leading "v" and a suffix such as "-beta.1" are ignored.
/// Missing parts count as zero, so 1.2 == 1.2.0.
struct AppVersion: Comparable, CustomStringConvertible {
    let components: [Int]

    init?(_ string: String) {
        var text = Substring(string.trimmingCharacters(in: .whitespacesAndNewlines))
        if text.first == "v" || text.first == "V" { text = text.dropFirst() }
        let core = text.prefix { $0.isASCII && ($0.isNumber || $0 == ".") }
        let parts = core.split(separator: ".", omittingEmptySubsequences: false)
        var numbers: [Int] = []
        for part in parts {
            guard let number = Int(part) else { return nil }
            numbers.append(number)
        }
        guard !numbers.isEmpty else { return nil }
        components = numbers
    }

    var description: String { components.map(String.init).joined(separator: ".") }

    private static func padded(_ a: AppVersion, _ b: AppVersion) -> ([Int], [Int]) {
        let count = max(a.components.count, b.components.count)
        return (a.components + Array(repeating: 0, count: count - a.components.count),
                b.components + Array(repeating: 0, count: count - b.components.count))
    }

    static func == (lhs: AppVersion, rhs: AppVersion) -> Bool {
        let (a, b) = padded(lhs, rhs)
        return a == b
    }

    static func < (lhs: AppVersion, rhs: AppVersion) -> Bool {
        let (a, b) = padded(lhs, rhs)
        return a.lexicographicallyPrecedes(b)
    }
}

/// What to do with the latest release. Pure, unit tested.
enum UpdateDecision: Equatable {
    case upToDate
    /// Newer, but the user chose "Skip This Version" (automatic checks only).
    case skipped
    /// Newer, but there's no .zip or .dmg attached.
    case noAppAsset
    case available

    static func evaluate(_ release: GitHubRelease, currentVersion: AppVersion,
                         skippedVersion: String?, userInitiated: Bool) -> UpdateDecision {
        guard !release.draft, !release.prerelease,
              let version = release.version, version > currentVersion else { return .upToDate }
        if !userInitiated, let skippedVersion, let skipped = AppVersion(skippedVersion), skipped == version {
            return .skipped
        }
        return release.appAsset == nil ? .noAppAsset : .available
    }
}
