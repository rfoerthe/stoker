import CryptoKit
import Foundation

enum UpdateDownload {
    private static let options = ["-q", "--fail", "--silent", "--show-error", "--proto", "=https",
                                  "--connect-timeout", "10"]

    static func releases() async throws -> [UpdateRelease] {
        guard !snapshotMode else { return [] }
        let response = try Services.run("/usr/bin/curl", options + [
            "--max-time", "25", "--max-filesize", "8388608",
            "https://api.github.com/repos/rfoerthe/stoker/releases?per_page=100"
        ])
        return try UpdateRelease.decode(Data(response.utf8))
    }

    private static func download(_ asset: UpdateRelease.Asset, to directory: URL) throws -> URL {
        guard !snapshotMode else { throw CancellationError() }
        let file = directory.appendingPathComponent(asset.name)
        _ = try Services.run("/usr/bin/curl", options + [
            "--location", "--max-redirs", "5", "--proto-redir", "=https", "--max-time", "300",
            "--max-filesize", String(asset.size), "--output", file.path, asset.browserDownloadUrl
        ])
        guard try file.resourceValues(forKeys: [.fileSizeKey]).fileSize == asset.size else {
            throw Problem(L("Die Größe der Update-Datei stimmt nicht.", "The update file size does not match."))
        }
        return file
    }

    static func verify(_ data: Data, checksum: String, filename: String) throws {
        let fields = checksum.split(whereSeparator: \.isWhitespace)
        let digest = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        guard fields.count == 2, fields[0].lowercased() == digest, fields[1] == filename else {
            throw Problem(L("Die SHA-256-Prüfsumme stimmt nicht.", "The SHA-256 checksum does not match."))
        }
    }

    static func prepare(_ offer: UpdateOffer, installer: UpdateInstaller) async throws -> URL {
        guard !snapshotMode else { throw CancellationError() }
        let files = FileManager.default
        let folder = files.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try files.createDirectory(at: folder, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? files.removeItem(at: folder) }
        let checksum = try download(offer.checksum, to: folder)
        let image = try download(offer.image, to: folder)
        try verify(Data(contentsOf: image, options: .mappedIfSafe), checksum: String(contentsOf: checksum, encoding: .utf8),
                   filename: offer.image.name)
        return try installer.stage(image: image, version: offer.release.name, in: folder)
    }
}

struct UpdateInstaller {
    let app: URL
    private let original: UInt64
    private let signer: String
    private var requirement: String { "identifier \"de.foerther.stoker\" and " + signer }

    private static func fileNumber(_ url: URL) -> UInt64? {
        let attributes = try? FileManager.default.attributesOfItem(atPath: url.path)
        return attributes?[.systemFileNumber] as? UInt64
    }

    // Only a Developer ID build in a writable location may replace itself.
    static func installed(at app: URL) -> Self? {
        let teamKey = "TeamIdentifier="
        guard !snapshotMode, let original = fileNumber(app), app.pathExtension == "app", !app.path.contains("/AppTranslocation/"),
              FileManager.default.isWritableFile(atPath: app.deletingLastPathComponent().path),
              let info = try? Services.run("/usr/bin/codesign", ["-dv", "--verbose=2", app.path]),
              let team = info.components(separatedBy: "\n").first(where: { $0.hasPrefix(teamKey) })?.dropFirst(teamKey.count),
              team.range(of: #"^[A-Z0-9]{10}$"#, options: .regularExpression) != nil else { return nil }
        let signer = "anchor apple generic and certificate leaf[subject.OU] = \"\(team)\" and certificate leaf[field.1.2.840.113635.100.6.1.13] exists"
        let installer = Self(app: app, original: original, signer: signer)
        guard (try? installer.verifyApp(app)) != nil else { return nil }
        return installer
    }

    private func verifyApp(_ url: URL) throws {
        guard !snapshotMode else { throw CancellationError() }
        _ = try Services.run("/usr/bin/codesign", ["--verify", "--deep", "--strict", "-R=" + requirement, url.path])
    }

    func stage(image: URL, version: String, in folder: URL) throws -> URL {
        guard !snapshotMode else { throw CancellationError() }
        _ = try Services.run("/usr/bin/codesign", ["--verify", "--strict", "-R=" + signer, image.path])
        _ = try Services.run("/usr/sbin/spctl", ["-a", "-t", "open", "--context", "context:primary-signature", image.path])
        let files = FileManager.default
        let mount = folder.appendingPathComponent("volume")
        try files.createDirectory(at: mount, withIntermediateDirectories: false)
        _ = try Services.run("/usr/bin/hdiutil", ["attach", "-readonly", "-nobrowse", "-quiet", "-mountpoint", mount.path, image.path])
        defer { _ = try? Services.run("/usr/bin/hdiutil", ["detach", "-quiet", mount.path]) }

        // Copy to the same volume so the final exchange is atomic.
        let directory = app.deletingLastPathComponent().appendingPathComponent(".stoker-update-" + UUID().uuidString)
        try files.createDirectory(at: directory, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        do {
            let staged = directory.appendingPathComponent("Stoker.app")
            try files.copyItem(at: mount.appendingPathComponent("Stoker.app"), to: staged)
            try verifyApp(staged)
            _ = try Services.run("/usr/sbin/spctl", ["-a", "-t", "exec", staged.path])
            let plist = try Data(contentsOf: staged.appendingPathComponent("Contents/Info.plist"))
            let info = try PropertyListSerialization.propertyList(from: plist, format: nil) as? [String: Any]
            guard info?["CFBundleIdentifier"] as? String == "de.foerther.stoker",
                  info?["CFBundleShortVersionString"] as? String == version else {
                throw Problem(L("Das Update enthält eine andere App oder Version.", "The update contains a different app or version."))
            }
            return staged
        } catch {
            try? files.removeItem(at: directory)
            throw error
        }
    }

    func commit(_ staged: URL, launch: (URL) throws -> Void) throws {
        guard !snapshotMode else { throw CancellationError() }
        guard Self.fileNumber(app) == original else {
            throw Problem(L("Stoker wurde während des Updates verschoben oder ersetzt.", "Stoker was moved or replaced during the update."))
        }
        try verifyApp(app)
        try verifyApp(staged)
        try Self.replace(app, with: staged, launch: launch)
        cleanup(staged)
    }

    private func cleanup(_ staged: URL) {
        let directory = staged.deletingLastPathComponent()
        guard !snapshotMode, directory.lastPathComponent.hasPrefix(".stoker-update-"),
              directory.deletingLastPathComponent().path == app.deletingLastPathComponent().path else { return }
        try? FileManager.default.removeItem(at: directory)
    }

    func discard(_ staged: URL) {
        // Preserve the original if both launch and rollback failed.
        guard !snapshotMode, let number = Self.fileNumber(staged), number != original else { return }
        cleanup(staged)
    }

    static func replace(_ app: URL, with staged: URL, launch: (URL) throws -> Void) throws {
        guard !snapshotMode else { throw CancellationError() }
        func swap() throws {
            guard renamex_np(app.path, staged.path, UInt32(RENAME_SWAP)) == 0 else {
                throw Problem(L("Stoker konnte die Apps nicht austauschen.", "Stoker could not swap the apps."))
            }
        }
        try swap()
        do {
            try launch(app)
        } catch {
            try swap()
            throw error
        }
    }
}
