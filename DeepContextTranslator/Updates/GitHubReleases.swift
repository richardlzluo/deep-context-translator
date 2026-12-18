import Foundation

/// Reads this app's releases from the public GitHub REST API and downloads their files.
/// No account or token is needed; GitHub allows 60 unauthenticated requests an hour per IP address.
struct GitHubReleases {
    /// owner/name of the repository whose releases are the app's updates.
    static let repository = "richardlzluo/deep-context-translator"
    static var releasesPage: URL { URL(string: "https://github.com/\(repository)/releases")! }

    enum Failure: LocalizedError {
        case network(String)
        case notFound
        case api(Int, String?)

        var errorDescription: String? {
            switch self {
            case .network(let message):
                return "Network error: \(message)"
            case .notFound:
                return "No release of \(GitHubReleases.repository) found on GitHub."
            case .api(let status, let message):
                return message.map { "GitHub: \($0)" } ?? "GitHub answered with status \(status)."
            }
        }
    }

    var session: URLSession = .shared

    /// The newest published release (GitHub's "latest" skips drafts and pre-releases).
    func latest() async throws -> GitHubRelease {
        var request = makeRequest(URL(string: "https://api.github.com/repos/\(Self.repository)/releases/latest")!)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        let (data, response) = try await send { try await session.data(for: request) }
        try check(response, data: data)
        do {
            return try GitHubRelease.decode(data)
        } catch {
            throw Failure.api((response as? HTTPURLResponse)?.statusCode ?? 0, "The release couldn't be read (\(error.localizedDescription)).")
        }
    }

    /// Downloads `asset` into `directory` and returns the file's URL.
    func download(_ asset: GitHubRelease.Asset, into directory: URL) async throws -> URL {
        var request = makeRequest(asset.browserDownloadURL)
        request.timeoutInterval = 120
        let (file, response) = try await send { try await session.download(for: request) }
        try check(response, data: nil)
        let destination = directory.appendingPathComponent(asset.name)
        try? FileManager.default.removeItem(at: destination)
        try FileManager.default.moveItem(at: file, to: destination)
        return destination
    }

    // MARK: - Helpers

    private func makeRequest(_ url: URL) -> URLRequest {
        var request = URLRequest(url: url)
        request.timeoutInterval = 20
        request.setValue("2022-11-28", forHTTPHeaderField: "X-GitHub-Api-Version")
        request.setValue("DeepContextTranslator", forHTTPHeaderField: "User-Agent")
        return request
    }

    private func send<T>(_ body: () async throws -> T) async throws -> T {
        do {
            return try await body()
        } catch {
            if (error as? URLError)?.code == .cancelled || error is CancellationError { throw CancellationError() }
            throw Failure.network(error.localizedDescription)
        }
    }

    private func check(_ response: URLResponse, data: Data?) throws {
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        switch status {
        case 200..<300: return
        case 404: throw Failure.notFound
        default: throw Failure.api(status, data.flatMap(Self.errorMessage(in:)))
        }
    }

    static func errorMessage(in data: Data) -> String? {
        struct Envelope: Decodable { let message: String? }
        return (try? JSONDecoder().decode(Envelope.self, from: data))?.message
    }
}
