import SwiftUI
import AppKit
import UniformTypeIdentifiers
import UserNotifications

typealias Fields = [String: Any]
let preferences = UserDefaults.standard
let snapshotMode = CommandLine.arguments.contains("--screenshot")

enum Tool: String, Identifiable {
    case new, rename, schedule, cron, loginItems, notes, changes, signal, help, importFiles
    var id: String { rawValue }
}
enum Tab: String, CaseIterable, Identifiable {
    case form = "Editor", status = "Status", logs = "Protokolle", chat = "Assistent"
    var id: String { rawValue }
    var title: String {
        switch self {
        case .form, .status: return rawValue
        case .logs: return L(rawValue, "Logs")
        case .chat: return L(rawValue, "Assistant")
        }
    }
    var symbol: String {
        switch self {
        case .form: return "slider.horizontal.3"
        case .status: return "waveform.path.ecg"
        case .logs: return "text.alignleft"
        case .chat: return "sparkles"
        }
    }
}

struct Problem: LocalizedError {
    var errorDescription: String?
    init(_ text: String) { errorDescription = text }
}

struct Finding: Hashable {
    let message: String
    var severe = false
    init(_ text: String, _ severe: Bool = false) { message = text; self.severe = severe }
    static func check(_ p: Fields, domain: Domain) -> [Finding] {
        var items: [Finding] = []
        let fm = FileManager.default
        let label = (p["Label"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if label.isEmpty || label.contains("/") { items.append(Finding(L("Die Kennung fehlt oder enthält einen Schrägstrich.", "The label is missing or contains a slash."), true)) }
        let args = p["ProgramArguments"] as? [String]
        if p["ProgramArguments"] != nil && args == nil { items.append(Finding(L("ProgramArguments muss eine Liste von Texten sein.", "ProgramArguments must be an array of strings."), true)) }
        if let issue = ProgramValidation.check(p, daemon: domain.daemon) { items.append(issue) }
        let dir = p["WorkingDirectory"] as? String ?? ""
        if p["WorkingDirectory"] != nil && (!dir.hasPrefix("/") || !fm.fileExists(atPath:dir)) {
            items.append(Finding(L("Prüfe den absoluten Pfad zum Arbeitsverzeichnis.", "Check the absolute path to the working directory."),true))
        }
        for key in ["StandardOutPath","StandardErrorPath","StandardInPath"] {
            if let path = p[key] as? String, !path.hasPrefix("/") && !dir.hasPrefix("/") {
                items.append(Finding(L("Für \(key) fehlt ein absolutes Arbeitsverzeichnis.", "\(key) needs an absolute working directory."),true))
            }
        }
        if let n = p["StartInterval"] as? Int {
            if n < 1 || n > 4294967295 { items.append(Finding(L("Das Startintervall muss zwischen 1 und 4.294.967.295 Sekunden liegen.", "The start interval must be between 1 and 4,294,967,295 seconds."),true)) }
            else if n < (p["ThrottleInterval"] as? Int ?? 10) { items.append(Finding(L("Das Intervall ist kürzer als die Startbegrenzung.", "The interval is shorter than the minimum time between launches."))) }
        }
        if let n = p["ThrottleInterval"] as? Int, !(0...4294967295).contains(n) { items.append(Finding(L("Startbegrenzung außerhalb des zulässigen Bereichs.", "The throttle interval is out of range."),true)) }
        if let n = p["Nice"] as? Int, n < (domain.daemon ? -20 : 0) || n > 20 { items.append(Finding(L("Diese Priorität ist für den Diensttyp ungeeignet.", "This priority is unsuitable for this type of service."))) }
        if p["StartCalendarInterval"] != nil {
            let rows = CronSchedule.records(in:p)
            if rows.isEmpty || rows.contains(where:{ row in
                zip(CronSchedule.keys, [0...59,0...23,1...31,0...12,0...7]).contains { k,r in row[k].map{!r.contains($0)} ?? false }
            }) { items.append(Finding(L("Prüfe die Kalenderwerte.", "Check the calendar values."),true)) }
            if rows.contains(where:{$0["Day"] != nil && $0["Weekday"] != nil}) { items.append(Finding(L("Kalendertag und Wochentag sind beide gesetzt.", "Both a day of the month and a day of the week are set."))) }
            if rows.contains(where:{!$0.isEmpty && $0["Minute"] == nil}) { items.append(Finding(L("Im Kalendereintrag ist keine Minute angegeben.", "The calendar entry has no minute set."))) }
        }
        if (p["KeepAlive"] as? Fields)?["SuccessfulExit"] != nil && p["RunAtLoad"] as? Bool == false { items.append(Finding(L("SuccessfulExit setzt einen Start beim Laden voraus.", "SuccessfulExit requires Run at Load."))) }
        if !preferences.bool(forKey:"hideNoStart") && p["RunAtLoad"] as? Bool != true && p["KeepAlive"] as? Bool != true &&
            ["StartCalendarInterval","StartInterval","LaunchEvents","WatchPaths","QueueDirectories","Sockets","MachServices","StartOnMount","OtherJobEnabled"].allSatisfy({p[$0] == nil}) && !(p["KeepAlive"] is Fields) {
            items.append(Finding(L("Ohne Startbedingung muss der Dienst manuell gestartet werden.", "No start conditions are set. Start the service manually.")))
        }
        if !preferences.bool(forKey:"hideOldKeys") && ["OnDemand","NetworkState","ServiceIPC","TimeOut"].contains(where:{p[$0] != nil}) { items.append(Finding(L("Die Definition enthält veraltete Schlüssel.", "The definition contains deprecated keys."))) }
        return items.sorted { $0.severe && !$1.severe }
    }
}

extension Service {
    var shortName: String {
        let parts = label.split(separator:".").map(String.init)
        var name = parts.count >= 3 ? parts.dropFirst(2).joined(separator:" ") : parts.last ?? label
        if name.isEmpty { name = url.deletingPathExtension().lastPathComponent }
        name = name.replacingOccurrences(of:"-",with:" ").replacingOccurrences(of:"_",with:" ")
        name = name.replacingOccurrences(of:"([a-z])([A-Z])",with:"$1 $2",options:.regularExpression)
        return name.prefix(1).uppercased() + name.dropFirst()
    }
    var symbol: String {
        let s = label.lowercased()
        let map = [("update","arrow.triangle.2.circlepath"),("backup","externaldrive.fill"),("sync","arrow.triangle.2.circlepath.icloud.fill"),("keystone","key.fill"),("cloud","icloud.fill"),("agent","gearshape.2.fill"),("vpn","shield.lefthalf.filled"),("tool","hammer.fill"),("brew","cup.and.saucer.fill"),("print","printer.fill"),("network","network"),("xpc","point.3.connected.trianglepath.dotted"),("start","bolt.fill"),("server","server.rack"),("audio","speaker.wave.2.fill"),("photo","photo.fill"),("store","bag.fill"),("mail","envelope.fill"),("llama","brain.head.profile"),("bluetooth","antenna.radiowaves.left.and.right")]
        return map.first { s.contains($0.0) }?.1 ?? (domain.daemon ? "cpu" : "terminal.fill")
    }
    var tint: Color {
        let palette: [Color] = [.indigo,.teal,.blue,.orange,.purple,.cyan,.pink]
        return palette[label.utf8.reduce(0){($0 * 31 + Int($1)) % palette.count}]
    }
    var statusColor: Color {
        if paused { return .orange }
        if pid != nil { return .mintGreen }
        if let code = exitCode, code != 0, !stoppedByUser { return .red }
        return loaded ? .blue : .secondary
    }
    var runtimeTitle: String { Filters.title(runtime) }
    var statusText: String {
        if let pid, preferences.bool(forKey:"showPid") { return "PID \(pid)" }
        if let code = exitCode, code != 0 && pid == nil && !stoppedByUser { return runtimeTitle + " \(code)" }
        return runtimeTitle
    }
    var isGlobal: Bool { domain == .globalAgent || domain == .globalDaemon }
}

struct Filters: Equatable {
    // Keep saved choices and comparison keys independent of the UI language.
    private static let englishTitles = [
        "Alle": "All", "Aktiviert": "Enabled", "Deaktiviert": "Disabled", "Keine Vorgabe": "No Override",
        "Überall": "Everywhere", "Programm": "Program", "Notizen": "Notes", "Bereich": "Domain",
        "Geändert": "Modified", "Geladen": "Loaded", "Nicht geladen": "Not Loaded", "Läuft": "Running",
        "Pausiert": "Paused", "Bereit": "Ready", "Gestoppt": "Stopped", "Fehler": "Error",
        "Unbekannt": "Unknown", "Vorlage": "Template", "Gültig": "Valid", "Ungültig": "Invalid",
        "Warnung": "Warning", "Alle Dienste": "All Services", "Favoriten": "Favorites",
        "Aktiv": "Active", "Probleme": "Issues", "Entfernt": "Removed", "Hinzugefügt": "Added"
    ]
    static func title(_ key: String) -> String { L(key, englishTitles[key] ?? key) }

    var runtime = "Alle"
    var validation = "Alle"
    var file = "Alle"
    var override = "Alle"
    var background = "Alle"
    var scope = "Überall"
    var sort = "Bereich"
    var active: Bool { self != Filters() }
    func match(_ job:Service, quality:String, bg: Bool?) -> Bool {
        if runtime != "Alle" {
            if runtime == "Geladen" { if !job.loaded { return false } }
            else if job.runtime != runtime { return false }
        }
        if validation != "Alle" && validation != quality { return false }
        if file != "Alle" && ((job.plist["Disabled"] as? Bool ?? false) != (file == "Deaktiviert")) { return false }
        if override != "Alle" && job.systemPolicy?.rawValue != override { return false }
        return background == "Alle" || bg == (background == "Deaktiviert")
    }
}

struct Change: Identifiable {
    let id = UUID()
    let date = Date()
    let label:String
    let text:String
    var title: String { Filters.title(text) }
}
struct ServiceGroup: Identifiable {
    var id:String
    var items:[Service]
    var title: String { Domain(rawValue: id)?.title ?? Filters.title(id) }
}

// Keep the transition attached to the requested files, even if the user
// selects another job before launchd finishes.
struct ServiceTransition {
    enum Operation: String {
        case load = "geladen"
        case unload = "entladen"
        case reload = "neu geladen"
        case stop = "gestoppt"

        var progress: String {
            switch self {
            case .load: "Loading"
            case .unload: "Unloading"
            case .reload: "Reloading"
            case .stop: "Stopping"
            }
        }
        var result: String {
            switch self {
            case .load: "loaded"
            case .unload: "unloaded"
            case .reload: "reloaded"
            case .stop: "stopped"
            }
        }
    }

    let id = UUID()
    let operation: Operation
    let targets: [String: String]
    let saving: Bool
    var remainingChecks = 5
    private let originalPIDs: [String: Int]
    private let stopGrace: TimeInterval
    private var stopDeadline: TimeInterval?
    private var idleOnPreviousScan = Set<String>()

    init?(_ action: ServiceAction, jobs: [Service], saving: Bool = false) {
        guard !jobs.isEmpty else { return nil }
        switch action {
        case .load: operation = .load
        case .unload: operation = .unload
        case .reload: operation = .reload
        case .stop: operation = .stop
        case .start where jobs.contains(where: { !$0.loaded }): operation = .load
        default: return nil
        }
        self.saving = saving
        targets = Dictionary(jobs.map { ($0.id, $0.label) }, uniquingKeysWith: { first, _ in first })
        if operation == .stop {
            guard jobs.allSatisfy({ $0.hasRunningProcess }) else { return nil }
            originalPIDs = Dictionary(jobs.compactMap { job in job.pid.map { (job.id, $0) } },
                                      uniquingKeysWith: { first, _ in first })
            let timeout = jobs.compactMap { $0.plist["ExitTimeOut"] as? Int }.max() ?? 5
            stopGrace = min(45, max(8, TimeInterval(timeout) + 3))
        } else {
            originalPIDs = [:]
            stopGrace = 0
        }
    }

    var status: String { L("Wird \(operation.rawValue) …", "\(operation.progress)…") }
    var summary: String {
        if targets.count == 1, let label = targets.values.first {
            return L("\(label) wird \(operation.rawValue) …", "\(operation.progress) \(label)…")
        }
        return L("\(targets.count) Dienste werden \(operation.rawValue) …", "\(operation.progress) \(targets.count) services…")
    }
    var success: String {
        if saving && operation == .unload { return L("Änderungen gesichert und Dienst entladen", "Changes saved and service unloaded") }
        if saving { return L("Änderungen gesichert und angewendet", "Changes saved and applied") }
        if operation == .stop { return targets.count == 1 ? L("Prozess gestoppt", "Process stopped") : L("\(targets.count) Prozesse gestoppt", "\(targets.count) processes stopped") }
        let subject = targets.count == 1 ? "Dienst" : "\(targets.count) Dienste"
        return L("\(subject) \(operation.rawValue)", "\(targets.count == 1 ? "Service" : "\(targets.count) services") \(operation.result)")
    }

    enum Result {
        case waiting, confirmed, timeout
        case stopIssue(StopNotice)
    }

    mutating func observe(_ services: [Service], now: TimeInterval) -> Result {
        if operation == .stop { return observeStop(services, now: now) }
        var outstanding = targets
        for job in services where outstanding[job.id] == job.label {
            if job.statusKnown && job.loaded == (operation != .unload) {
                outstanding.removeValue(forKey: job.id)
                if outstanding.isEmpty { return .confirmed }
            }
        }
        guard remainingChecks > 0 else { return .timeout }
        remainingChecks -= 1
        return .waiting
    }

    private mutating func observeStop(_ services: [Service], now: TimeInterval) -> Result {
        // Start the clock only after the user has authorized the command. A job
        // can stay loaded without a PID, or acquire a new PID on demand.
        let deadline = stopDeadline ?? now + stopGrace
        stopDeadline = deadline
        var idle = Set<String>()
        var running: [Service] = []
        var restarted: [Service] = []
        for job in services where job.statusKnown && targets[job.id] == job.label {
            guard let pid = job.pid, pid > 0 else {
                idle.insert(job.id)
                continue
            }
            if originalPIDs[job.id] == pid { running.append(job) }
            else { restarted.append(job) }
        }
        // Verify a second idle sample to catch an immediate relaunch.
        let stopped = idle.intersection(idleOnPreviousScan)
        idleOnPreviousScan = idle
        if stopped.count == targets.count { return .confirmed }
        if stopped.count + restarted.count < targets.count && now < deadline { return .waiting }

        let stillActive = running + restarted
        let unknown = targets.keys.filter { id in !stopped.contains(id) && !stillActive.contains { $0.id == id } }
        var details = restarted.map { L("\($0.label) wurde neu gestartet (PID \(originalPIDs[$0.id] ?? 0) → \($0.pid ?? 0)).", "\($0.label) restarted (PID \(originalPIDs[$0.id] ?? 0) → \($0.pid ?? 0)).") }
        details += running.map { L("\($0.label) läuft mit derselben Prozessnummer weiter (PID \($0.pid ?? 0)).", "\($0.label) is still running with the same process ID (PID \($0.pid ?? 0)).") }
        details += unknown.compactMap { targets[$0] }.map { L("Der Status von \($0) ist noch nicht bestätigt.", "The status of \($0) is still unconfirmed.") }
        if !restarted.isEmpty {
            details.append(L("Auch ohne „Aktiv halten“ kann eine neue Anfrage einen geladenen Dienst wieder starten.", "A new request can start a loaded service again even when Keep Alive is off."))
        }
        if !stillActive.isEmpty {
            details.append(L("Mit „Entladen“ entfernst du den Dienst bis zum nächsten Laden aus der Sitzung.", "Choose Unload to remove the service from the session until you load it again."))
        }
        let title = stillActive.isEmpty ? L("Stopp nicht bestätigt", "Stop Not Confirmed") :
            (targets.count > 1 ? L("Einige Dienste laufen noch", "Some Services Are Still Running") : (restarted.isEmpty ? L("Dienst läuft weiter", "Service Still Running") : L("Dienst läuft wieder", "Service Restarted")))
        return .stopIssue(StopNotice(title: title, detail: details.joined(separator: "\n\n"),
                                     job: targets.count == 1 ? stillActive.first : nil))
    }
}

struct StopNotice: Identifiable {
    let id = UUID()
    let title: String
    let detail: String
    let job: Service?
}

@MainActor
final class Desk: ObservableObject {
    @Published var jobs:[Service] = []
    @Published var selected:Service?
    @Published var draft:Fields = [:]
    @Published var editorID = UUID()
    @Published var dirty = false
    @Published var temporary = false
    @Published var externalChange = false
    @Published var scanning = false
    @Published var ready = false
    @Published var executing = false
    @Published var transition: ServiceTransition?
    @Published var stopNotice: StopNotice?
    @Published var saveProgress: String?
    var busy: Bool { executing || transition != nil }
    var progressMessage: String? {
        if let saveProgress { return saveProgress }
        guard let transition else { return nil }
        if transition.targets.count == 1, let selected, progress(for: selected) != nil { return nil }
        return transition.summary
    }
    func progress(for job: Service) -> String? {
        guard let transition, transition.targets[job.id] == job.label else { return nil }
        return transition.status
    }
    @Published var sidebar = true
    @Published var tool: Tool? {
        didSet {
            if tool != .signal { signalRecipient = nil }
            if tool != .rename { renameTarget = nil }
        }
    }
    private(set) var renameTarget: Service?

    func canOpenRenameDialog(for job: Service? = nil) -> Bool {
        guard tool == nil, !busy, let job = job ?? selected, job.canRenameOrDelete else { return false }
        return job.id != choice || (!dirty && !temporary)
    }

    func openRenameDialog(for requested: Service? = nil) {
        guard let reference = requested ?? selected, canOpenRenameDialog(for: reference),
              let job = currentService(reference), job.domain == reference.domain, job.canRenameOrDelete else { return }
        // A contextual click doesn't necessarily select its row. The user can
        // cancel the switch if the previous service has unsaved changes.
        select(job)
        guard choice == job.id, canOpenRenameDialog() else { return }
        renameTarget = job
        tool = .rename
    }

    private(set) var signalRecipient: Service?

    private var signalTarget: Service? {
        guard !busy, !temporary, let selected, selected.hasRunningProcess,
              Services.canManage(selected) else { return nil }
        return selected
    }

    func canSendSignal(to job: Service) -> Bool {
        signalTarget?.matchesStatus(of: job) == true
    }

    var canOpenSignalDialog: Bool {
        tool == nil && signalTarget != nil
    }

    func openSignalDialog() {
        guard canOpenSignalDialog else { return }
        // Keep the process the user chose even if a refresh replaces it.
        signalRecipient = selected
        tool = .signal
    }

    // A template can also be selected from a mixed list or in a new window.
    // Keep the last service tab while showing the editor for a template.
    @Published private var preferredTab: Tab = .form
    var availableTabs: [Tab] {
        selected?.domain == .templates ? [.form, .chat] : Tab.allCases
    }
    var tab: Tab {
        get { availableTabs.contains(preferredTab) ? preferredTab : .form }
        set {
            guard availableTabs.contains(newValue) else { return }
            preferredTab = newValue
        }
    }
    @Published var showsXML = true
    @Published var xcode = XcodeApplication.installed()
    var xmlText: String {
        if selected?.error != nil && !dirty {
            return previousData.flatMap { String(data: $0, encoding: .utf8) } ?? L("Nicht lesbar", "Unreadable")
        }
        return Disk.string(draft)
    }
    @Published var filters = Filters() { didSet { applyFilter() } }
    @Published var query = "" { didSet { applyFilter() } }
    @Published var domains = Set<Domain>() { didSet { applyFilter() } }
    @Published var collection = "Alle Dienste" { didSet { applyFilter() } }
    @Published var groups:[ServiceGroup] = []
    @Published var changes:[Change] = []
    @Published var favorites = Set(preferences.stringArray(forKey:"favorites") ?? [])
    @Published var notes = preferences.dictionary(forKey:"notes") as? [String:String] ?? [:]
    @Published var folders = preferences.dictionary(forKey:"folders") as? [String:String] ?? [:]
    @Published var banner = ""
    @Published var searchFocus = false
    @Published var revision = 0
    @Published var filterOpen = false
    @Published var background:[String:Bool] = [:]
    var pending = [Fields]()
    var seed:Fields?
    var importURLs:[URL] = []
    var defaultDomain:Domain = .user
    var defaultName = ""
    var reports:[String:String] = [:]
    var modified:[String:Date] = [:]
    var history = UndoManager()
    var afterRefresh: String?
    var refreshAgain = false
    var autoPick = true
    var previousData: Data?
    var onStatusUpdate: (() -> Void)?
    var onOpenWindow: ((Service) -> Void)?
    var onOpenSettings: ((PreferencesPage?) -> Void)?
    var monitor = true
    @Published var issueIndex = 0
    var choice: String? { selected?.id }
    var showingTemplates: Bool { domains == [.templates] }
    var isReadOnly: Bool { selected?.readOnly ?? true }
    var canRevert: Bool { selected != nil && (dirty || externalChange) && !busy }
    var editable: Binding<Fields> {
        // A field losing focus can still commit text from the discarded editor.
        let id = editorID
        return Binding(get: { self.draft }, set: { fields in
            guard self.editorID == id else { return }
            self.edit(fields)
        })
    }
    var findings:[Finding] {
        guard let job = selected else {return []}
        var f = Finding.check(draft,domain:job.domain)
        if let error = job.error, !dirty { f.insert(Finding(error,true),at:0) }
        if job.activationConflict && !preferences.bool(forKey:"hideOverride") {
            f.append(Finding(L("Die macOS-Systemvorgabe hat Vorrang vor der Dienstdatei.", "The macOS override takes precedence over the service file.")))
        }
        if let code = job.exitCode, code != 0, job.pid == nil, !job.stoppedByUser {
            if draft["StandardErrorPath"] == nil && !preferences.bool(forKey:"hideOutputSuggestion") {
                f.append(Finding(L("Letzter Exit-Code \(code). Ein Fehlerprotokoll kann bei der Diagnose helfen.", "Last exit code \(code). An error log can help diagnose the problem.")))
            }
            for key in ["StandardOutPath", "StandardErrorPath"] {
                guard !preferences.bool(forKey:"hide"+key), let path = draft[key] as? String else {continue}
                let base = (draft["WorkingDirectory"] as? String).map{URL(fileURLWithPath:$0,isDirectory:true)}
                guard path.hasPrefix("/") || base != nil else {continue}
                let url = URL(fileURLWithPath:path,relativeTo:base)
                if let size = try? url.resourceValues(forKeys:[.fileSizeKey]).fileSize, size > 0 {
                    f.append(Finding(key == "StandardErrorPath" ? L("Das Fehlerprotokoll enthält Einträge zum Überprüfen.", "The error log contains entries for review.") : L("Die Standardausgabe enthält Einträge zum Überprüfen.", "Standard output contains entries for review.")))
                }
            }
        }
        if let label = draft["Label"] as? String, ![.templates,.brew].contains(job.domain),
           jobs.contains(where:{$0.id != job.id && $0.domain.daemon == job.domain.daemon && ![.templates,.brew].contains($0.domain) && $0.label == label}) { f.append(Finding(L("Diese Kennung gibt es in diesem Bereich bereits.", "This label is already in use in this domain."))) }
        return f
    }
    var visible: [Service] { groups.flatMap(\.items) }
    var count: Int { groups.reduce(0) { $0 + $1.items.count } }

    func edit(_ fields:Fields) {
        guard !isReadOnly else { return }
        let old = draft
        history.registerUndo(withTarget:self){ d in d.edit(old) }
        draft = fields
        dirty = temporary || !NSDictionary(dictionary:fields).isEqual(to:selected?.plist ?? [:])
    }
    func setNote(_ value:String) {
        if let id = choice {
            notes[id] = value.isEmpty ? nil : value
            preferences.set(notes,forKey:"notes")
        }
    }
    func favorite(_ job:Service) {
        if favorites.remove(job.id) == nil {favorites.insert(job.id)}
        preferences.set(Array(favorites),forKey:"favorites")
        applyFilter()
        onStatusUpdate?()
    }
    func activate(_ domain:Domain? = nil, section:String = "Alle Dienste", flags:NSEvent.ModifierFlags = []) {
        var next = Set<Domain>()
        if let d = domain {
            if flags.contains([.shift,.option]) {next = Set(Domain.allCases.filter{$0.daemon == d.daemon && $0 != .templates})}
            else if flags.contains(.shift) {next = []}
            else if flags.contains(.command) {next = domains; if next.remove(d) == nil { next.insert(d) }}
            else {next = [d]}
        }
        collection = section
        domains = next
        applyFilter()
        if !dirty && !visible.contains(where:{$0.id == choice}) { bind(visible.first) }
    }
    func applyFilter() {
        let search = query.trimmingCharacters(in:.whitespacesAndNewlines)
        let items = jobs.filter { j in
            if !domains.isEmpty && !domains.contains(j.domain) { return false }
            if collection == "Favoriten" && !favorites.contains(j.id) { return false }
            if collection == "Aktiv" && j.pid == nil { return false }
            if collection == "Probleme" && !(["Fehler","Signal"].contains(j.runtime) || ["Fehler","Ungültig"].contains(reports[j.id])) {return false}
            if !filters.match(j,quality:reports[j.id] ?? "Gültig",bg:background[j.label] ?? j.backgroundDisabled) {return false}
            guard !search.isEmpty else { return true }
            let program = (j.plist["Program"] as? String ?? "") + " " + ((j.plist["ProgramArguments"] as? [String]) ?? []).joined(separator:" ")
            let targets = ["Name": j.url.lastPathComponent + " " + j.label + " " + j.shortName, "Programm":program,"Notizen":notes[j.id] ?? ""]
            return (targets[filters.scope] ?? targets.values.joined(separator:" ")).localizedCaseInsensitiveContains(search)
        }
        if filters.sort == "Bereich" {
            let lists = Dictionary(grouping:items,by:\.domain)
            groups = Domain.allCases.compactMap { d in lists[d].map { ServiceGroup(id:d.rawValue,items:$0) } }
        } else {
            groups = items.isEmpty ? [] : [ServiceGroup(id:filters.sort,items:items.sorted { a,b in
                switch filters.sort {
                case "Geändert": return (modified[a.id] ?? .distantPast) > (modified[b.id] ?? .distantPast)
                case "Status": return (a.runtimeTitle,a.label) < (b.runtimeTitle,b.label)
                default: return a.label.localizedStandardCompare(b.label) == .orderedAscending
                }
            })]
        }
    }
    func bind(_ item:Service?) {
        if temporary && item?.id != choice {
            let removed = choice
            jobs.removeAll{$0.id == removed}
            applyFilter()
        }
        issueIndex = 0
        selected = item
        draft = item?.plist ?? [:]
        dirty = false; temporary = false; externalChange = false
        previousData = item.flatMap{try? Data(contentsOf:$0.url)}
        history.removeAllActions()
        if !snapshotMode, let item {preferences.set(item.id,forKey:"recentSelection")}
    }
    func syncShared() {
        favorites = Set(preferences.stringArray(forKey:"favorites") ?? [])
        notes = preferences.dictionary(forKey:"notes") as? [String:String] ?? [:]
        folders = preferences.dictionary(forKey:"folders") as? [String:String] ?? [:]
        applyFilter()
    }
    func select(_ job:Service) {
        if job.id != choice && discardOK() { bind(job); applyFilter() }
    }
    func step(_ n:Int) {
        let items = visible
        let index = (items.firstIndex{$0.id == choice} ?? (n == 1 ? -1 : items.count)) + n
        if items.indices.contains(index) {select(items[index])}
    }
    func message(_ s:String) {
        banner = s
        DispatchQueue.main.asyncAfter(deadline:.now()+3) { if self.banner == s { self.banner = "" } }
    }
    func confirm(_ title:String,_ detail:String,ok:String = L("Fortfahren", "Continue"),destructive:Bool = false) -> Bool {
        if snapshotMode {return false}
        let a = NSAlert()
        a.messageText = title; a.informativeText = detail
        a.alertStyle = destructive ? .warning : .informational
        a.addButton(withTitle:ok).hasDestructiveAction = destructive
        a.addButton(withTitle:L("Abbrechen", "Cancel")).keyEquivalent = "\u{1b}"
        return a.runModal() == .alertFirstButtonReturn
    }
    func alert(_ text:String,_ title:String = L("Vorgang nicht möglich", "Unable to Complete Action")) {
        if snapshotMode {return}
        let a = NSAlert(); a.alertStyle = .warning; a.messageText = title; a.informativeText = text; a.addButton(withTitle:"OK"); a.runModal()
    }
    func discardOK() -> Bool {
        !dirty || confirm(L("Änderungen verwerfen?", "Discard Changes?"), L("Die ungesicherten Änderungen an \(selected?.label ?? "diesem Dienst") gehen verloren.", "You will lose unsaved changes to \(selected?.label ?? "this service")."),ok:L("Verwerfen", "Discard"),destructive:true)
    }
}

