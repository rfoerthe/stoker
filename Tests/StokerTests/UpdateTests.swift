import XCTest
@testable import Stoker

final class UpdateTests: XCTestCase {
    private func release(_ name: String, draft: Bool = false, beta: Bool = false,
                         host: String = "github.com", size: Int = 256, checksum: Bool = true) -> UpdateRelease {
        let image = "Stoker-\(name).dmg"
        let base = "https://\(host)/rfoerthe/stoker/releases/download/v\(name)/"
        let files = checksum ? [image, image + ".sha256"] : [image]
        let assets = files.map { UpdateRelease.Asset(name: $0, browserDownloadUrl: base + $0, size: size) }
        return UpdateRelease(tagName: "v" + name, draft: draft, prerelease: beta, body: "Notes for \(name)", assets: assets)
    }

    func testVersionOrdering() throws {
        let versions = try ["1.0", "1.0.1-beta.2", "1.0.1-beta.10", "1.0.1-rc", "1.0.1", "1.10", "2"]
            .map { try XCTUnwrap(UpdateVersion($0)) }
        XCTAssertEqual(versions.reversed().sorted(), versions)
        XCTAssertEqual(UpdateVersion("1.2.0+build.2"), UpdateVersion("1.2"))
        for invalid in ["", "latest", "1.2.", "1.2-a..b", "1.2.3.4", "1.0/../x", "1.0\n", "9e9"] {
            XCTAssertNil(UpdateVersion(invalid))
        }
    }

    func testGitHubFormatAndSkippedVersions() throws {
        let json = """
        [{"tag_name":"v1.3.0","draft":false,"prerelease":false,"body":"Changes","assets":[
          {"name":"Stoker-1.3.0.dmg","browser_download_url":"https://github.com/rfoerthe/stoker/releases/download/v1.3.0/Stoker-1.3.0.dmg","size":3000000},
          {"name":"Stoker-1.3.0.dmg.sha256","browser_download_url":"https://github.com/rfoerthe/stoker/releases/download/v1.3.0/Stoker-1.3.0.dmg.sha256","size":83}
        ]}]
        """
        let feed = try UpdateRelease.decode(Data(json.utf8)) + [
            release("1.0.0"), release("1.2.0"), release("1.4.0", beta: true),
            release("1.5.0-beta.1"), release("1.6.0", draft: true), release("2.0.0", checksum: false)
        ]
        let stable = try XCTUnwrap(UpdateOffer.latest(in: feed, current: "1.0.0", betas: false))
        XCTAssertEqual(stable.release.name, "1.3.0")
        XCTAssertFalse(stable.beta)
        XCTAssertEqual(stable.notes, "## Stoker 1.3.0\n\nChanges\n\n## Stoker 1.2.0\n\nNotes for 1.2.0")
        let beta = try XCTUnwrap(UpdateOffer.latest(in: feed, current: "1.0.0", betas: true))
        XCTAssertTrue(beta.beta)
        XCTAssertEqual(beta.release.name, "1.5.0-beta.1")
        XCTAssertTrue(beta.notes.contains("Notes for 1.4.0"))
        XCTAssertNil(UpdateOffer.latest(in: feed, current: "1.3.0", betas: false))
        XCTAssertNil(UpdateOffer.latest(in: feed, current: "invalid", betas: true))
    }

    func testRejectsUntrustedOrIncompleteDownloads() {
        let feed = [release("2", host: "github.com.example.com"), release("3", host: "github.com/other"),
                    release("4", size: 0), release("5", size: 210_000_000), release("6", checksum: false)]
        XCTAssertNil(UpdateOffer.latest(in: feed, current: "1", betas: true))
    }

    func testChecksumMustMatchBothContentsAndFileName() throws {
        let checksum = "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad  Stoker-2.dmg\n"
        try UpdateDownload.verify(Data("abc".utf8), checksum: checksum, filename: "Stoker-2.dmg")
        XCTAssertThrowsError(try UpdateDownload.verify(Data(), checksum: checksum, filename: "Stoker-2.dmg"))
        XCTAssertThrowsError(try UpdateDownload.verify(Data("abc".utf8), checksum: checksum, filename: "other.dmg"))
    }

    func testSwapRollsBackWhenLaunchFails() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let app = folder.appendingPathComponent("Original.app")
        let staged = folder.appendingPathComponent("Staged.app")
        defer { try? FileManager.default.removeItem(at: folder) }
        for item in [app, staged] {
            try FileManager.default.createDirectory(at: item, withIntermediateDirectories: true)
            try Data(item.lastPathComponent.utf8).write(to: item.appendingPathComponent("marker"))
        }
        func marker(_ item: URL) throws -> String {
            try String(contentsOf: item.appendingPathComponent("marker"), encoding: .utf8)
        }
        XCTAssertThrowsError(try UpdateInstaller.replace(app, with: staged) { url in
            XCTAssertEqual(try marker(url), "Staged.app")
            throw CancellationError()
        })
        XCTAssertEqual(try marker(app), "Original.app")
        try UpdateInstaller.replace(app, with: staged) { url in XCTAssertEqual(url, app) }
        XCTAssertEqual(try marker(app), "Staged.app")
        XCTAssertEqual(try marker(staged), "Original.app")
    }

    @MainActor func testPreferencesAndOneTimeNotes() throws {
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let updates = AppUpdates(defaults: defaults, current: "1.0.0")
        XCTAssertTrue(updates.automatic && updates.notesBefore && updates.notesAfter)
        XCTAssertFalse(updates.betas)
        XCTAssertTrue(AppUpdates(defaults: defaults, current: "1.0.0-beta.1").betas)
        updates.automatic = false
        updates.betas = true
        updates.notesBefore = false
        let restored = AppUpdates(defaults: defaults, current: "1.0.0")
        XCTAssertFalse(restored.automatic)
        XCTAssertTrue(restored.betas)
        XCTAssertFalse(restored.notesBefore)
        defaults.set(["version": "2.0.0", "text": "Changes"], forKey: "updatePendingNotes")
        XCTAssertNil(restored.takeNotes())
        defaults.set(["version": "1.0.0", "text": "Changes"], forKey: "updatePendingNotes")
        XCTAssertEqual(restored.takeNotes(), "Changes")
        XCTAssertNil(restored.takeNotes())
    }

    @MainActor func testManualChecksAndBannerWhileOffline() async throws {
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        var requests = 0
        let updates = AppUpdates(defaults: defaults, current: "1.0.0") {
            requests += 1
            if requests > 1 { throw URLError(.notConnectedToInternet) }
            return [self.release("2"), self.release("3-beta")]
        }
        updates.automatic = false
        updates.checkAutomatically()
        XCTAssertFalse(updates.busy)
        updates.check()
        updates.check()
        while updates.busy { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertEqual(requests, 1)
        XCTAssertNotNil(updates.lastCheck)
        XCTAssertEqual(updates.offer?.release.name, "2")
        XCTAssertTrue(updates.showBanner)
        updates.dismiss()
        XCTAssertFalse(updates.showBanner)
        updates.betas = true
        XCTAssertTrue(updates.showBanner)
        XCTAssertEqual(updates.offer?.release.name, "3-beta")
        updates.automatic = true
        while updates.busy { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertTrue(updates.failed)
        XCTAssertTrue(updates.showBanner)
        XCTAssertEqual(requests, 2)
    }
}
