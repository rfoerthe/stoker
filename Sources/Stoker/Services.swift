import Foundation

/// Templates and personal Homebrew definitions live here. Moving this folder
/// would make existing ones disappear from the app.
let appDataFolder = FileManager.default.homeDirectoryForCurrentUser
    .appendingPathComponent("Library/Application Support/Stoker", isDirectory: true)

enum Domain: String, CaseIterable, Identifiable {
    case user, globalAgent, globalDaemon, systemAgent, systemDaemon, server, brew
    case customAgent, customDaemon, templates

    var id: String { rawValue }
    var title: String {
        switch self {
        case .user: return L("Benutzeragenten", "User Agents")
        case .globalAgent: return L("Globale Agenten", "Global Agents")
        case .globalDaemon: return L("Globale Daemons", "Global Daemons")
        case .systemAgent: return L("Systemagenten", "System Agents")
        case .systemDaemon: return L("Systemdaemons", "System Daemons")
        case .server: return L("Server-Daemons", "Server Daemons")
        case .brew: return "Homebrew"
        case .customAgent: return L("Eigene Agenten", "Custom Agents")
        case .customDaemon: return L("Eigene Daemons", "Custom Daemons")
        case .templates: return L("Vorlagen", "Templates")
        }
    }

    var symbol: String {
        switch self {
        case .user: return "person"
        case .globalAgent: return "person.2"
        case .globalDaemon: return "server.rack"
        case .systemAgent: return "desktopcomputer"
        case .systemDaemon: return "cpu"
        case .server: return "externaldrive.connected.to.line.below"
        case .brew: return "shippingbox"
        case .customAgent: return "folder"
        case .customDaemon: return "folder.badge.gearshape"
        case .templates: return "doc.on.doc"
        }
    }

    var directory: URL? {
        let home = FileManager.default.homeDirectoryForCurrentUser
        switch self {
        case .user: return home.appendingPathComponent("Library/LaunchAgents", isDirectory: true)
        case .globalAgent: return URL(fileURLWithPath: "/Library/LaunchAgents", isDirectory: true)
        case .globalDaemon: return URL(fileURLWithPath: "/Library/LaunchDaemons", isDirectory: true)
        case .systemAgent: return URL(fileURLWithPath: "/System/Library/LaunchAgents", isDirectory: true)
        case .systemDaemon: return URL(fileURLWithPath: "/System/Library/LaunchDaemons", isDirectory: true)
        case .server: return URL(fileURLWithPath: "/Applications/Server.app/Contents/ServerRoot/System/Library/LaunchDaemons", isDirectory: true)
        case .templates: return appDataFolder.appendingPathComponent("Templates", isDirectory: true)
        case .brew: return Services.brewPrefixes.first?.appendingPathComponent("opt", isDirectory: true)
        case .customAgent, .customDaemon: return nil
        }
    }

    var daemon: Bool { [.globalDaemon, .systemDaemon, .customDaemon, .server].contains(self) }
    // These directories are never direct write or creation targets.
    // Homebrew services instead have an editable, per-user configuration.
    var readOnly: Bool { [.systemAgent, .systemDaemon, .server, .brew].contains(self) }
    fileprivate var target: String { daemon ? "system" : "gui/\(getuid())" }
}

struct Service: Identifiable {
    var url: URL
    var domain: Domain
    var plist: [String: Any]
    var error: String? = nil
    var loaded = false
    var pid: Int? = nil
    var exitCode: Int? = nil
    var overrideDisabled: Bool? = nil
    var overrideKnown = true
    var statusKnown = true
    var paused = false
    var stoppedByUser = false
    var backgroundDisabled: Bool? = nil
    var runtimeTarget: String? = nil
    var homebrew: HomebrewService? = nil

    var id: String { (homebrew?.source ?? url).path }
    var hasRunningProcess: Bool { statusKnown && loaded && (pid ?? 0) > 0 }
    var label: String {
        if let name = plist["Label"] as? String, !name.isEmpty { return name }
        return url.deletingPathExtension().lastPathComponent
    }
    var protection: DefinitionProtection? {
        switch domain {
        case .brew:
            if error != nil { return .invalidHomebrew }
            return homebrew == nil ? .unassignedHomebrew : nil
        case .server: return .server
        case .systemAgent, .systemDaemon: return .system
        default: return DefinitionProtection.at(url)
        }
    }
    var readOnly: Bool { protection != nil }
    var canDuplicate: Bool { error == nil || !readOnly }
    var canRenameOrDelete: Bool { domain != .brew && !readOnly }
    // Without an explicit macOS override the saved file determines the policy.
    var systemEnabled: Bool { !(overrideDisabled ?? disabledInFile) }
    var enabled: Bool { backgroundDisabled != true && systemEnabled }
    var activationConflict: Bool {
        overrideKnown && overrideDisabled.map { $0 != disabledInFile } == true
    }
    var runtime: String {
        if domain == .templates { return "Vorlage" }
        guard statusKnown else { return "Unbekannt" }
        guard loaded else { return "Nicht geladen" }
        if let pid, pid > 0 { return paused ? "Pausiert" : "Läuft" }
        if stoppedByUser { return "Gestoppt" }
        if let exitCode, exitCode != 0 { return exitCode < 0 ? "Signal" : "Fehler" }
        return "Bereit"
    }
}

enum ServiceAction: String, CaseIterable {
    case load, unload, start, stop, restart, reload, enable, disable, pause, resume

    var title: String {
        switch self {
        case .load: return L("Laden", "Load")
        case .unload: return L("Entladen", "Unload")
        case .start: return L("Starten", "Start")
        case .stop: return L("Stoppen", "Stop")
        case .restart: return L("Neu starten", "Restart")
        case .reload: return L("Neu laden", "Reload")
        case .enable: return L("Aktivieren", "Enable")
        case .disable: return L("Deaktivieren", "Disable")
        case .pause: return L("Pausieren", "Pause")
        case .resume: return L("Fortsetzen", "Resume")
        }
    }
}

enum SaveMode {
    case only, apply, start, unload

    func transition(for job: Service) -> ServiceAction? {
        switch self {
        case .only: return nil
        case .unload: return .unload
        case .apply, .start: return job.loaded ? .reload : .load
        }
    }
}

enum SaveOutcome: Equatable {
    case saved
    case savedButNotApplied(String)
}

private struct ServiceFailure: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}

enum Services {
    fileprivate static var brewPrefixes: [URL] {
        ["/opt/homebrew", "/usr/local"].compactMap { path in
            guard FileManager.default.isExecutableFile(atPath: path + "/bin/brew") else { return nil }
            return URL(fileURLWithPath: path, isDirectory: true)
        }
    }

    private struct Status {
        let domain: String
        let pid: Int?
        let code: Int?
    }

    // One launchd snapshot per namespace. A PID of zero means loaded but currently idle.
    private static func statuses(_ target: String) -> [String: Status]? {
        guard let output = try? run("/bin/launchctl", ["print", target]) else { return nil }
        var rows: [String: Status] = [:]
        var inServices = false
        for line in output.split(separator: "\n") {
            if !inServices {
                inServices = line.trimmingCharacters(in: .whitespaces) == "services = {"
                continue
            }
            if line.trimmingCharacters(in: .whitespaces) == "}" { return rows }
            let fields = line.split(maxSplits: 2, whereSeparator: \.isWhitespace)
            guard fields.count == 3, let value = Int(fields[0]) else { continue }
            let key = fields[2].trimmingCharacters(in: .whitespaces)
            rows[key] = Status(domain: target, pid: value > 0 ? value : nil, code: Int(fields[1]))
        }
        return nil
    }

    private static func overrides(_ target: String) -> [String: Bool]? {
        guard let output = try? run("/bin/launchctl", ["print-disabled", target]) else { return nil }
        var result: [String: Bool] = [:]
        for line in output.split(separator: "\n") {
            let pair = line.components(separatedBy: "=>")
            guard pair.count == 2 else { continue }
            let label = pair[0].trimmingCharacters(in: .whitespaces).trimmingCharacters(in: CharacterSet(charactersIn: "\""))
            switch pair[1].trimmingCharacters(in: .whitespaces).lowercased() {
            case "disabled", "true", "1": result[label] = true
            case "enabled", "false", "0": result[label] = false
            default: break
            }
        }
        return result
    }

    private static func pausedPIDs() -> Set<Int> {
        guard let output = try? run("/bin/ps", ["-axo", "pid=,state="]) else { return [] }
        return Set(output.split(separator: "\n").compactMap { row -> Int? in
            let fields = row.split(whereSeparator: \.isWhitespace)
            return fields.count == 2 && fields[1].first == "T" ? Int(fields[0]) : nil
        })
    }

    static func scan(customAgents: [URL], customDaemons: [URL]) -> [Service] {
        let fm = FileManager.default
        let user = "user/\(getuid())"
        let gui = Domain.user.target
        let system = statuses("system")
        let session = statuses(gui)
        let background = statuses(user)
        let agents = (session ?? [:]).merging(background ?? [:]) { first, _ in first }
        let systemOverrides = overrides("system")
        let sessionOverrides = overrides(gui)
        let backgroundOverrides = overrides(user)
        let suspended = pausedPIDs()
        let hideNonPlist = UserDefaults.standard.object(forKey: "hideNonPlist") as? Bool ?? true
        var seen = Set<String>()
        var result: [Service] = []

        func files(_ directory: URL) -> [URL] {
            (try? fm.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey],
                                         options: [.skipsHiddenFiles])) ?? []
        }

        func add(_ url: URL, _ domain: Domain, explicit: Bool = false, brewPrefix: URL? = nil) {
            guard url.isFileURL, !seen.contains(url.path) else { return }
            if !explicit && (hideNonPlist || domain == .brew) && url.pathExtension.lowercased() != "plist" { return }
            var item = Service(url: url, domain: domain, plist: [:])
            do {
                let info = try url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey, .isSymbolicLinkKey])
                if info.isSymbolicLink == true {
                    let target = try url.resolvingSymlinksInPath().resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
                    guard target.isRegularFile == true, (target.fileSize ?? 0) <= 16_777_216 else { return }
                } else {
                    if info.isRegularFile == false { return }
                    if (info.fileSize ?? 0) > 16_777_216 { throw ServiceFailure(L("Diese Datei ist größer als 16 MB.", "This file is larger than 16 MB.")) }
                }
                let data = try Data(contentsOf: url)
                let object = try PropertyListSerialization.propertyList(from: data, options: [], format: nil)
                guard let plist = object as? [String: Any] else { throw ServiceFailure(L("Das Stammobjekt muss ein Wörterbuch sein.", "The root object must be a dictionary.")) }
                item.plist = plist
                if let brewPrefix, let label = plist["Label"] as? String,
                   let brew = HomebrewService(source: url, prefix: brewPrefix, label: label) {
                    let agent = result.first {
                        $0.domain == .user && $0.label == label &&
                            ($0.url.lastPathComponent == url.lastPathComponent || $0.url.lastPathComponent == label + ".plist")
                    }
                    item = brew.definition(package: plist, agent: agent)
                }
            } catch {
                if domain == .brew { return }
                item.error = error.localizedDescription
            }
            if domain != .templates {
                let status = domain.daemon ? system?[item.label] : agents[item.label]
                item.loaded = status != nil
                item.statusKnown = status != nil || (domain.daemon ? system != nil : session != nil)
                item.pid = status?.pid
                item.paused = status?.pid.map { suspended.contains($0) } ?? false
                item.exitCode = status?.code
                item.runtimeTarget = status?.domain
                if domain.daemon {
                    item.overrideKnown = systemOverrides != nil
                    item.overrideDisabled = systemOverrides?[item.label]
                } else {
                    // Prefer the domain we would send the command to. An idle
                    // agent can also have a saved entry in the other user domain.
                    let inBackground = status?.domain == user
                    let policy = inBackground ? backgroundOverrides : sessionOverrides
                    let fallback = inBackground ? sessionOverrides : backgroundOverrides
                    item.overrideDisabled = policy?[item.label] ?? fallback?[item.label]
                    item.overrideKnown = policy != nil
                }
            }
            seen.insert(url.path)
            result.append(item)
        }

        for domain in Domain.allCases {
            switch domain {
            case .customAgent, .customDaemon:
                for url in domain == .customAgent ? customAgents : customDaemons {
                    if (try? url.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true {
                        for file in files(url) { add(file, domain) }
                    } else {
                        add(url, domain, explicit: true)
                    }
                }
            case .brew:
                for prefix in brewPrefixes {
                    let opt = prefix.appendingPathComponent("opt")
                    for formula in files(opt) {
                        // opt entries point into versioned Cellar directories. Enumerate
                        // the real folder, keeping the stable opt path for display and actions.
                        let resolved = formula.resolvingSymlinksInPath()
                        let canonical = resolved.deletingLastPathComponent().lastPathComponent
                        if canonical != formula.lastPathComponent && fm.fileExists(atPath: opt.appendingPathComponent(canonical).path) { continue }
                        for file in files(resolved) where file.lastPathComponent.hasPrefix("homebrew.mxcl.") || file.lastPathComponent.hasPrefix("sh.brew.") {
                            add(formula.appendingPathComponent(file.lastPathComponent), .brew, brewPrefix: prefix)
                        }
                    }
                }
            default:
                if let root = domain.directory {
                    for url in files(root) { add(url, domain) }
                }
            }
        }

        // Applications can supply additional read-only service definitions.
        let sources = [URL(fileURLWithPath: "/Applications"), fm.homeDirectoryForCurrentUser.appendingPathComponent("Applications")]
        for root in sources {
            for app in files(root) where app.pathExtension == "app" {
                for domain in [Domain.globalAgent, .globalDaemon] {
                    let subpath = domain.daemon ? "Contents/Library/LaunchDaemons" : "Contents/Library/LaunchAgents"
                    for file in files(app.appendingPathComponent(subpath)) where file.pathExtension == "plist" {
                        add(file, domain)
                    }
                }
            }
        }
        return result
    }

    // Background Task Management is a separate permissioned query. Never run this on startup.
    static func readBackgroundItems() throws -> [String: Bool] {
        let output = try run("/usr/bin/sfltool", ["dumpbtm"])
        var result: [String: Bool] = [:]
        var identifier: String?
        var fileLabel: String?
        var disabled: Bool?
        func finish() {
            if let disabled {
                if let identifier, !identifier.isEmpty { result[identifier] = disabled }
                if let fileLabel { result[fileLabel] = disabled }
            }
            identifier = nil
            fileLabel = nil
            disabled = nil
        }
        for row in output.components(separatedBy: .newlines) {
            let line = row.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("#") || line.hasPrefix("UUID:") {
                finish()
            } else if line.hasPrefix("Identifier:") {
                identifier = String(line.dropFirst(11)).trimmingCharacters(in: .whitespaces)
            } else if line.hasPrefix("URL:"), let url = URL(string: String(line.dropFirst(4)).trimmingCharacters(in: .whitespaces)), url.pathExtension == "plist" {
                fileLabel = url.deletingPathExtension().lastPathComponent
            } else if line.hasPrefix("Disposition:"), line.contains("[") {
                let flags = Set(line.lowercased().split { !$0.isLetter }.map(String.init))
                disabled = !flags.contains("enabled") || !flags.contains("allowed")
            }
        }
        finish()
        if result.isEmpty {
            throw ServiceFailure(L("Hintergrundobjekte konnten nicht gelesen werden. Bitte prüfe die Zugriffsrechte in den Systemeinstellungen.", "Couldn’t read background items. Check access permissions in System Settings."))
        }
        return result
    }

    static func canManage(_ job: Service) -> Bool {
        guard job.domain != .templates, !job.readOnly,
              job.error == nil, let label = job.plist["Label"] as? String else { return false }
        return !label.isEmpty && !label.contains("/") && label.rangeOfCharacter(from: .controlCharacters) == nil
    }

    private static func target(_ job: Service) throws -> String {
        guard let label = job.plist["Label"] as? String, !label.isEmpty, !label.contains("/"),
              label.rangeOfCharacter(from: .controlCharacters) == nil else {
            throw ServiceFailure(L("Die Kennung des Dienstes ist ungültig.", "The service label is invalid."))
        }
        let base = job.domain.daemon ? "system" : job.runtimeTarget == "user/\(getuid())" ? "user/\(getuid())" : job.domain.target
        return base + "/" + label
    }

    static func inspect(_ job: Service) throws -> String {
        guard job.domain != .templates else { throw ServiceFailure(L("Vorlagen haben keinen Laufzeitstatus.", "Templates have no runtime status.")) }
        return try run("/bin/launchctl", ["print", try target(job)])
    }

    static func execute(_ action: ServiceAction, on job: Service) throws {
        if let reason = job.restriction(for: action) { throw ServiceFailure(reason) }

        if let brew = job.homebrew, [.load, .unload, .reload].contains(action) {
            return try brew.perform(action, using: job.url, run: run)
        }

        if action == .start && !job.loaded && job.domain == .brew {
            try execute(.load, on: job)
        }
        let name = try target(job)
        let commands: [[String]]
        switch action {
        case .load, .reload:
            return try runTransition(activationScript(for: job), on: job)
        case .start where !job.loaded && job.domain != .brew:
            return try runTransition(activationScript(for: job, start: true), on: job)
        case .unload:
            return try runTransition(unloadScript(for: job), on: job)
        case .start: commands = [["kickstart", name]]
        case .restart: commands = [["kickstart", "-k", name]]
        case .enable: commands = [["enable", name]]
        case .disable: commands = [["disable", name]]
        case .stop: return try runTransition(stopScript(for: job), on: job)
        case .pause: return try signal(.pause, on: job)
        case .resume: return try signal(.resume, on: job)
        }
        try launch(commands, elevated: job.domain.daemon)
    }

    private static func runTransition(_ script: String, on job: Service) throws {
        if job.domain.daemon { _ = try authorize(script) }
        else { _ = try run("/bin/sh", ["-c", script]) }
    }

    // Let launchd manage shutdown and the job's exit timeout. Both "list" and
    // "stop" take a label and resolve it in the caller's launchd domain. Check
    // the instance after authorization so we don't target a replacement process.
    static func stopScript(for job: Service) throws -> String {
        guard canManage(job), job.hasRunningProcess, let pid = job.pid,
              !job.label.hasPrefix("-") else {
            throw ServiceFailure(L("Für diesen Dienst ist kein stoppbarer Prozess bekannt.", "No process is available to stop for this service."))
        }
        return """
        set -eu
        set -o pipefail
        label=\(quoted(job.label))
        current=$(/bin/launchctl list "$label" | /usr/bin/awk '
            $1 == "\\"PID\\"" && $2 == "=" && $3 ~ /^[0-9]+;?$/ { sub(/;$/, "", $3); print $3 }
        ')
        if [ "$current" != "\(pid)" ]; then
            /usr/bin/printf '%s\\n' \(quoted(L("Der angezeigte Prozess ist nicht mehr eindeutig zugeordnet. Bitte prüfe den aktuellen Status.", "The displayed process can no longer be identified reliably. Check the current status."))) >&2
            exit 1
        fi
        /bin/launchctl stop "$label"
        """
    }

    private static func transitionHeader(for job: Service) throws -> String {
        guard canManage(job), job.domain != .brew, job.url.isFileURL else {
            throw ServiceFailure(L("Diese Definition kann nicht geladen oder entladen werden.", "This definition cannot be loaded or unloaded."))
        }
        return """
        set -eu
        service=\(quoted(try target(job)))
        fail() { /usr/bin/printf '%s\\n' "$1" >&2; exit 1; }
        """
    }

    // bootout may return before launchd releases the label. Newer systems
    // support --wait; cap that wait and poll the exact target on older Macs.
    private static var unloadAndWait: String {
        let timeout = L("Das Entladen dauert zu lange. Bitte den Status prüfen.", "Unloading is taking too long. Check the service status.")
        return """
        if [ -x /usr/bin/timeout ] && /bin/launchctl help bootout 2>&1 | /usr/bin/grep -q -e '--wait'; then
            /usr/bin/timeout -f -k 2 45 /bin/launchctl bootout --wait "$service" || {
                code=$?
                case "$code" in
                    113) ;; # already absent
                    124|137) fail "\(timeout)" ;;
                    *) fail "\(L("Der bisherige Dienst konnte nicht entladen werden (Code $code).", "Could not unload the existing service (code $code)."))" ;;
                esac
            }
        else
            /bin/launchctl bootout "$service" || {
                code=$?
                [ "$code" = 113 ] || fail "\(L("Entladen fehlgeschlagen (Code $code).", "Unload failed (code $code)."))"
            }
            remaining=180
            while :; do
                /bin/launchctl print "$service" >/dev/null 2>&1 || {
                    code=$?
                    if [ "$code" = 113 ]; then break; fi
                    fail "\(L("Der Ladestatus konnte nicht geprüft werden (Code $code).", "Could not check the load status (code $code)."))"
                }
                [ "$remaining" -gt 0 ] || fail "\(timeout)"
                remaining=$((remaining - 1))
                /bin/sleep 0.25
            done
        fi
        """
    }

    static func unloadScript(for job: Service) throws -> String {
        try transitionHeader(for: job) + "\n" + unloadAndWait
    }

    static func activationScript(for job: Service, start: Bool = false) throws -> String {
        if let reason = job.loadRestriction { throw ServiceFailure(reason) }
        let preparation = try job.loaded ? unloadScript(for: job) : transitionHeader(for: job)
        let domain = String(try target(job).dropLast(job.label.count + 1))
        let kickstart = start ? """
        /bin/launchctl kickstart "$service" || fail "\(L("Der Dienst wurde geladen, konnte aber nicht gestartet werden.", "The service loaded but could not be started."))"
        """ : ""
        return """
        \(preparation)
        domain=\(quoted(domain))
        file=\(quoted(job.url.path))
        for delay in 0 0.25 0.5 1 2 2; do
            if [ "$delay" != 0 ]; then /bin/sleep "$delay"; fi
            if detail=$(/bin/launchctl bootstrap "$domain" "$file" 2>&1); then
                code=0
                break
            else
                code=$?
            fi
            case "$code" in 5|37) ;; *) break ;; esac
        done
        [ "$code" = 0 ] || fail "\(L("Laden fehlgeschlagen (Code $code). $detail", "Load failed (code $code). $detail"))"
        \(kickstart)
        """
    }

    static func signal(_ signal: ProcessSignal, on job: Service) throws {
        try runTransition(signalScript(signal, on: job), on: job)
    }

    // Check the PID in the exact launchd domain after any authorization prompt.
    // Only the service's own PID counts, never entries in nested dictionaries.
    static func signalScript(_ signal: ProcessSignal, on job: Service) throws -> String {
        if let reason = job.restriction(for: .stop) { throw ServiceFailure(reason) }
        guard let pid = job.pid else { throw ServiceFailure(L("Es läuft kein Prozess.", "No process is running.")) }
        return """
        set -eu
        set -o pipefail
        service=\(quoted(try target(job)))
        current=$(/bin/launchctl print "$service" | /usr/bin/awk '
            /^\\tpid[[:space:]]/ && NF == 3 && $2 == "=" && $3 ~ /^[0-9]+$/ { print $3 }
        ')
        if [ "$current" != "\(pid)" ]; then
            /usr/bin/printf '%s\\n' \(quoted(L("Der Prozess hat sich geändert. Bitte prüfe die PID erneut.", "The process has changed. Check the PID again."))) >&2
            exit 1
        fi
        /bin/launchctl kill \(signal.id) "$service"
        """
    }

    private static func launch(_ commands: [[String]], elevated: Bool) throws {
        if elevated {
            let script = commands.map { args in
                "/bin/launchctl " + args.map(quoted).joined(separator: " ")
            }.joined(separator: " && ")
            _ = try authorize(script)
        } else {
            for args in commands { _ = try run("/bin/launchctl", args) }
        }
    }

    private static func globalURL(_ url: URL) throws -> URL {
        let file = url.standardizedFileURL
        let folder = file.deletingLastPathComponent().path
        guard file.isFileURL, ["/Library/LaunchAgents", "/Library/LaunchDaemons"].contains(folder),
              file.pathExtension == "plist", !file.lastPathComponent.hasPrefix("."),
              file.lastPathComponent.rangeOfCharacter(from: .controlCharacters) == nil,
              file.resolvingSymlinksInPath().path == file.path else {
            throw ServiceFailure(L("Es sind nur reguläre globale Dienstdateien mit der Endung .plist zulässig.", "Only regular global service files with a .plist extension are allowed."))
        }
        return file
    }

    static func installGlobal(_ data: Data, to url: URL, replacing: Bool) throws {
        _ = try authorize(installationScript(data, to: url, replacing: replacing))
    }

    // Keep write failures distinct from failures after the new file was published.
    // Only global daemons need admin rights for BOTH stages. Per-user launchctl
    // requests must stay in the GUI user's context even for global agents.
    static func save(_ job: Service, previous: Data?, mode: SaveMode,
                     admin: (String) throws -> String = authorize,
                     user: (String) throws -> String = { try run("/bin/sh", ["-c", $0]) },
                     runCommand: (String, [String]) throws -> String = run) throws -> SaveOutcome {
        guard !job.readOnly else { throw ServiceFailure(L("Diese Datei ist schreibgeschützt.", "This file is read-only.")) }
        // Check before writing or unloading, including for Homebrew.
        let action = mode.transition(for: job)
        if let action {
            if let reason = job.restriction(for: action) { throw ServiceFailure(reason) }
            if action != .unload, let reason = job.saveRestriction { throw ServiceFailure(reason) }
        }
        if let brew = job.homebrew {
            try brew.save(job, previous: previous)
            guard let action else { return .saved }
            do {
                try brew.perform(action, using: brew.configuration, run: runCommand)
                if mode == .start {
                    _ = try runCommand("/bin/launchctl", ["kickstart", try target(job)])
                }
                return .saved
            } catch {
                return .savedButNotApplied(error.localizedDescription)
            }
        }
        let data = try Disk.xml(job.plist)
        let activation: String?
        switch mode {
        case .only: activation = nil
        case .unload: activation = try unloadScript(for: job)
        case .apply, .start: activation = try activationScript(for: job, start: mode == .start)
        }
        if let previous, (try? Data(contentsOf: job.url)) != previous {
            throw ServiceFailure(L("Die Datei wurde außerhalb der App geändert. Bitte lade sie erneut.", "The file changed outside the app. Reload it to continue."))
        }
        if job.isGlobal {
            guard job.url.deletingLastPathComponent().path == job.domain.directory?.path else {
                throw ServiceFailure(L("Der Speicherort passt nicht zum Dienstbereich.", "The location doesn’t match the service domain."))
            }
            let install = try installationScript(data, to: job.url, replacing: previous != nil)
            if job.domain == .globalDaemon, let activation {
                // One macOS authorization for this specific file and service. Finish
                // the atomic installation and its cleanup before invoking launchd.
                let result = try admin("""
                set -e
                apply_changes() {
                \(activation)
                }
                (
                \(install)
                )
                set +e
                result=$(apply_changes 2>&1)
                status=$?
                if [ "$status" = 0 ]; then
                    /usr/bin/printf '%s' 'APPLIED'
                else
                    /usr/bin/printf '%s' "${result:-\(L("Der Dienststatus konnte nicht geändert werden.", "The service status could not be changed."))}"
                fi
                """)
                return result == "APPLIED" ? .saved : .savedButNotApplied(result)
            }
            _ = try admin(install)
        } else {
            try Disk.write(data, url: job.url, domain: job.domain, replacing: previous != nil)
        }
        guard let activation else { return .saved }
        do {
            if job.domain.daemon { _ = try admin(activation) }
            else { _ = try user(activation) }
            return .saved
        } catch is CancellationError {
            return .savedButNotApplied(L("Das Laden wurde abgebrochen.", "Loading was canceled."))
        } catch {
            return .savedButNotApplied(error.localizedDescription)
        }
    }

    private static func installationScript(_ data: Data, to url: URL, replacing: Bool) throws -> String {
        let file = try globalURL(url)
        guard let plist = try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
              let label = plist["Label"] as? String, !label.isEmpty else {
            throw ServiceFailure(L("Keine gültige Dienstdefinition mit Kennung.", "The service definition must be valid and include a label."))
        }
        let directory = quoted(file.deletingLastPathComponent().path)
        let target = quoted(file.path)
        // The script creates the temporary file in the protected destination directory.
        // Linking a new file without -f fails atomically if its name was taken meanwhile.
        let publish = replacing
            ? "test -f \"$file\"\n/bin/mv -fh \"$temp\" \"$file\""
            : "/bin/ln -h \"$temp\" \"$file\""
        return """
        set -eu
        dir=\(directory)
        file=\(target)
        test ! -L "$dir"
        test ! -L "$file"
        test ! -d "$file"
        temp=$(/usr/bin/mktemp "$dir/.stoker.XXXXXXXX")
        trap '/bin/rm -f "$temp"' EXIT
        /usr/bin/printf '%s' \(quoted(data.base64EncodedString())) | /usr/bin/base64 -D > "$temp"
        /usr/bin/plutil -lint "$temp" >/dev/null
        /usr/sbin/chown root:wheel "$temp"
        /bin/chmod 644 "$temp"
        \(publish)
        """
    }

    static func trashGlobal(_ url: URL) throws {
        let file = try globalURL(url)
        guard try file.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true else {
            throw ServiceFailure(L("Keine reguläre Dienstdatei.", "This isn’t a regular service file."))
        }
        // Finder owns the trash operation and handles authorization and name conflicts.
        let script = """
        on run argv
            set serviceFile to POSIX file (item 1 of argv) as alias
            tell application "Finder" to delete serviceFile
        end run
        """
        _ = try run("/usr/bin/osascript", ["-e", script, file.path])
    }

    private static func quoted(_ value: String) -> String {
        "'" + value.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    private static func authorize(_ script: String) throws -> String {
        let prompt = """
        on run argv
            do shell script (item 1 of argv) with administrator privileges
        end run
        """
        do {
            return try run("/usr/bin/osascript", ["-e", prompt, script])
                .trimmingCharacters(in: .whitespacesAndNewlines)
        } catch {
            if error.localizedDescription.hasSuffix("(-128)") { throw CancellationError() }
            throw error
        }
    }

    private static func run(_ path: String, _ arguments: [String]) throws -> String {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = arguments
        process.standardInput = FileHandle.nullDevice
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        try process.run()
        let bytes = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        let output = String(decoding: bytes, as: UTF8.self)
        guard process.terminationStatus == 0 else {
            let message = output.trimmingCharacters(in: .whitespacesAndNewlines)
            throw ServiceFailure(message.isEmpty ? L("Vorgang fehlgeschlagen (\(process.terminationStatus)).", "Operation failed (\(process.terminationStatus)).") : String(message.prefix(1600)))
        }
        return output
    }
}
