import AppKit

struct XcodeApplication {
    let url: URL
    let icon: NSImage

    @MainActor static func installed() -> Self? {
        let workspace = NSWorkspace.shared
        guard let url = workspace.urlForApplication(withBundleIdentifier: "com.apple.dt.Xcode"),
              let executable = Bundle(url: url)?.executableURL,
              FileManager.default.isExecutableFile(atPath: executable.path) else { return nil }
        return Self(url: url, icon: workspace.icon(forFile: url.path))
    }
}

@MainActor
extension Desk {
    var xcodeForSelection: XcodeApplication? {
        isReadOnly ? nil : xcode
    }

    var xcodeActionTitle: String {
        needsXcodeCopy ? L("In Xcode öffnen (Kopie)", "Open in Xcode (Copy)") : L("In Xcode öffnen", "Open in Xcode")
    }

    var needsXcodeCopy: Bool {
        guard let job = selected, !job.readOnly else { return false }
        return dirty || temporary || job.homebrew?.source == job.url
    }

    func openInXcode() {
        guard !snapshotMode, let app = xcodeForSelection, let id = choice else { return }
        Task {
            guard choice == id else { return }
            do {
                try await sendToXcode(app) { file, application in
                    _ = try await NSWorkspace.shared.open([file], withApplicationAt: application, configuration: .init())
                }
            } catch {
                xcode = XcodeApplication.installed()
                alert(error.localizedDescription, L("Öffnen in Xcode fehlgeschlagen", "Couldn’t Open in Xcode"))
            }
        }
    }

    // Only saved, unprotected definitions are handed off in place. Never use
    // a filtered preview, a Homebrew package path or an unsaved draft's destination.
    func sendToXcode(_ app: XcodeApplication, temporaryDirectory: URL = FileManager.default.temporaryDirectory,
                     open: (URL, URL) async throws -> Void) async throws {
        guard let job = selected else { throw Problem(L("Wähle zuerst einen Dienst.", "Select a service first.")) }
        guard !job.readOnly else { throw Problem(L("Schreibgeschützte Dienste lassen sich nicht in Xcode öffnen.", "Read-only services cannot be opened in Xcode.")) }
        let fm = FileManager.default
        if !needsXcodeCopy {
            guard job.url.isFileURL, fm.isReadableFile(atPath: job.url.path),
                  (try? job.url.resolvingSymlinksInPath().resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true else {
                throw Problem(L("Die Dienstdatei ist nicht mehr lesbar. Bitte aktualisiere die Liste.", "The service file can no longer be read. Refresh the list."))
            }
            try await open(job.url, app.url)
            return
        }

        let data = try Disk.xml(draft)
        let directory = temporaryDirectory.appendingPathComponent("Stoker-" + UUID().uuidString, isDirectory: true)
        let name = job.url.deletingPathExtension().lastPathComponent
        let file = directory.appendingPathComponent((name.utf8.count <= 220 ? name : L("Dienst", "Service")) + L(" – Kopie.plist", " – Copy.plist"))
        try fm.createDirectory(at: directory, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        do {
            try data.write(to: file, options: .withoutOverwriting)
            try await open(file, app.url)
            message(L("Xcode hat eine temporäre Kopie geöffnet. Änderungen bleiben in der Kopie.", "Xcode opened a temporary copy. Any changes apply only to the copy."))
        } catch {
            try? fm.removeItem(at: directory)
            throw error
        }
    }
}
