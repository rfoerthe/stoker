import SwiftUI
import AppKit
import UniformTypeIdentifiers
import UserNotifications

enum Disk {
    static func xml(_ fields:Fields) throws -> Data {
        guard PropertyListSerialization.propertyList(fields,isValidFor:.xml) else { throw Problem(L("Die Definition enthält unzulässige Werte.", "The definition contains invalid values.")) }
        return try PropertyListSerialization.data(fromPropertyList: fields,format:.xml,options:0)
    }
    static func string(_ fields:Fields) -> String {
        guard let data = try? xml(fields) else {return ""}
        return String(decoding:data,as:UTF8.self)
    }
    static func expanded(_ object:Any, label:String) -> Any {
        if let string = object as? String {return string.replacingOccurrences(of:"#Label#",with:label)}
        if let list = object as? [Any] {return list.map{expanded($0,label:label)}}
        if let dict = object as? Fields {return dict.mapValues{expanded($0,label:label)}}
        return object
    }
    static func filename(_ text:String) throws -> String {
        var name = text.trimmingCharacters(in:.whitespacesAndNewlines)
        if name.hasSuffix(".plist") {name = String(name.dropLast(6))}
        guard !name.isEmpty, !name.hasPrefix("."), !name.contains("/"), !name.contains(":"), name.rangeOfCharacter(from:.controlCharacters) == nil,
              name.utf8.count <= 249 else {throw Problem(L("Bitte gib einen gültigen Dateinamen ohne Schrägstriche ein.", "Enter a valid filename without slashes."))}
        return name
    }
    static func write(_ data:Data, url:URL, domain:Domain, replacing:Bool) throws {
        if domain == .globalAgent || domain == .globalDaemon {
            try Services.installGlobal(data,to:url,replacing:replacing)
            return
        }
        let fm = FileManager.default
        guard !domain.readOnly, url.isFileURL, DefinitionProtection.at(url) == nil,
              (try? url.resourceValues(forKeys:[.isSymbolicLinkKey]).isSymbolicLink) != true else {throw Problem(L("Diese Datei ist geschützt. Sichere eine Kopie an einem anderen Ort.", "This file is protected. Save a copy in another location."))}
        try fm.createDirectory(at:url.deletingLastPathComponent(),withIntermediateDirectories:true)
        if replacing {
            guard fm.fileExists(atPath:url.path) else {throw Problem(L("Die ursprüngliche Datei wurde verschoben oder entfernt.", "The original file was moved or deleted."))}
            try data.write(to:url,options:.atomic)
        } else {
            try data.write(to:url,options:.withoutOverwriting)
        }
    }
}

struct DefinitionRemoval {
    let url: URL
    let discardsChanges: Bool
    let permanent: Bool

    var question: String {
        permanent ? L("Jobdefinition endgültig löschen?", "Permanently delete the job definition?") : L("Jobdefinition in den Papierkorb legen?", "Move the job definition to the Trash?")
    }

    var button: String { permanent ? L("Endgültig löschen", "Delete Permanently") : L("In den Papierkorb", "Move to Trash") }

    var detail: String {
        var text = url.path + L("\n\nDas zugehörige Programm bleibt erhalten.", "\n\nThe associated program will stay in place.")
        if discardsChanges { text += L("\nUngesicherte Änderungen an dieser Definition gehen verloren.", "\nUnsaved changes to this definition will be lost.") }
        if permanent { text += L("\nDiese Aktion kann nicht rückgängig gemacht werden.", "\nYou can’t undo this action.") }
        return text
    }
}

struct SavePrompt {
    let job: Service
    let start: Bool

    var choices: [SaveMode] {
        guard job.saveRestriction == nil else {
            return !start && job.restriction(for: .unload) == nil ? [.only, .unload] : [.only]
        }
        return [start ? .start : .apply, .only]
    }

    func title(for mode: SaveMode) -> String {
        switch mode {
        case .only: return L("Nur sichern", "Save Only")
        case .unload: return L("Sichern und entladen", "Save and Unload")
        case .start: return L("Sichern und starten", "Save and Start")
        case .apply: return job.loaded ? L("Sichern und neu laden", "Save and Reload") : L("Sichern und laden", "Save and Load")
        }
    }

    var applyTitle: String {
        title(for: choices[0])
    }

    var detail: String {
        var lines = [String]()
        if job.homebrew != nil {
            lines.append(L("Stoker sichert eine persönliche Fassung. Beim Laden über Stoker übernimmt Homebrew diese in dein Benutzerkonto. Die Paketdatei bleibt unverändert.", "Stoker saves a personal copy. When you load it in Stoker, Homebrew uses this copy for your account. The package file stays unchanged."))
        }
        if let reason = job.saveRestriction {
            lines.append(reason)
            if choices.contains(.unload) {
                lines.append(L("„Nur sichern“ lässt den Dienst geladen. Er kann weiterlaufen oder erneut starten.", "“Save Only” keeps the service loaded. It can keep running or start again."))
                lines.append(L("„Sichern und entladen“ beendet auch einen laufenden Prozess. Erst nach erneutem Laden kann der Dienst wieder starten.", "“Save and Unload” also stops any running process. The service can only start again after it’s reloaded."))
                if job.homebrew != nil {
                    lines.append(L("Homebrew entfernt dabei auch den automatischen Start bei der Anmeldung.", "Homebrew also turns off automatic startup at login."))
                }
            } else {
                lines.append(L("„Nur sichern“ lässt den aktuellen Dienststatus unverändert.", "“Save Only” leaves the current service status unchanged."))
            }
            return lines.joined(separator: "\n\n")
        }
        if job.loaded { lines.append(L("Beim Neuladen wird der Dienst kurz unterbrochen.", "Reloading briefly interrupts the service.")) }
        if !start && job.plist["RunAtLoad"] as? Bool == true {
            lines.append(L("„Beim Laden starten“ ist aktiv. Der Dienst startet beim Laden auch ohne „Aktiv halten“.", "“Run at Load” is on. The service starts when loaded even if “Keep Alive” is off."))
        } else if !start {
            lines.append(L("Je nach Startbedingungen kann der Dienst beim Laden sofort starten.", "Depending on its start conditions, the service may start as soon as it loads."))
        }
        lines.append(L("„Nur sichern“ ändert die Datei und lässt den aktuellen Dienststatus unverändert.", "“Save Only” updates the file and leaves the service status unchanged."))
        return lines.joined(separator: "\n\n")
    }

    @MainActor func dialog() -> NSAlert {
        let dialog = NSAlert()
        dialog.messageText = L("Änderungen an „\(job.label)“ sichern?", "Save changes to “\(job.label)”?")
        dialog.informativeText = detail
        dialog.addButton(withTitle: applyTitle)
        for mode in choices.dropFirst() { dialog.addButton(withTitle: title(for: mode)) }
        dialog.addButton(withTitle: L("Abbrechen", "Cancel")).keyEquivalent = "\u{1b}"
        return dialog
    }

    @MainActor func choose() -> SaveMode? {
        let options = choices
        let index = dialog().runModal().rawValue - NSApplication.ModalResponse.alertFirstButtonReturn.rawValue
        return options.indices.contains(index) ? options[index] : nil
    }
}

extension Desk {
    func refresh() {
        // A pending transition still blocks commands, but needs a fresh scan.
        if scanning || executing {refreshAgain = true; return}
        scanning = true
        let paths = { (key:String) -> [URL] in (preferences.stringArray(forKey:key) ?? []).map{URL(fileURLWithPath:$0)} }
        let a = paths("customAgent"), d = paths("customDaemon"), bg = background
        DispatchQueue.global(qos:.userInitiated).async {
            let jobs = Services.scan(customAgents:a,customDaemons:d).map { job in
                var j = job; j.backgroundDisabled = bg[j.label]
                return j
            }.sorted { $0.label.localizedStandardCompare($1.label) == .orderedAscending }
            let reports = Dictionary(uniqueKeysWithValues:jobs.map { job -> (String,String) in
                if job.error != nil {return (job.id,"Ungültig")}
                let f = Finding.check(job.plist,domain:job.domain)
                return (job.id, f.isEmpty ? "Gültig" : (f.contains(where:\.severe) ? "Fehler" : "Warnung"))
            })
            let modified = Dictionary(uniqueKeysWithValues:jobs.map { ($0.id, (try? $0.url.resourceValues(forKeys:[.contentModificationDateKey]).contentModificationDate) ?? .distantPast) })
            DispatchQueue.main.async {
                self.complete(jobs,reports:reports,modified:modified)
            }
        }
    }

    private func complete(_ scanned:[Service],reports:[String:String],modified:[String:Date]) {
        if executing { scanning = false; return }
        if refreshAgain {refreshAgain = false; scanning = false; refresh(); return}
        if monitor && ready && preferences.bool(forKey:"watch") && !snapshotMode {
            let excludes = (preferences.string(forKey:"excludes") ?? "").components(separatedBy:.newlines).filter{!$0.isEmpty}
            let old = Dictionary(uniqueKeysWithValues:jobs.map{($0.id,$0.label)})
            let new = Dictionary(uniqueKeysWithValues:scanned.map{($0.id,$0.label)})
            let updates = Set(modified.keys).union(self.modified.keys).compactMap { path -> Change? in
                guard self.modified[path] != modified[path], let label = new[path] ?? old[path],
                      !excludes.contains(where:{fnmatch($0,label,0) == 0}) else {return nil}
                return Change(label:label,text:new[path] == nil ? "Entfernt" : old[path] == nil ? "Hinzugefügt" : "Geändert")
            }
            if let first = updates.first {
                changes = Array((updates+changes).prefix(250))
                let body = updates.count == 1 ? first.label + " · " + first.title : L("\(updates.count) Änderungen bei Diensten", "\(updates.count) service changes")
                message(body)
                if Bundle.main.bundleURL.pathExtension == "app" {
                    let info = UNMutableNotificationContent()
                    info.title = "Stoker"; info.body = body
                    UNUserNotificationCenter.current().add(UNNotificationRequest(identifier:UUID().uuidString,content:info,trigger:nil))
                }
            }
        }
        self.reports = reports; self.modified = modified
        jobs = markingRequestedStops(in: scanned)
        if temporary, let job = selected, !jobs.contains(where:{$0.id == job.id}) { jobs.insert(job,at:0) }
        applyFilter()
        if let path = afterRefresh, let job = jobs.first(where:{$0.id == path}) {
            afterRefresh = nil; bind(job)
        } else if autoPick && !ready && selected == nil {
            let key = preferences.string(forKey:"session") ?? "Letzte Auswahl"
            let last = preferences.string(forKey:key == "Feste Auswahl" ? "fixedSelection":"recentSelection")
            let previous = key == "Erster Dienst" || snapshotMode ? nil : jobs.first{$0.id == last}
            bind(previous ?? visible.first(where:{$0.domain == .user && $0.pid != nil && $0.error == nil}) ?? visible.first)
        } else if let id = choice, !temporary {
            let item = jobs.first{$0.id == id}
            if dirty {
                externalChange = item == nil || (item.map {try? Data(contentsOf:$0.url)} ?? nil) != previousData
                if let item {selected = item}
            } else if let item {
                if item.url != selected?.url || !NSDictionary(dictionary:item.plist).isEqual(to:draft) || item.error != selected?.error {bind(item)}
                else {selected = item}
            } else {bind(visible.first)}
        }
        ready = true; scanning = false; revision += 1
        checkTransition(after: scanned)
        onStatusUpdate?()
    }

    // macOS may report SIGTERM or SIGKILL for an intentional stop. Preserve the
    // raw exit code for the inspector without flagging that stop as a crash.
    func markingRequestedStops(in scanned: [Service]) -> [Service] {
        let previous = Dictionary(uniqueKeysWithValues: jobs.filter(\.stoppedByUser).map { ($0.id, $0) })
        guard !previous.isEmpty || transition?.operation == .stop else { return scanned }
        var result = scanned
        for (index, job) in scanned.enumerated() where job.statusKnown && job.loaded && job.pid == nil {
            guard [0, -SIGTERM, -SIGKILL].contains(Int32(clamping: job.exitCode ?? 0)) else { continue }
            if let pending = transition, let label = pending.targets[job.id] {
                result[index].stoppedByUser = pending.operation == .stop && label == job.label
            } else if let last = previous[job.id], last.label == job.label, last.exitCode == job.exitCode {
                result[index].stoppedByUser = true
            }
        }
        return result
    }

    // The command can finish before the new state appears in the inventory.
    // Never re-run the command while waiting for confirmation.
    func checkTransition(after scanned: [Service], now: TimeInterval = ProcessInfo.processInfo.systemUptime) {
        guard !executing, var pending = transition else { return }
        switch pending.observe(scanned, now: now) {
        case .confirmed:
            transition = nil
            message(pending.success)
        case .waiting:
            transition = pending
            let id = pending.id
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
                guard let self, self.transition?.id == id, !self.scanning else { return }
                self.refresh()
            }
        case .timeout:
            transition = nil
            message(pending.saving ? L("Gesichert. Dienststatus noch nicht bestätigt.", "Saved. Waiting for confirmation of the service status.") : L("Dienststatus noch nicht bestätigt. Bitte aktualisieren.", "The service status hasn’t been confirmed. Refresh the list."))
        case .stopIssue(let notice):
            transition = nil
            stopNotice = notice
        }
    }

    func paths(_ urls:[URL],add:Bool,domain:Domain) {
        guard [.customAgent,.customDaemon].contains(domain), !snapshotMode else {return}
        var paths = Set(preferences.stringArray(forKey:domain.rawValue) ?? [])
        if add {paths.formUnion(urls.map(\.path))} else {paths.subtract(urls.map(\.path))}
        preferences.set(Array(paths),forKey:domain.rawValue)
    }

    func open(_ list:[URL] = []) {
        guard discardOK(), !snapshotMode else {return}
        var urls = list
        if urls.isEmpty {
            let panel = NSOpenPanel()
            panel.canChooseDirectories = true
            panel.allowsMultipleSelection = true
            panel.prompt = L("Hinzufügen", "Add")
            panel.message = L("Wähle Dienstdateien, einen Ordner oder ein Programm aus.", "Choose service files, a folder, or an application.")
            guard panel.runModal() == .OK else {return}
            urls = panel.urls
        }
        guard let first = urls.first else {return}
        if urls.count == 1, let known = jobs.first(where:{$0.id == first.path}) ?? jobs.first(where:{$0.url.path == first.path}) {
            resetFilters(); bind(known);return
        }
        if first.pathExtension == "app", let exec = Bundle(url:first)?.executableURL {
            create(["Label":Bundle(url:first)?.bundleIdentifier ?? "local.job","Program":exec.path,"RunAtLoad":true])
        } else {
            importURLs = urls; tool = .importFiles
        }
    }
    func resetFilters(keepingDomains: Bool = false) {
        query = ""; filters = Filters(); collection = "Alle Dienste"
        if !keepingDomains { domains = [] }
    }
    func importCustom(_ domain:Domain) {
        paths(importURLs,add:true,domain:domain)
        afterRefresh = importURLs.first?.path
        resetFilters(); tool = nil; refresh()
    }
    func fromClipboard() {
        guard let s = NSPasteboard.general.string(forType:.string),let f = try? PropertyListSerialization.propertyList(from:Data(s.utf8),format:nil) as? Fields else {
            alert(L("Die Zwischenablage enthält keine gültige Dienstdefinition.", "The clipboard doesn’t contain a valid service definition."));return
        }
        create(f)
    }
    func uniqueName(_ base:String,domain:Domain) -> String {
        var name = base, n = 0
        while jobs.contains(where:{$0.domain == domain && ($0.label == name || $0.url.deletingPathExtension().lastPathComponent == name)}) ||
              (domain.directory.map{FileManager.default.fileExists(atPath:$0.appendingPathComponent(name+".plist").path)} ?? false) {
            n += 1; name = base + "-\(n)"
        }
        return name
    }
    func create(_ seed:Fields? = nil,template:Bool = false) {
        guard !snapshotMode else {return}
        let domain:Domain = (domains.count == 1 ? domains.first : nil) ?? .user
        defaultDomain = template ? .templates : (domain.readOnly || domain == .templates ? .user : domain)
        let prefix = preferences.string(forKey:"prefix") ?? "local"
        let base = seed?["Label"] as? String ?? (prefix.isEmpty ? "local" : prefix) + ".job"
        defaultName = uniqueName(base,domain:defaultDomain)
        self.seed = seed; pending = []; tool = .new
    }
    func duplicate(_ source: Service, fields: Fields? = nil) {
        guard source.canDuplicate else { return }
        var copy = fields ?? source.plist
        if source.readOnly {
            // A bundled helper may depend on its app and share Mach service names.
            // Default to an editable template that cannot be loaded by accident.
            copy["Label"] = source.label + ".kopie"
            create(copy, template: true)
        } else {
            create(copy)
        }
    }
    func prepareCron(_ records:[Fields]) {
        guard let first = records.first else {return}
        DispatchQueue.main.asyncAfter(deadline:.now()+0.3) {
            self.create(first)
            self.pending = records
        }
    }
    func make(name:String,domain:Domain,folder:URL?) throws {
        guard let dir = domain.directory ?? folder else { throw Problem(L("Wähle zunächst einen Ordner aus.", "Choose a folder first.")) }
        let base = try Disk.filename(name)
        let url = dir.appendingPathComponent(base+".plist")
        if FileManager.default.fileExists(atPath:url.path) {throw Problem(L("Eine Datei dieses Namens ist bereits vorhanden.", "A file with this name already exists."))}
        if jobs.contains(where:{$0.domain == domain && $0.label == base}) {
            throw Problem(L("Es gibt bereits einen Dienst mit dieser Kennung in diesem Bereich.", "A service with this label already exists in this domain."))
        }
        guard discardOK() else { return }
        if pending.count > 1 {
            let targets = try pending.enumerated().map { n,p -> (URL,Data) in
                let stem = try Disk.filename(n == 0 ? base : base + "-\(n)")
                var f = p; f["Label"] = stem
                let target = dir.appendingPathComponent(stem+".plist")
                if FileManager.default.fileExists(atPath:target.path) {throw Problem(L("\(stem) existiert bereits.", "\(stem) already exists."))}
                return (target,try Disk.xml(f))
            }
            guard confirm(L("\(targets.count) Dienste sichern?", "Save \(targets.count) services?"), L("Die Dateien werden in \(dir.path) angelegt. Es wird kein Dienst geladen.", "The files will be created in \(dir.path). No services will be loaded."),ok:L("Sichern", "Save")) else {return}
            defer {refresh()}
            for (file,data) in targets {
                try Disk.write(data,url:file,domain:domain,replacing:false)
                paths([file],add:true,domain:domain)
            }
            tool = nil; resetFilters(); afterRefresh = targets.first?.0.path
        } else {
            let program = preferences.string(forKey:"program") ?? "/usr/bin/env"
            var p = seed ?? ["Program":program.isEmpty ? "/usr/bin/env" : program]
            p["Label"] = base
            let job = Service(url:url,domain:domain,plist:p)
            tool = nil
            resetFilters(keepingDomains: domain == .templates && showingTemplates)
            jobs.insert(job,at:0); bind(job); temporary = true; dirty = true; tab = .form; applyFilter()
        }
    }
    func export() {
        guard let job = selected else {return}
        let panel = NSSavePanel(); panel.nameFieldStringValue = job.url.lastPathComponent
        panel.allowedContentTypes = [.propertyList]
        guard panel.runModal() == .OK,let url = panel.url else {return}
        if jobs.contains(where:{$0.url.standardizedFileURL == url.standardizedFileURL || $0.homebrew?.source.standardizedFileURL == url.standardizedFileURL}) {alert(L("Wähle für den Export einen neuen Dateinamen.", "Choose a new filename for the export."));return}
        do {try Disk.xml(draft).write(to:url,options:.atomic); message(L("Kopie gesichert", "Copy saved"))} catch {alert(error.localizedDescription)}
    }
    func save(andStart: Bool = false) {
        guard !snapshotMode, !busy, let job = selected, !job.readOnly, dirty else { return }
        let label = draft["Label"] as? String ?? ""
        if let brew = job.homebrew, label != brew.label {
            alert(L("Die Homebrew-Kennung „\(brew.label)“ muss erhalten bleiben. Für eine andere Kennung kannst du den Dienst duplizieren.", "Keep the Homebrew label “\(brew.label)”. To use a different label, duplicate the service."))
            return
        }
        if label.isEmpty || label.contains("/") || label.rangeOfCharacter(from: .controlCharacters) != nil {
            alert(L("Gib zuerst eine gültige Kennung ein.", "Enter a valid label first.")); return
        }
        if !temporary && ((try? Data(contentsOf:job.url)) != previousData || previousData == nil) {alert(L("Die Datei hat sich außerhalb der App geändert. Sichere eine Kopie oder lade die Datei erneut.", "The file changed outside the app. Save a copy or reload the file."));return}
        if job.domain != .templates && jobs.contains(where:{$0.id != job.id && $0.label == label && $0.domain.daemon == job.domain.daemon && ![.templates,.brew].contains($0.domain)}) &&
            (temporary || label != job.label) {
            alert(L("Die Kennung ist im selben Laufzeitbereich bereits vorhanden. Wähle eine andere Kennung.", "This label is already in use in the same domain. Choose a different label."))
            return
        }
        if job.loaded && label != job.label {alert(L("Entlade zuerst die bisherige Kennung. Sichere dazu bei Bedarf eine Kopie deines Entwurfs.", "Unload the service with the original label first. Save a copy of your draft if needed."));return}
        let original = draft
        let previous = temporary ? nil : previousData
        var updated = job
        updated.plist = job.domain == .templates ? original : (Disk.expanded(original, label: label) as? Fields ?? original)
        updated.error = nil
        let prompt = SavePrompt(job: updated, start: andStart)
        let mode: SaveMode
        if let first = findings.first(where: \.severe) {
            guard confirm(L("Trotz Hinweis sichern?", "Save despite the warning?"), first.message, ok: L("Nur sichern", "Save Only")) else { return }
            mode = .only
        } else if job.domain == .templates {
            mode = .only
        } else {
            guard let choice = prompt.choose() else { return }
            mode = choice
        }
        guard choice == job.id, !busy else { return }
        if mode != .only, selected?.matchesStatus(of: job) != true {
            alert(L("Der Dienststatus hat sich geändert. Prüfe den aktuellen Zustand und sichere erneut.", "The service status changed. Review the current status and save again."))
            return
        }
        executing = true
        banner = ""
        transition = mode.transition(for: updated).flatMap { ServiceTransition($0, jobs: [updated], saving: true) }
        saveProgress = mode == .only ? L("Sichern …", "Saving…") : prompt.title(for: mode) + L(" …", "…")
        onStatusUpdate?()
        DispatchQueue.global(qos: .userInitiated).async { [updated] in
            let result = Result { try Services.save(updated, previous: previous, mode: mode) }
            DispatchQueue.main.async {
                self.finishSave(result, job: updated, original: original, mode: mode)
            }
        }
    }

    private func finishSave(_ result: Result<SaveOutcome, Error>, job: Service, original: Fields, mode: SaveMode) {
        executing = false
        saveProgress = nil
        refreshAgain = false
        switch result {
        case .success(let outcome):
            var job = job
            if let brew = job.homebrew { job.url = brew.configuration }
            if choice == job.id {
                if NSDictionary(dictionary: draft).isEqual(to: original) {
                    bind(job)
                } else {
                    // Retain edits made while macOS was processing the request.
                    selected = job
                    temporary = false
                    previousData = try? Disk.xml(job.plist)
                    dirty = true
                }
            }
            paths([job.url], add: true, domain: job.domain)
            modified[job.id] = try? job.url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
            if let i = jobs.firstIndex(where: { $0.id == job.id }) { jobs[i] = job }
            if case .savedButNotApplied = outcome { transition = nil }
            onStatusUpdate?()
            refresh()
            if case .savedButNotApplied(let reason) = outcome {
                alert(L("\(job.label)\n\n\(reason)\n\nBitte prüfe den Dienststatus. Die Änderungen sind bereits gespeichert.", "\(job.label)\n\n\(reason)\n\nCheck the service status. Your changes have already been saved."),
                      L("Gesichert, aber nicht vollständig angewendet", "Changes Saved but Only Partly Applied"))
            } else if mode == .only {
                message(L("Änderungen gesichert", "Changes saved"))
            }
        case .failure(let error):
            transition = nil
            onStatusUpdate?()
            refresh()
            if error is CancellationError { message(L("Sichern abgebrochen", "Save canceled")) }
            else { alert(error.localizedDescription, L("Sichern fehlgeschlagen", "Save Failed")) }
        }
    }
    func revert() {
        let needsRefresh = !temporary
        if discardDraft(confirm: discardOK), needsRefresh { refresh() }
    }

    @discardableResult
    func discardDraft(confirm: () -> Bool) -> Bool {
        guard canRevert, let id = choice, confirm(), choice == id, canRevert else { return false }
        editorID = UUID()
        // bind removes an unsaved new entry when leaving it. Existing services
        // keep their selection, including any status update during confirmation.
        bind(temporary ? visible.first { $0.id != id } : selected)
        onStatusUpdate?()
        return true
    }
    var renameRestriction: String? {
        guard let target = renameTarget, let job = selected, job.id == target.id,
              job.domain == target.domain, job.url == target.url, job.label == target.label else {
            return L("Die Auswahl hat sich geändert. Öffne den Dialog für den gewünschten Dienst erneut.", "The selection changed. Reopen the dialog for the service you want to rename.")
        }
        if !job.canRenameOrDelete { return L("Dieser Dienst kann nicht umbenannt werden.", "This service cannot be renamed.") }
        if busy { return L("Warte, bis die laufende Aktion abgeschlossen ist.", "Wait for the current action to finish.") }
        if job.loaded { return L("Entlade den Dienst vor dem Umbenennen.", "Unload the service before renaming it.") }
        if temporary || dirty { return L("Sichere zuerst den aktuellen Entwurf.", "Save the current draft first.") }
        return nil
    }

    func rename(_ name:String) throws {
        if let reason = renameRestriction { throw Problem(reason) }
        guard let job = selected else { return }
        let name = try Disk.filename(name)
        let url = job.url.deletingLastPathComponent().appendingPathComponent(name+".plist")
        if url == job.url {tool = nil;return}
        guard let data = previousData, (try? Data(contentsOf:job.url)) == data else {throw Problem(L("Die Datei wurde außerhalb der App geändert.", "The file changed outside the app."))}
        var p = job.plist
        let sync = preferences.object(forKey:"syncName") as? Bool ?? true
        if sync {p["Label"] = name}
        let result = job.domain == .templates ? p : Disk.expanded(p,label:name) as? Fields ?? p
        try Disk.write(sync ? Disk.xml(result) : data,url:url,domain:job.domain,replacing:false)
        if job.isGlobal {try Services.trashGlobal(job.url)}
        else {try FileManager.default.trashItem(at:job.url,resultingItemURL:nil)}
        paths([job.url],add:false,domain:job.domain); paths([url],add:true,domain:job.domain)
        if let note = notes.removeValue(forKey:job.id) {notes[url.path] = note;preferences.set(notes,forKey:"notes")}
        if favorites.remove(job.id) != nil {favorites.insert(url.path);preferences.set(Array(favorites),forKey:"favorites")}
        if let folder = folders.removeValue(forKey:job.id) {folders[url.path] = folder;preferences.set(folders,forKey:"folders")}
        modified[job.id] = nil
        modified[url.path] = try? url.resourceValues(forKeys:[.contentModificationDateKey]).contentModificationDate
        afterRefresh = url.path; tool = nil; refresh()
    }
    // Removing a file does not require a valid launchd Label.
    func canRemoveDefinition(_ job: Service) -> Bool {
        job.canRenameOrDelete && !(temporary && choice == job.id)
    }

    func trash(_ requested: Service? = nil) {
        guard !snapshotMode, !busy, tool == nil, let job = requested ?? selected else { return }
        do {
            let removed = try removeDefinition(job, permanently: preferences.bool(forKey: "permanentRemoval")) { request in
                confirm(request.question, request.detail, ok: request.button, destructive: true)
            }
            if removed { refresh() }
        } catch { alert(error.localizedDescription) }
    }

    @discardableResult
    func removeDefinition(_ job: Service, permanently: Bool,
                          moveToTrash: (URL) throws -> Void = { try FileManager.default.trashItem(at: $0, resultingItemURL: nil) },
                          confirm: (DefinitionRemoval) -> Bool) throws -> Bool {
        guard canRemoveDefinition(job), !busy else {
            throw Problem(L("Diese Jobdefinition kann derzeit nicht gelöscht werden.", "This job definition cannot be deleted right now."))
        }
        guard !job.loaded else {
            throw Problem(L("Entlade „\(job.label)“ zuerst. Danach kannst du die Jobdefinition löschen.", "Unload “\(job.label)” first. Then you can delete the job definition."))
        }
        let changed = Problem(L("Die Datei ist nicht mehr lesbar oder wurde geändert. Aktualisiere die Ansicht und prüfe sie erneut.", "The file has changed or is no longer readable. Refresh the view and check it again."))
        let selectedTarget = job.id == choice
        let url = job.url
        guard let data = try? Data(contentsOf: url),
              !selectedTarget || previousData == data else { throw changed }
        if !selectedTarget, let date = modified[job.id],
           (try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) != date {
            throw changed
        }
        let request = DefinitionRemoval(url: url, discardsChanges: selectedTarget && dirty,
                                        permanent: permanently && !job.isGlobal && url.pathExtension.lowercased() == "plist")
        guard confirm(request) else { return false }

        // A refresh or external edit can occur while the confirmation is open.
        guard let current = jobs.first(where: { $0.id == job.id }), current.domain == job.domain,
              canRemoveDefinition(current), !current.loaded, !busy,
              (try? Data(contentsOf: url)) == data else { throw changed }
        if job.isGlobal { try Services.trashGlobal(url) }
        else if request.permanent { try FileManager.default.removeItem(at: url) }
        else { try moveToTrash(url) }

        let index = visible.firstIndex { $0.id == job.id } ?? 0
        paths([url], add: false, domain: job.domain)
        if favorites.remove(job.id) != nil { preferences.set(Array(favorites), forKey: "favorites") }
        if folders.removeValue(forKey: job.id) != nil { preferences.set(folders, forKey: "folders") }
        modified[job.id] = nil
        reports[job.id] = nil
        jobs.removeAll { $0.id == job.id }
        applyFilter()
        if choice == job.id {
            let remaining = visible
            bind(remaining.isEmpty ? nil : remaining[min(index, remaining.count - 1)])
        }
        message(request.permanent ? L("Jobdefinition gelöscht", "Job definition deleted") : L("Jobdefinition in den Papierkorb gelegt", "Job definition moved to the Trash"))
        onStatusUpdate?()
        return true
    }
    func requestBackground() {
        guard confirm(L("Hintergrundobjekte abfragen?", "Check background items?"), L("macOS kann für diese Abfrage eine Freigabe anfordern.", "macOS may ask for permission to check background items."),ok:L("Abfragen", "Check")) else {return}
        do {background = try Services.readBackgroundItems();refresh();message(L("Hintergrundstatus geladen", "Background status updated"))}
        catch {alert(error.localizedDescription)}
    }
    func run(_ action:ServiceAction, for requested:[Service]? = nil, signal:ProcessSignal? = nil) {
        guard !snapshotMode,!busy else {return}
        if signal != nil {
            guard let requested, requested.count == 1, let recipient = requested.first,
                  canSendSignal(to: recipient) else {
                message(L("Der Prozess hat sich geändert. Bitte prüfe die PID erneut.", "The process has changed. Check the PID again."))
                return
            }
        }
        let list = requested?.compactMap(currentService) ?? [selected].compactMap{$0}
        guard !list.isEmpty, list.count == (requested?.count ?? 1) else {
            message(L("Die Auswahl hat sich geändert. Bitte aktualisiere die Dienstliste.", "The selection changed. Refresh the service list."))
            return
        }
        let stopping = action == .stop && signal == nil
        for job in list {
            if let reason = restriction(for: action, on: job) {
                message(reason)
                return
            }
        }
        if dirty, list.contains(where: { $0.id == choice }), action == .start || action == .restart {
            guard list.count == 1 else { message(L("Sichere zuerst den bearbeiteten Dienst.", "Save your changes to the service first.")); return }
            save(andStart: true)
            return
        }
        let title = signal.map { value in L("\(value.title) senden", "Send \(value.title)") } ?? action.title
        var detail = list.map{$0.label}.joined(separator:"\n") + ((action == .start && list.contains(where:{!$0.loaded})) ? L("\nNicht geladene Dienste werden zuvor geladen.", "\nServices that aren’t loaded will be loaded first.") : "")
        if let signal, let pid = list.first?.pid {
            detail += "\nPID \(pid)\n\n\(signal.explanation)"
        } else if stopping {
            detail += L("\n\nmacOS kann das Beenden nach einer Wartezeit erzwingen. Die Definition bleibt geladen, sodass der Prozess bei Bedarf erneut starten kann.", "\n\nAfter a timeout, macOS may force the process to quit. The definition stays loaded, so the process can start again when needed.")
        } else if action == .disable {
            detail += L("\n\nDie macOS-Systemvorgabe sperrt das Laden und hat Vorrang vor der Dienstdatei. Ein bereits geladener Dienst bleibt bis zum Entladen verfügbar.", "\n\nThe macOS override blocks loading and takes precedence over the service file. A loaded service remains available until you unload it.")
        } else if action == .enable {
            detail += L("\n\nDie macOS-Systemvorgabe erlaubt das Laden und hat Vorrang vor der Dienstdatei. Der Ladestatus bleibt unverändert.", "\n\nThe macOS override allows loading and takes precedence over the service file. The current load status stays the same.")
            if list.first?.backgroundDisabled == true {
                detail += L("\n\nDas Hintergrundobjekt bleibt in den Systemeinstellungen gesperrt.", "\n\nThe background item remains blocked in System Settings.")
            }
        }
        if (action == .enable || action == .disable) && list.first?.overrideDisabled == nil {
            detail += L("\n\nDu kannst die feste Vorgabe später ändern. Ein Wechsel zurück zu „Keine Vorgabe“ ist in Stoker nicht möglich.", "\n\nYou can change this override later. Stoker can’t switch back to “No Override”.")
        }
        guard confirm(title+"?",detail,ok:title,destructive:signal?.id == SIGKILL) else {return}
        // A refresh can complete while the confirmation dialog is open.
        let confirmed = list.compactMap(currentService)
        guard confirmed.count == list.count, zip(confirmed, list).allSatisfy({ current, original in
            current.matchesStatus(of: original) && canRun(action, on: current)
        }) else {
            message(L("Der Dienststatus hat sich geändert. Bitte prüfe die Auswahl erneut.", "The service status changed. Check your selection again."))
            return
        }
        perform(confirmed,action:action,signal:signal)
    }
    private func perform(_ list:[Service],action:ServiceAction,signal:ProcessSignal?) {
        executing = true
        transition = signal == nil ? ServiceTransition(action, jobs: list) : nil
        stopNotice = nil
        banner = ""
        onStatusUpdate?()
        DispatchQueue.global(qos:.userInitiated).async {
            var issues:[String] = []
            var cancelled = false
            for j in list {
                do {
                    if let signal { try Services.signal(signal, on: j) }
                    else {try Services.execute(action,on:j)}
                } catch is CancellationError {
                    cancelled = true
                    break
                } catch {issues.append(j.label + "\n" + error.localizedDescription)}
            }
            let result = issues.joined(separator:"\n\n")
            DispatchQueue.main.async { [cancelled] in
                self.executing = false
                if !result.isEmpty || cancelled { self.transition = nil }
                self.onStatusUpdate?()
                self.refreshAgain = false; self.refresh()
                if !result.isEmpty { self.alert(result) }
                else if cancelled { self.message(L("Aktion abgebrochen", "Action canceled")) }
                else if self.transition == nil { self.message(L("Aktion ausgeführt", "Action completed")) }
            }
        }
    }
}

