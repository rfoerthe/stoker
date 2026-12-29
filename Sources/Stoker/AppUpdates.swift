import SwiftUI
import Observation

@MainActor @Observable
final class AppUpdates {
    static let shared = AppUpdates()

    let current: String
    private let defaults: UserDefaults
    private let fetch: () async throws -> [UpdateRelease]
    private var releases: [UpdateRelease]?
    private var installer: UpdateInstaller?
    private var pending: URL?
    private var dismissed: String?
    private var simulated = false
    private(set) var checking = false
    private(set) var installing = false
    private(set) var failed = false
    private(set) var lastCheck: Date?
    private(set) var offer: UpdateOffer?

    var automatic: Bool {
        didSet {
            guard !snapshotMode else { return }
            defaults.set(automatic, forKey: "updateAutoCheck")
            if automatic { check() }
        }
    }
    var betas: Bool {
        didSet {
            guard !snapshotMode else { return }
            defaults.set(betas, forKey: "updateIncludeBeta")
            selectRelease()
            if automatic { check() }
        }
    }
    var notesBefore: Bool {
        didSet { if !snapshotMode { defaults.set(notesBefore, forKey: "updateNotesBefore") } }
    }
    var notesAfter: Bool {
        didSet { if !snapshotMode { defaults.set(notesAfter, forKey: "updateNotesAfter") } }
    }

    init(defaults: UserDefaults = .standard,
         current: String = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "",
         fetch: @escaping () async throws -> [UpdateRelease] = UpdateDownload.releases) {
        self.defaults = defaults
        self.current = current
        self.fetch = fetch
        automatic = defaults.object(forKey: "updateAutoCheck") as? Bool ?? true
        betas = defaults.object(forKey: "updateIncludeBeta") as? Bool ?? (UpdateVersion(current)?.isBeta == true)
        notesBefore = defaults.object(forKey: "updateNotesBefore") as? Bool ?? true
        notesAfter = defaults.object(forKey: "updateNotesAfter") as? Bool ?? true
        lastCheck = defaults.object(forKey: "updateLastCheck") as? Date
    }

    var checkedThisSession: Bool { releases != nil }
    var busy: Bool { checking || installing }
    var canInstall: Bool { installer != nil || simulated }
    var showBanner: Bool { offer != nil && (installing || offer?.release.name != dismissed) }

    func dismiss() { dismissed = offer?.release.name }

    func start() {
        #if DEBUG
        if let version = ProcessInfo.processInfo.environment["STOKER_SIMULATE_UPDATE"],
           let parsed = UpdateVersion(version) {
            simulated = true
            let release = UpdateRelease(tagName: "v" + version, draft: false, prerelease: parsed.isBeta, body: nil, assets: [])
            let asset = UpdateRelease.Asset(name: "", browserDownloadUrl: "", size: 0)
            offer = UpdateOffer(release: release, beta: parsed.isBeta, notes: "", image: asset, checksum: asset)
            return
        }
        #endif
        guard !snapshotMode else { return }
        if let notes = takeNotes() {
            showNotes(version: current, text: notes, confirm: false)
        }
        checkAutomatically()
        Timer.scheduledTimer(withTimeInterval: 3600, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.checkAutomatically() }
        }
    }

    func checkAutomatically() {
        if automatic { check() }
    }

    func check() {
        guard !snapshotMode, !busy, !simulated else { return }
        checking = true
        Task {
            defer { checking = false }
            do {
                let result = try await fetch()
                let app = Bundle.main.bundleURL
                installer = await Task.detached { UpdateInstaller.installed(at: app) }.value
                releases = result
                selectRelease()
                failed = false
                lastCheck = Date()
                defaults.set(lastCheck, forKey: "updateLastCheck")
            } catch {
                // A failed background check must not hide a known update.
                failed = true
            }
        }
    }

    private func selectRelease() {
        guard let releases else { return }
        offer = UpdateOffer.latest(in: releases, current: current, betas: betas)
    }

    func install() {
        guard !snapshotMode, !busy, let offer else { return }
        guard canInstall else {
            if let url = URL(string: offer.release.page) { NSWorkspace.shared.open(url) }
            return
        }
        installing = true
        let shown = notesBefore
        if shown && !showNotes(version: offer.release.name, text: offer.notes, confirm: true) {
            installing = false
            return
        }
        guard let installer, !simulated else { installing = false; return }
        Task {
            defer { installing = false }
            do {
                let staged = try await UpdateDownload.prepare(offer, installer: installer)
                pending = staged
                if notesAfter && !shown && !offer.notes.isEmpty {
                    defaults.set(["version": offer.release.name, "text": offer.notes], forKey: "updatePendingNotes")
                }
                NSApp.terminate(nil)
                // terminate returns if a workspace vetoes the restart.
                defaults.removeObject(forKey: "updatePendingNotes")
                pending = nil
                installer.discard(staged)
            } catch {
                report(error)
            }
        }
    }

    var preparing: Bool { installing && pending == nil }

    // Called only after all windows have agreed to quit.
    func finishInstallation() -> Bool {
        guard !snapshotMode, let pending, let installer else { return true }
        do {
            try installer.commit(pending) { app in
                _ = try Services.run("/usr/bin/open", ["-n", app.path])
            }
            return true
        } catch {
            report(error)
            return false
        }
    }

    func takeNotes() -> String? {
        guard !snapshotMode, let saved = defaults.dictionary(forKey: "updatePendingNotes") else { return nil }
        defaults.removeObject(forKey: "updatePendingNotes")
        guard notesAfter, saved["version"] as? String == current else { return nil }
        return saved["text"] as? String
    }

    private func report(_ error: Error) {
        guard !snapshotMode else { return }
        let alert = NSAlert()
        alert.messageText = L("Update fehlgeschlagen", "Update Failed")
        alert.informativeText = (error as? Problem)?.localizedDescription ??
            L("Stoker konnte das Update nicht laden, prüfen oder starten. Versuche es erneut oder lade die Version auf GitHub.",
              "Stoker couldn’t download, verify or launch the update. Try again or download the release from GitHub.")
        if let offer, let url = URL(string: offer.release.page) {
            alert.addButton(withTitle: L("Schließen", "Close"))
            alert.addButton(withTitle: L("Auf GitHub ansehen", "View on GitHub"))
            if alert.runModal() == .alertSecondButtonReturn { NSWorkspace.shared.open(url) }
        } else {
            alert.runModal()
        }
    }

    @discardableResult
    private func showNotes(version: String, text: String, confirm: Bool) -> Bool {
        guard !snapshotMode else { return false }
        let alert = NSAlert()
        alert.messageText = L("Neu in Stoker \(version)", "What’s New in Stoker \(version)")
        if confirm {
            alert.informativeText = L("Stoker wird nach der Installation neu gestartet.", "Stoker will restart after installation.")
            alert.addButton(withTitle: L("Jetzt aktualisieren", "Update Now"))
            alert.addButton(withTitle: L("Später", "Later"))
        }
        if !text.isEmpty {
            let notes = ScrollView {
                MarkdownAnswer(document: AssistantMarkdown(text)).padding(12)
            }.frame(width: 440, height: 260)
            let host = NSHostingView(rootView: notes)
            host.frame.size = host.fittingSize
            alert.accessoryView = host
        }
        return alert.runModal() == .alertFirstButtonReturn
    }
}
