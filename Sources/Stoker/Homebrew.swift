import Foundation

/// A formula's opt path identifies the service across upgrades. The installed
/// LaunchAgent can disappear on "brew services stop", so it cannot hold the
/// only copy of a user's edits or be the input file to a restart.
struct HomebrewService {
    let source: URL
    let executable: URL
    let formula: String
    let label: String
    let configuration: URL

    static var storage: URL {
        appDataFolder.appendingPathComponent("Homebrew", isDirectory: true)
    }

    init?(source: URL, prefix: URL, label: String, storage: URL = Self.storage) {
        let directory = source.deletingLastPathComponent()
        let formula = directory.lastPathComponent
        guard directory.deletingLastPathComponent().path == prefix.appendingPathComponent("opt").path,
              formula.range(of: "^[A-Za-z0-9][A-Za-z0-9_.+@-]*$", options: .regularExpression) != nil,
              source.pathExtension == "plist", !label.isEmpty, !label.contains("/"),
              label.rangeOfCharacter(from: .controlCharacters) == nil else { return nil }
        self.source = source
        self.executable = prefix.appendingPathComponent("bin/brew")
        self.formula = formula
        self.label = label
        // Keep the Apple Silicon and Intel installations independent.
        configuration = storage.appendingPathComponent(prefix.lastPathComponent, isDirectory: true)
            .appendingPathComponent(formula, isDirectory: true)
            .appendingPathComponent(source.lastPathComponent)
    }

    func definition(package: Fields, agent: Service?) -> Service {
        var job = Service(url: source, domain: .brew, plist: package, homebrew: self)
        if FileManager.default.fileExists(atPath: configuration.path) {
            job.url = configuration
            do {
                job.plist = try readConfiguration()
            } catch {
                job.error = error.localizedDescription
                job.plist = [:]
            }
        } else if let agent, agent.domain == .user, agent.error == nil,
                  agent.plist["Label"] as? String == label, !agent.readOnly {
            job.url = agent.url
            job.plist = agent.plist
        }
        return job
    }

    private func readConfiguration() throws -> Fields {
        try checkLocation()
        let info = try configuration.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
        guard info.isRegularFile == true, info.isSymbolicLink != true, (info.fileSize ?? 0) <= 16_777_216,
              let fields = try PropertyListSerialization.propertyList(
                from: Data(contentsOf: configuration), format: nil
              ) as? Fields, fields["Label"] as? String == label else {
            throw Problem(L("Die persönliche Homebrew-Definition ist ungültig oder gehört zu einem anderen Dienst.", "Your personal Homebrew definition is invalid or belongs to a different service."))
        }
        return fields
    }

    private func checkLocation() throws {
        // Never follow a redirected configuration directory into a package.
        let target = configuration.standardizedFileURL
        guard target.resolvingSymlinksInPath().path == target.path else {
            throw Problem(L("Die persönliche Homebrew-Definition darf nicht über eine Verknüpfung erreichbar sein.", "Your personal Homebrew definition must not use a symbolic link."))
        }
    }

    func save(_ job: Service, previous: Data?) throws {
        guard job.plist["Label"] as? String == label else {
            throw Problem(L("Homebrew gibt die Kennung „\(label)“ vor. Für eine andere Kennung kannst du den Dienst duplizieren.", "Homebrew requires the label “\(label)”. To use a different label, duplicate the service."))
        }
        let replacing = job.url == configuration
        guard let previous, (try? Data(contentsOf: job.url)) == previous,
              replacing == FileManager.default.fileExists(atPath: configuration.path) else {
            throw Problem(L("Die Dienstdatei wurde außerhalb der App geändert. Bitte lade sie erneut.", "The service file changed outside the app. Reload it to continue."))
        }
        let data = try Disk.xml(job.plist)
        guard data.count <= 16_777_216 else { throw Problem(L("Diese Datei ist größer als 16 MB.", "This file is larger than 16 MB.")) }
        try checkLocation()
        try Disk.write(data, url: configuration, domain: .user, replacing: replacing)
    }

    func perform(_ action: ServiceAction, using file: URL, run: (String, [String]) throws -> String) throws {
        let command: String
        switch action {
        case .load: command = "start"
        case .unload: command = "stop"
        case .reload: command = "restart"
        default: throw Problem(L("Diese Aktion gehört nicht zur Homebrew-Dienstverwaltung.", "Homebrew doesn’t support this service action."))
        }
        var arguments = ["services", command, formula]
        if action != .unload && file == configuration {
            _ = try readConfiguration()
            arguments.append("--file=" + configuration.path)
        }
        _ = try run(executable.path, arguments)
    }
}
