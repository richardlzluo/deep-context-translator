import XCTest
@testable import DeepContextTranslator

final class UpdateTests: XCTestCase {
    private func release(tag: String = "v0.2.0", draft: Bool = false, prerelease: Bool = false,
                         assets: [String] = ["DeepContextTranslator-0.2.0.dmg", "DeepContextTranslator-0.2.0.zip"],
                         body: String? = "Fixes.") throws -> GitHubRelease {
        let assetJSON = assets.enumerated().map { index, name in
            """
            {"id": \(index + 1), "name": "\(name)", "size": 1000,
             "url": "https://api.github.com/repos/o/r/releases/assets/\(index + 1)",
             "browser_download_url": "https://github.com/o/r/releases/download/\(tag)/\(name)"}
            """
        }.joined(separator: ",")
        let bodyJSON = body.map { "\"\($0)\"" } ?? "null"
        let json = """
        {"tag_name": "\(tag)", "name": "Deep Context Translator", "body": \(bodyJSON),
         "html_url": "https://github.com/o/r/releases/tag/\(tag)", "draft": \(draft), "prerelease": \(prerelease),
         "assets": [\(assetJSON)], "author": {"login": "someone"}}
        """
        return try GitHubRelease.decode(Data(json.utf8))
    }

    func testVersionParsing() {
        XCTAssertEqual(AppVersion("v1.2.3")?.components, [1, 2, 3])
        XCTAssertEqual(AppVersion("0.10")?.components, [0, 10])
        XCTAssertEqual(AppVersion("1.4.0-beta.2")?.components, [1, 4, 0])
        XCTAssertNil(AppVersion("latest"))
        XCTAssertNil(AppVersion(""))
        XCTAssertNil(AppVersion("1..2"))
    }

    func testVersionOrdering() {
        XCTAssertLessThan(AppVersion("0.1.0")!, AppVersion("0.2.0")!)
        XCTAssertLessThan(AppVersion("0.9")!, AppVersion("0.10")!)
        XCTAssertLessThan(AppVersion("1.2")!, AppVersion("1.2.1")!)
        XCTAssertEqual(AppVersion("1.2")!, AppVersion("v1.2.0")!)
        XCTAssertFalse(AppVersion("1.2.0")! < AppVersion("1.2")!)
    }

    func testDecodingAndZipIsPreferred() throws {
        let release = try release()
        XCTAssertEqual(release.version, AppVersion("0.2.0"))
        XCTAssertEqual(release.appAsset?.name, "DeepContextTranslator-0.2.0.zip")
        XCTAssertEqual(release.appAsset?.url.absoluteString, "https://api.github.com/repos/o/r/releases/assets/2")
        XCTAssertEqual(try self.release(assets: ["App.dmg", "notes.txt"]).appAsset?.name, "App.dmg")
        XCTAssertNil(try self.release(assets: ["notes.txt"]).appAsset)
    }

    func testDecision() throws {
        let current = AppVersion("0.1.0")!
        XCTAssertEqual(UpdateDecision.evaluate(try release(), currentVersion: current,
                                               skippedVersion: nil, userInitiated: false), .available)
        XCTAssertEqual(UpdateDecision.evaluate(try release(tag: "v0.1.0"), currentVersion: current,
                                               skippedVersion: nil, userInitiated: true), .upToDate)
        XCTAssertEqual(UpdateDecision.evaluate(try release(tag: "v0.0.9"), currentVersion: current,
                                               skippedVersion: nil, userInitiated: true), .upToDate)
        XCTAssertEqual(UpdateDecision.evaluate(try release(prerelease: true), currentVersion: current,
                                               skippedVersion: nil, userInitiated: true), .upToDate)
        XCTAssertEqual(UpdateDecision.evaluate(try release(draft: true), currentVersion: current,
                                               skippedVersion: nil, userInitiated: true), .upToDate)
        XCTAssertEqual(UpdateDecision.evaluate(try release(assets: []), currentVersion: current,
                                               skippedVersion: nil, userInitiated: true), .noAppAsset)
    }

    func testSkippedVersionOnlyQuietsAutomaticChecks() throws {
        let current = AppVersion("0.1.0")!
        XCTAssertEqual(UpdateDecision.evaluate(try release(), currentVersion: current,
                                               skippedVersion: "0.2.0", userInitiated: false), .skipped)
        XCTAssertEqual(UpdateDecision.evaluate(try release(), currentVersion: current,
                                               skippedVersion: "0.2.0", userInitiated: true), .available)
        // Skipping 0.2.0 doesn't hide 0.3.0.
        XCTAssertEqual(UpdateDecision.evaluate(try release(tag: "v0.3.0"), currentVersion: current,
                                               skippedVersion: "0.2.0", userInitiated: false), .available)
    }

    func testNotesSummary() throws {
        XCTAssertEqual(try release(body: "  Fixes.\\n ").notesSummary(), "Fixes.")
        XCTAssertNil(try release(body: nil).notesSummary())
        let long = try release(body: String(repeating: "a", count: 700)).notesSummary(maxLength: 600)
        XCTAssertEqual(long?.count, 601)
        XCTAssertEqual(long?.last, "…")
    }

    func testErrorMessage() {
        XCTAssertEqual(GitHubReleases.errorMessage(in: Data(#"{"message": "Not Found", "status": "404"}"#.utf8)), "Not Found")
    }

    /// Zips the test host (this app, signed like a release) and checks it the way an update is checked.
    func testPreparePassesForThisAppAndFailsForAWrongVersion() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("UpdateTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let zip = folder.appendingPathComponent("DeepContextTranslator.zip")
        let ditto = Process()
        ditto.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        ditto.arguments = ["-c", "-k", "--keepParent", Bundle.main.bundlePath, zip.path]
        try ditto.run()
        ditto.waitUntilExit()
        XCTAssertEqual(ditto.terminationStatus, 0)

        let work = folder.appendingPathComponent("ok")
        try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
        let app = try await UpdateInstaller.prepare(archive: zip, in: work, expectedVersion: UpdateInstaller.currentVersion)
        XCTAssertEqual(Bundle(url: app)?.bundleIdentifier, Bundle.main.bundleIdentifier)

        let wrong = folder.appendingPathComponent("wrong")
        try FileManager.default.createDirectory(at: wrong, withIntermediateDirectories: true)
        do {
            _ = try await UpdateInstaller.prepare(archive: zip, in: wrong, expectedVersion: AppVersion("999.0")!)
            XCTFail("A different version must be refused")
        } catch UpdateInstaller.Failure.wrongVersion {
        }
    }

    func testSignatureCheckRefusesOtherDevelopers() throws {
        // /bin/ls is signed by Apple, not by this app's team.
        XCTAssertThrowsError(try UpdateInstaller.verifySignature(of: URL(fileURLWithPath: "/bin/ls")))
    }
}
