import SwiftUI
import AppKit

extension EnvironmentValues {
    @Entry var narrowEditor = false
}

// All controls write through to the same draft. No launchd or disk operations here.
private enum EditorSection: String, CaseIterable {
    case command = "Programm"
    case triggers = "Startbedingungen"
    case execution = "Umgebung"
    case logging = "Ein- und Ausgabe"
    case session = "Benutzer und Sitzung"
    case performance = "Prozess und Ressourcen"
    case services = "Kommunikation"
    case other = "Weitere Eigenschaften"

    var title: String {
        switch self {
        case .command: L(rawValue, "Program")
        case .triggers: L(rawValue, "Start Conditions")
        case .execution: L(rawValue, "Environment")
        case .logging: L(rawValue, "Input and Output")
        case .session: L(rawValue, "User and Session")
        case .performance: L(rawValue, "Process and Resources")
        case .services: L(rawValue, "Communication")
        case .other: L(rawValue, "Additional Properties")
        }
    }

    var icon: String {
        switch self {
        case .command: "terminal"
        case .triggers: "clock"
        case .execution: "folder"
        case .logging: "text.alignleft"
        case .session: "person"
        case .performance: "gauge.with.dots.needle.67percent"
        case .services: "network"
        case .other: "slider.horizontal.3"
        }
    }
}

private struct ServiceKey: Identifiable {
    let id: String
    private let german: String
    private let english: String
    var label: String { L(german, english) }
    let section: EditorSection
    let initial: Any
    init(_ section: EditorSection, _ key: String, _ german: String, _ english: String, _ initial: Any = "") {
        self.id = key
        self.german = german
        self.english = english
        self.section = section
        self.initial = initial
    }
    static let all: [ServiceKey] = [
        .init(.command, "Label", "Kennung", "Label"),
        .init(.command, "Program", "Programm", "Program"),
        .init(.command, "BundleProgram", "Pfad im App-Paket", "Path in App Bundle"),
        .init(.command, "ProgramArguments", "Argumente", "Arguments", [String]()),
        .init(.command, "EnableGlobbing", "Platzhalter in Argumenten auflösen", "Expand Wildcards in Arguments", true),
        .init(.triggers, "RunAtLoad", "Beim Laden starten", "Run at Load", true),
        .init(.triggers, "KeepAlive", "Aktiv halten", "Keep Alive", true),
        .init(.triggers, "StartInterval", "Intervall", "Interval", 60),
        .init(.triggers, "StartCalendarInterval", "Kalender", "Calendar", ["Hour": 9, "Minute": 0]),
        .init(.triggers, "StartOnMount", "Beim Einbinden eines Volumes starten", "Start When a Volume Is Mounted", true),
        .init(.triggers, "WatchPaths", "Überwachte Pfade", "Watched Paths", [String]()),
        .init(.triggers, "QueueDirectories", "Warteschlangen", "Queue Directories", [String]()),
        .init(.triggers, "LaunchOnlyOnce", "Nur einmal starten", "Launch Only Once", true),
        .init(.triggers, "OnDemand", "Bei Bedarf starten", "Start on Demand", true),
        .init(.execution, "WorkingDirectory", "Arbeitsordner", "Working Directory"),
        .init(.execution, "EnvironmentVariables", "Umgebungsvariablen", "Environment Variables", [String: String]()),
        .init(.execution, "RootDirectory", "Stammordner", "Root Directory"),
        .init(.execution, "Umask", "Dateimaske", "File Mask", 0),
        .init(.execution, "AssociatedBundleIdentifiers", "Zugeordnete Apps", "Associated Apps", [String]()),
        .init(.logging, "StandardInPath", "Eingabe", "Standard Input"),
        .init(.logging, "StandardOutPath", "Ausgabe", "Standard Output"),
        .init(.logging, "StandardErrorPath", "Fehlerausgabe", "Standard Error"),
        .init(.logging, "Debug", "Debugmeldungen protokollieren", "Log Debug Messages", true),
        .init(.logging, "WaitForDebugger", "Auf Debugger warten", "Wait for Debugger", true),
        .init(.session, "UserName", "Benutzername", "Username"),
        .init(.session, "GroupName", "Gruppe", "Group"),
        .init(.session, "InitGroups", "Zusätzliche Gruppen übernehmen", "Include Supplementary Groups", true),
        .init(.session, "SessionCreate", "Eigene Sitzung erstellen", "Create a Separate Session", true),
        .init(.session, SessionTypes.key, "Sitzungstyp", "Session Type", SessionTypes.Choice.aqua.rawValue),
        .init(.session, "LimitLoadToHosts", "Zulässige Hosts", "Allowed Hosts", [String]()),
        .init(.session, "LimitLoadFromHosts", "Ausgeschlossene Hosts", "Excluded Hosts", [String]()),
        .init(.performance, "ProcessType", "Prozesstyp", "Process Type", "Standard"),
        .init(.performance, "POSIXSpawnType", "Starttyp", "Launch Type", "Standard"),
        .init(.performance, "ThrottleInterval", "Mindestabstand", "Minimum Interval", 10),
        .init(.performance, "ExitTimeOut", "Frist zum Beenden", "Exit Timeout", 20),
        .init(.performance, "TimeOut", "Leerlaufzeit", "Idle Timeout", 30),
        .init(.performance, "Nice", "Priorität", "Priority", 0),
        .init(.performance, "HardResourceLimits", "Harte Obergrenzen", "Hard Resource Limits", [String: Int]()),
        .init(.performance, "SoftResourceLimits", "Weiche Obergrenzen", "Soft Resource Limits", [String: Int]()),
        .init(.performance, "LowPriorityIO", "Ein- und Ausgabe nachrangig behandeln", "Low-Priority I/O", true),
        .init(.performance, "LowPriorityBackgroundIO", "Hintergrundzugriffe nachrangig behandeln", "Low-Priority Background I/O", true),
        .init(.performance, "MaterializeDatalessFiles", "Cloud-Dateien lokal bereitstellen", "Download Cloud Files Locally", true),
        .init(.performance, "EnableTransactions", "Transaktionen erlauben", "Allow Transactions", true),
        .init(.performance, "EnablePressuredExit", "Beenden bei Speicherdruck erlauben", "Allow Exit Under Memory Pressure", true),
        .init(.performance, "AbandonProcessGroup", "Kindprozesse weiterlaufen lassen", "Keep Child Processes Running", true),
        .init(.performance, "LegacyTimers", "Klassische Timer verwenden", "Use Legacy Timers", true),
        .init(.services, "MachServices", "Mach-Dienste", "Mach Services", [String: Bool]()),
        .init(.services, "Sockets", "Sockets", "Sockets", [String: Any]()),
        .init(.services, "LaunchEvents", "Start-Ereignisse", "Launch Events", [String: Any]()),
        .init(.services, "inetdCompatibility", "inetd-Kompatibilität", "inetd Compatibility", ["Wait": false]),
        .init(.other, "Disabled", "Automatisches Laden deaktivieren", "Disable Automatic Loading", true)
    ]
    static let names = Set(all.map(\.id))
    func available(forDaemon daemon: Bool?) -> Bool {
        id != SessionTypes.key || daemon != true
    }
    var schedulePreview: String? {
        if id == "StartInterval", let seconds = initial as? Int { return L("Alle \(seconds) s", "Every \(seconds) s") }
        if id == "StartCalendarInterval", let time = initial as? [String: Int],
           let hour = time["Hour"], let minute = time["Minute"] {
            return String(format: L("Täglich %02d:%02d Uhr", "Daily at %02d:%02d"), hour, minute)
        }
        return nil
    }
    var daemonOnly: Bool {
        ["UserName", "GroupName", "RootDirectory", "InitGroups", "SessionCreate"].contains(id)
    }
    var deprecated: Bool {
        ["OnDemand", "LimitLoadFromHosts", "LimitLoadToHosts", "TimeOut"].contains(id)
    }
    var legacy: Bool { ["OnDemand", "LimitLoadFromHosts", "LimitLoadToHosts"].contains(id) }
}

private struct EditorCard<Content: View>: View {
    @Environment(\.narrowEditor) private var narrow
    let section: EditorSection
    var add: (() -> Void)? = nil
    @ViewBuilder var content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 8) {
                Image(systemName: section.icon)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(Color.active)
                    .frame(width: 19)
                Text(section.title).font(.system(size: 15, weight: .semibold)).foregroundStyle(Color.ink)
                Spacer()
                if let add {
                    Button(action: add) {
                        Label(L("Schlüssel", "Key"), systemImage: "plus")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(Color.active)
                            .padding(.horizontal, 9).frame(height: 23)
                            .background(Color.focus, in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .keyboardShortcut("p", modifiers: [.command, .shift])
                    .help(L("Schlüssel hinzufügen (⇧⌘P)", "Add Keys (⇧⌘P)"))
                }
            }
            Divider()
            content()
        }
        .padding(narrow ? 12 : 16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.paper, in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color.rule, lineWidth: 1))
        .shadow(color: .black.opacity(0.025), radius: 2, y: 1)
    }
}

private struct EditorAction: View {
    let icon: String
    let title: String
    let action: () -> Void
    init(_ icon: String, _ title: String, _ action: @escaping () -> Void) {
        self.icon = icon
        self.title = title
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 13, weight: .medium))
                .frame(width: 20, height: 23)
                .contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .help(title).accessibilityLabel(title)
    }
}

private struct EditorInputStyle: TextFieldStyle {
    func _body(configuration: TextField<Self._Label>) -> some View {
        configuration.textFieldStyle(.plain)
            .lineLimit(1).truncationMode(.middle)
            .padding(.horizontal, 9).frame(minHeight: 28)
            .background(Color.canvas.opacity(0.7), in: RoundedRectangle(cornerRadius: 6))
            .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.rule))
    }
}

struct KeyPalette: View {
    @Binding var plist: [String: Any]
    @Binding var isPresented: Bool
    let daemon: Bool?
    @AppStorage("hideDeprecatedKeys") private var hideDeprecated = false
    @AppStorage("hideUnsupportedKeys") private var hideLegacy = false
    @AppStorage("hideDaemonKeys") private var hideDaemon = false
    @State private var section: EditorSection?
    @State private var search = ""
    @State private var selected: Set<String> = []
    @FocusState private var focused: Bool

    private var available: [ServiceKey] {
        ServiceKey.all.filter { plist[$0.id] == nil && $0.available(forDaemon: daemon) }
    }

    private var entries: [ServiceKey] {
        available.filter {
            (section == nil || section == $0.section) &&
            !(hideDeprecated && $0.deprecated) && !(hideLegacy && $0.legacy) &&
            !(daemon == false && hideDaemon && $0.daemonOnly) &&
            (search.isEmpty || ($0.label + " " + $0.id).localizedCaseInsensitiveContains(search))
        }
    }

    private func checked(_ id: String) -> Binding<Bool> {
        Binding(get: { selected.contains(id) }, set: { enabled in
            if enabled { selected.insert(id) } else { selected.remove(id) }
        })
    }

    func add(_ ids: Set<String>) {
        guard isPresented else { return }
        let items = available.filter { ids.contains($0.id) }
        guard !items.isEmpty else { return }
        // Use the original draft for dependent defaults and register one undo step.
        let original = plist
        var updated = original
        for item in items {
            if item.id == "ProgramArguments", let cmd = original["Program"] as? String, !cmd.isEmpty {
                updated[item.id] = [cmd]
            } else if item.id == "Program", let first = (original["ProgramArguments"] as? [String])?.first {
                updated[item.id] = first
            } else {
                updated[item.id] = item.initial
            }
        }
        plist = updated
        isPresented = false
    }

    private func row(_ item: ServiceKey) -> some View {
        Toggle(isOn: checked(item.id)) {
            HStack(spacing: 8) {
                Image(systemName: item.section.icon).frame(width: 22)
                Text(item.label)
                if let preview = item.schedulePreview {
                    Text(preview).font(.caption).foregroundStyle(.secondary)
                }
                if item.deprecated || (item.daemonOnly && daemon == false) {
                    Image(systemName: "info.circle").foregroundStyle(.secondary)
                        .help(item.deprecated ? L("Veralteter Schlüssel", "Deprecated key") : L("Nur für Daemons wirksam", "Applies only to daemons"))
                }
                Spacer()
                Text(item.id).font(.system(size: 11, design: .monospaced)).foregroundStyle(.secondary)
            }
            .padding(.vertical, 4)
            .frame(minHeight: 32)
            .contentShape(Rectangle())
        }
        .toggleStyle(.checkbox)
        .accessibilityLabel(item.label)
        .accessibilityIdentifier(item.id)
        .padding(.horizontal, 10)
        .background(selected.contains(item.id) ? Color.focus : Color.clear)
        .overlay(alignment: .bottom) { Divider().padding(.leading, 32) }
    }

    var body: some View {
        let visible = entries
        let chosen = selected.intersection(available.map(\.id))
        let hidden = chosen.subtracting(visible.map(\.id)).count
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text(L("Schlüssel hinzufügen", "Add Keys")).font(.title2.bold())
                Spacer()
                if !chosen.isEmpty {
                    Button(L("Auswahl aufheben", "Deselect All")) { selected.removeAll() }.buttonStyle(.link)
                }
            }
            HStack {
                TextField(L("Schlüssel oder Funktion suchen", "Search keys or features"), text: $search)
                    .focused($focused)
                    .textFieldStyle(.roundedBorder)
                Picker(L("Bereich", "Section"), selection: $section) {
                    Text(L("Alle Bereiche", "All Sections")).tag(nil as EditorSection?)
                    ForEach(EditorSection.allCases, id: \.self) { s in Text(s.title).tag(Optional(s)) }
                }.labelsHidden().frame(width: 185)
                Menu {
                    Toggle(L("Veraltete Schlüssel ausblenden", "Hide Deprecated Keys"), isOn: $hideDeprecated)
                    Toggle(L("Alte Startregeln ausblenden", "Hide Legacy Start Rules"), isOn: $hideLegacy)
                    Toggle(L("Bei Agenten reine Daemon-Schlüssel ausblenden", "Hide Daemon-Only Keys for Agents"), isOn: $hideDaemon)
                } label: { Image(systemName: "line.3.horizontal.decrease.circle") }
                .menuStyle(.borderlessButton).fixedSize().help(L("Palette filtern", "Filter keys"))
            }
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(visible) { item in row(item) }
                }
            }
            .background(Color(nsColor: .textBackgroundColor))
            .clipShape(RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.rule))
            .overlay {
                if visible.isEmpty { Text(L("Keine weiteren Schlüssel für diese Auswahl", "No more keys match this selection")).foregroundStyle(.secondary) }
            }
            HStack {
                Text(chosen.isEmpty ? L("\(visible.count) verfügbar", "\(visible.count) available") : L("\(chosen.count) ausgewählt", "\(chosen.count) selected"))
                    .foregroundStyle(chosen.isEmpty ? Color.secondary : Color.active)
                if hidden > 0 { Text(L("(\(hidden) ausgeblendet)", "(\(hidden) hidden)")).foregroundStyle(.secondary) }
                Spacer()
                Button(L("Abbrechen", "Cancel")) { isPresented = false }.keyboardShortcut(.cancelAction)
                Button(L("Hinzufügen", "Add")) { add(chosen) }
                    .keyboardShortcut(.defaultAction).disabled(chosen.isEmpty)
            }
        }
        .frame(width: 540, height: 420)
        .padding(22)
        .onAppear { focused = true }
    }
}

struct StandardEditor: View {
    @Environment(\.narrowEditor) private var narrow
    @Binding var plist: [String: Any]
    let onSchedule: () -> Void
    var daemon: Bool? = nil
    var readOnly = false
    var homebrew = false
    @State private var showingPalette = false
    @State private var browsingExtras = false
    @State private var pendingRemoval: String?

    private func value(_ key: String, fallback: Any = "") -> Binding<Any> {
        Binding(get: { plist[key] ?? fallback }, set: { plist[key] = $0 })
    }

    private func string(_ key: String) -> Binding<String> {
        Binding(get: { plist[key] as? String ?? "" }, set: { plist[key] = $0 })
    }

    private func choose(_ binding: Binding<String>, directory: Bool = false, paths: Bool = false) {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = directory || paths
        panel.canChooseFiles = !directory || paths
        panel.allowsMultipleSelection = false
        panel.showsHiddenFiles = true
        if panel.runModal() == .OK, let url = panel.url { binding.wrappedValue = url.path }
    }

    private func title(_ text: String) -> some View {
        Text(text).font(.system(size: 13)).foregroundStyle(Color.muted)
            .frame(width: narrow ? nil : 114, alignment: .leading)
    }

    private func labeled(_ name: String, top: Bool = false, @ViewBuilder content: () -> some View) -> some View {
        let layout = narrow ? AnyLayout(VStackLayout(alignment: .leading, spacing: 5))
                            : AnyLayout(HStackLayout(alignment: top ? .top : .center, spacing: 8))
        return layout {
            title(name).frame(height: narrow ? nil : 28)
            HStack(spacing: 8) { content() }
        }
    }

    private func hint(_ text: String) -> some View {
        Label(text, systemImage: "exclamationmark.triangle")
            .font(.callout).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
    }

    private func remove(_ key: String) -> some View {
        EditorAction("minus.circle", L("\(key) entfernen", "Remove \(key)")) {
            if let values = plist[key] as? [Any], !values.isEmpty { pendingRemoval = key }
            else if let values = plist[key] as? [String: Any], !values.isEmpty { pendingRemoval = key }
            else { plist.removeValue(forKey: key) }
        }
            .foregroundStyle(.secondary)
    }

    @ViewBuilder private func fileMenu(_ path: String) -> some View {
        if path.hasPrefix("/") && FileManager.default.fileExists(atPath: path) {
            let file = URL(fileURLWithPath: path)
            Button(L("Im Finder zeigen", "Show in Finder")) { NSWorkspace.shared.activateFileViewerSelecting([file]) }
            let editor = UserDefaults.standard.string(forKey: "textEditor") ?? ""
            let application = editor.isEmpty ? NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.TextEdit") : URL(fileURLWithPath: editor)
            if let application {
                Button(L("In \(application.deletingPathExtension().lastPathComponent) bearbeiten", "Edit in \(application.deletingPathExtension().lastPathComponent)")) {
                    NSWorkspace.shared.open([file], withApplicationAt: application, configuration: .init()) { _, error in
                        if let error { DispatchQueue.main.async { NSAlert(error: error).runModal() } }
                    }
                }
            }
        }
    }

    private func field(_ key: String, _ label: String, placeholder: String = "") -> some View {
        let path = ["Program", "WorkingDirectory", "RootDirectory", "StandardInPath", "StandardOutPath", "StandardErrorPath"].contains(key)
        return labeled(label) {
            TextField(placeholder, text: string(key))
                .textFieldStyle(EditorInputStyle())
                .accessibilityLabel(label)
                .contextMenu { fileMenu(string(key).wrappedValue) }
            if path {
                EditorAction("folder", L("Pfad wählen", "Choose Path")) { choose(string(key), directory: key.hasSuffix("Directory")) }
            }
            if key != "Label" { remove(key) }
        }.help(key)
    }

    private func boolRow(_ key: String, _ label: String) -> some View {
        HStack(spacing: 8) {
            Toggle(label, isOn: Binding(get: { plist[key] as? Bool ?? false }, set: { plist[key] = $0 }))
                .toggleStyle(.switch).controlSize(.small)
                .frame(maxWidth: .infinity, alignment: .leading)
            if plist[key] != nil { remove(key) }
            else { Color.clear.frame(width: 20, height: 1) }
        }.help(key)
    }

    private func listValue(_ key: String, _ index: Int) -> Binding<String> {
        Binding(get: {
            let entries = plist[key] as? [String] ?? []
            return entries.indices.contains(index) ? entries[index] : ""
        }, set: { text in
            var entries = plist[key] as? [String] ?? []
            guard entries.indices.contains(index) else { return }
            entries[index] = text
            plist[key] = entries
        })
    }

    private func append(_ key: String) {
        var entries = plist[key] as? [String] ?? []
        if key == "ProgramArguments", entries.isEmpty, let path = plist["Program"] as? String {
            entries.append(path)
        }
        entries.append("")
        plist[key] = entries
    }

    private func list(_ key: String, _ label: String, firstAsProgram: Bool = false) -> some View {
        let strings = plist[key] as? [String] ?? []
        let start = firstAsProgram && !strings.isEmpty ? 1 : 0
        return VStack(alignment: .leading, spacing: 9) {
            if firstAsProgram, !strings.isEmpty {
                labeled(L("Programm", "Program")) {
                    TextField(L("Pfad zur ausführbaren Datei", "Path to executable"), text: listValue(key, 0))
                        .textFieldStyle(EditorInputStyle())
                        .accessibilityLabel(L("Programm", "Program"))
                        .contextMenu { fileMenu(listValue(key, 0).wrappedValue) }
                    EditorAction("folder", L("Programm auswählen", "Choose Program")) { choose(listValue(key, 0)) }
                    remove(key)
                }.help("ProgramArguments[0]")
            }
            labeled(label, top: true) {
                VStack(alignment: .leading, spacing: 7) {
                    ForEach(start..<strings.count, id: \.self) { index in
                        HStack(spacing: 6) {
                            Text("\(index)").font(.system(size: 11, design: .monospaced))
                                .foregroundStyle(.tertiary).frame(minWidth: 16)
                            TextField(L("Wert", "Value"), text: listValue(key, index)).textFieldStyle(EditorInputStyle())
                                .contextMenu { fileMenu(listValue(key, index).wrappedValue) }
                            if ["WatchPaths", "QueueDirectories"].contains(key) {
                                EditorAction("folder", L("Pfad wählen", "Choose Path")) {
                                    choose(listValue(key, index), directory: key == "QueueDirectories", paths: key == "WatchPaths")
                                }
                            }
                            if strings.count - start > 1 {
                                Menu {
                                    Button(L("Nach oben", "Move Up")) {
                                        var items = strings
                                        items.swapAt(index, index - 1)
                                        plist[key] = items
                                    }.disabled(index == start)
                                    Button(L("Nach unten", "Move Down")) {
                                        var items = strings
                                        items.swapAt(index, index + 1)
                                        plist[key] = items
                                    }.disabled(index == strings.count - 1)
                                } label: { Image(systemName: "arrow.up.arrow.down") }
                                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().help(L("Reihenfolge ändern", "Reorder"))
                            }
                            EditorAction("minus.circle", L("Eintrag entfernen", "Remove Entry")) {
                                var items = strings
                                items.remove(at: index)
                                if items.isEmpty { plist.removeValue(forKey: key) } else { plist[key] = items }
                            }.foregroundStyle(.secondary)
                        }
                    }
                    HStack {
                        Button { append(key) } label: {
                            Label(key == "ProgramArguments" ? L("Argument hinzufügen", "Add Argument") : L("Eintrag hinzufügen", "Add Entry"), systemImage: "plus")
                        }.buttonStyle(.borderless)
                        Spacer()
                        if plist[key] != nil && !firstAsProgram { remove(key) }
                    }.frame(minHeight: 25)
                }
            }.help(key)
        }
    }

    private var programHint: String? {
        if let issue = ProgramValidation.check(plist, daemon: daemon == true) { return issue.message }
        let args = plist["ProgramArguments"] as? [String] ?? []
        if args.contains(where: { [">", "<", ">>", "2>"].contains($0) }) {
            return L("Lege die Umleitung über „Ein- und Ausgabe“ fest.", "Configure redirection in Input and Output.")
        }
        if plist["EnableGlobbing"] as? Bool != true && args.contains(where: { $0.hasPrefix("~") }) {
            return L("Aktiviere die Auflösung von Platzhaltern für Argumente mit ~.", "Enable wildcard expansion for arguments containing ~.")
        }
        return nil
    }

    private var command: some View {
        EditorCard(section: .command, add: { showingPalette = true }) {
            if homebrew {
                labeled(L("Kennung", "Label")) {
                    Text(verbatim: plist["Label"] as? String ?? "").textSelection(.enabled).lineLimit(1)
                    Image(systemName: "lock").foregroundStyle(.secondary)
                }.help(L("Homebrew gibt die Kennung vor. Die übrigen Einstellungen kannst du bearbeiten.", "Homebrew assigns the label. You can edit the other settings."))
            } else {
                field("Label", L("Kennung", "Label"), placeholder: L("de.beispiel.dienst", "com.example.service"))
            }
            if plist["Program"] != nil || (plist["BundleProgram"] == nil && (plist["ProgramArguments"] as? [String] ?? []).isEmpty) {
                field("Program", L("Programm", "Program"), placeholder: L("Pfad zur ausführbaren Datei", "Path to executable"))
            }
            if plist["BundleProgram"] != nil { field("BundleProgram", L("Pfad im Paket", "Path in Bundle")) }
            if plist["ProgramArguments"] != nil && !(plist["ProgramArguments"] is [String]) {
                hint(L("Die Argumente müssen eine Liste aus Textwerten sein. Prüfe die Datentypen der Liste und ihrer Einträge.", "Arguments must be an array of strings. Check the type of the array and each entry."))
                PropertyNode(name: "ProgramArguments", value: value("ProgramArguments"), remove: {
                    plist.removeValue(forKey: "ProgramArguments")
                })
            } else {
                list("ProgramArguments", L("Argumente", "Arguments"), firstAsProgram: plist["Program"] == nil && plist["BundleProgram"] == nil)
            }
            if plist["EnableGlobbing"] != nil { boolRow("EnableGlobbing", L("Platzhalter in Argumenten auflösen", "Expand Wildcards in Arguments")) }
            if let programHint { hint(programHint) }
        }
    }

    private var scheduleDescription: String {
        var parts = [String]()
        if let n = plist["StartInterval"] as? Int {
            parts.append(L("Alle \(n) s", "Every \(n) s"))
        }
        let count = (plist["StartCalendarInterval"] as? [Any])?.count ?? (plist["StartCalendarInterval"] == nil ? 0 : 1)
        if count > 0 { parts.append(count == 1 ? L("1 Termin", "1 event") : L("\(count) Termine", "\(count) events")) }
        return parts.joined(separator: " · ")
    }

    private var triggers: some View {
        EditorCard(section: .triggers) {
            boolRow("RunAtLoad", L("Beim Laden starten", "Run at Load"))
            if let rules = plist["KeepAlive"] as? [String: Any] {
                dictionary("KeepAlive", L("Aktiv halten", "Keep Alive"))
                if rules["SuccessfulExit"] != nil {
                    hint(L("Die Bedingung „SuccessfulExit“ bewirkt auch einen Start beim Laden.", "The SuccessfulExit condition also causes the service to run at load."))
                }
            } else {
                let layout = narrow ? AnyLayout(VStackLayout(alignment: .leading, spacing: 6)) : AnyLayout(HStackLayout())
                layout {
                    boolRow("KeepAlive", L("Aktiv halten", "Keep Alive"))
                    Menu(L("Bedingungen", "Conditions")) {
                        Button(L("Nach Fehler neu starten", "Restart on Failure")) { plist["KeepAlive"] = ["SuccessfulExit": false] }
                        Button(L("Nach Erfolg neu starten", "Restart on Success")) { plist["KeepAlive"] = ["SuccessfulExit": true] }
                        Button(L("Nach Absturz neu starten", "Restart After a Crash")) { plist["KeepAlive"] = ["Crashed": true] }
                        Button(L("Pfad überwachen …", "Watch a Path…")) { plist["KeepAlive"] = ["PathState": ["/": true]] }
                        Button(L("Anderen Dienst prüfen …", "Check Another Service…")) { plist["KeepAlive"] = ["OtherJobEnabled": [L("Kennung", "Label"): true]] }
                    }.fixedSize().menuStyle(.borderlessButton)
                    .help(L("Nur unter einer Bedingung erneut starten", "Restart only when a condition is met"))
                }
            }
            HStack(spacing: 8) {
                Text(L("Zeitplan", "Schedule"))
                Spacer()
                if !scheduleDescription.isEmpty {
                    Text(scheduleDescription).foregroundStyle(.secondary)
                }
                Button(action: onSchedule) {
                    if narrow {
                        Image(systemName: "calendar").accessibilityLabel(L("Zeitplan bearbeiten", "Edit Schedule"))
                    } else {
                        Label(scheduleDescription.isEmpty ? L("Hinzufügen", "Add") : L("Bearbeiten", "Edit"), systemImage: "calendar")
                    }
                }
                if !scheduleDescription.isEmpty {
                    EditorAction("minus.circle", L("Zeitplan entfernen", "Remove Schedule")) { pendingRemoval = "Zeitplan" }
                        .foregroundStyle(.secondary)
                } else { Color.clear.frame(width: 20, height: 1) }
            }
            if let interval = plist["StartInterval"] as? Int {
                let throttle = plist["ThrottleInterval"] as? Int ?? 10
                if interval <= 0 || interval > Int(UInt32.max) {
                    hint(L("Das Intervall muss zwischen 1 und 4.294.967.295 Sekunden liegen.", "The interval must be between 1 and 4,294,967,295 seconds."))
                } else if interval < throttle {
                    hint(L("Der Mindestabstand von \(throttle) Sekunden übersteigt das gewählte Intervall.", "The minimum gap of \(throttle) seconds exceeds the selected interval."))
                }
            }
            ForEach(ServiceKey.all.filter { $0.section == .triggers && plist[$0.id] != nil && !["RunAtLoad", "KeepAlive", "StartInterval", "StartCalendarInterval"].contains($0.id) }) {
                option($0)
            }
        }
    }

    private func dictionary(_ key: String, _ label: String) -> some View {
        let options: [String]
        switch key {
        case "KeepAlive": options = ["SuccessfulExit", "Crashed", "PathState", "OtherJobEnabled", "AfterInitialDemand", "NetworkState"]
        case "SoftResourceLimits", "HardResourceLimits":
            options = ["CPU", "FileSize", "Data", "Stack", "Core", "ResidentSetSize", "MemoryLock", "NumberOfProcesses", "NumberOfFiles"]
        default: options = []
        }
        return VStack(alignment: .leading, spacing: 9) {
            HStack {
                Text(label).fontWeight(.medium)
                Spacer()
                if key == "Sockets" || key == "MachServices" {
                    Menu(key == "Sockets" ? L("Socket hinzufügen", "Add Socket") : L("Dienst hinzufügen", "Add Service")) {
                        if key == "Sockets" {
                            Button(L("Netzwerk", "Network")) { addEndpoint(key, attributes: ["SockServiceName": ""]) }
                            Button(L("Lokaler Pfad", "Local Path")) { addEndpoint(key, attributes: ["SockPathName": ""]) }
                        } else {
                            Button(L("Einfach", "Basic")) { addEndpoint(key, attributes: true) }
                            Button(L("Mit Optionen", "With Options")) { addEndpoint(key, attributes: ["ResetAtClose": false, "HideUntilCheckIn": false]) }
                        }
                    }.fixedSize()
                }
                if !options.isEmpty {
                    Menu(L("Regel hinzufügen", "Add Rule")) {
                        ForEach(options, id: \.self) { name in
                            Button(name) {
                                var map = plist[key] as? [String: Any] ?? [:]
                                if ["PathState", "OtherJobEnabled"].contains(name) { map[name] = [String: Bool]() }
                                else if key == "KeepAlive" { map[name] = true }
                                else { map[name] = 0 }
                                plist[key] = map
                            }.disabled((plist[key] as? [String: Any])?[name] != nil)
                        }
                    }.fixedSize()
                }
                remove(key)
            }
            PropertyChildren(value: value(key), context: key, compact: !["Sockets", "LaunchEvents", "MachServices"].contains(key))
            if let map = plist[key] as? [String: String], key == "EnvironmentVariables" {
                if map.values.contains(where: { $0.contains("$") || $0.hasPrefix("~") || $0.contains("*") }) {
                    hint(L("Umgebungsvariablen und Platzhalter werden in diesen Werten nicht aufgelöst.", "Environment variables and wildcards are not expanded in these values."))
                }
            }
        }.help(key)
    }

    private func addEndpoint(_ key: String, attributes: Any) {
        var records = plist[key] as? [String: Any] ?? [:]
        let stem = key == "Sockets" ? "Listeners" : (plist["Label"] as? String ?? L("Dienst", "Service"))
        var name = stem
        var index = 1
        while records[name] != nil { index += 1; name = stem + String(index) }
        records[name] = attributes
        plist[key] = records
    }

    private func mask(_ value: Int) -> some View {
        let names = [L("Besitzer", "Owner"), L("Gruppe", "Group"), L("Andere", "Others")]
        let modes = [L("Lesen", "Read"), L("Schreiben", "Write"), L("Ausführen", "Execute")]
        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(L("Dateimaske", "File Mask")).fontWeight(.medium)
                Spacer()
                Text(String(format: "%03o", value)).monospacedDigit().foregroundStyle(.secondary)
                remove("Umask")
            }
            Text(L("Markierte Rechte werden für neue Dateien gesperrt.", "Checked permissions are denied for new files.")).font(.callout).foregroundStyle(.secondary)
            Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 6) {
                GridRow {
                    Color.clear.frame(width: 1, height: 1)
                    ForEach(modes, id: \.self) { Text($0).font(.callout).gridColumnAlignment(.center) }
                }
                ForEach(0..<3, id: \.self) { row in
                    GridRow {
                        Text(names[row])
                        ForEach(0..<3, id: \.self) { col in
                            let bit = 1 << (8 - row * 3 - col)
                            Toggle(names[row] + " – " + modes[col], isOn: Binding(get: { value & bit != 0 }, set: { checked in
                                let updated = checked ? value | bit : value & ~bit
                                if plist["Umask"] is String {
                                    plist["Umask"] = "0" + String(updated, radix: 8)
                                } else {
                                    plist["Umask"] = updated
                                }
                            })).labelsHidden().toggleStyle(.checkbox)
                        }
                    }
                }
            }
        }.help("Umask")
    }

    private func maskNumber(_ raw: Any) -> Int? {
        if let n = raw as? Int { return n }
        guard let s = raw as? String else { return nil }
        if s.hasPrefix("0x") { return Int(s.dropFirst(2), radix: 16) }
        return Int(s, radix: s.hasPrefix("0") ? 8 : 10)
    }

    @ViewBuilder private func option(_ item: ServiceKey) -> some View {
        let key = item.id
        if let raw = plist[key] {
            if key == SessionTypes.key {
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Text(item.label).fontWeight(.medium)
                        if daemon != true {
                            Text(L("Mehrfachauswahl", "Multiple Selection")).font(.caption).foregroundStyle(Color.muted)
                        }
                        Spacer()
                        remove(key)
                    }
                    SessionTypePicker(plist: $plist, daemon: daemon == true)
                }
            } else if key == "Umask", let n = maskNumber(raw), (0...511).contains(n) {
                mask(n)
            } else if raw is [String: Any] {
                dictionary(key, item.label)
            } else if raw is [String] {
                list(key, item.label)
            } else if PropertyKind.of(raw) == .boolean {
                boolRow(key, item.label)
            } else if raw is String {
                if ["ProcessType", "POSIXSpawnType"].contains(key) {
                    HStack {
                        Text(item.label)
                        Spacer()
                        let options = ["Standard", "Background", "Adaptive", "Interactive"]
                        Picker(item.label, selection: string(key)) {
                            if !options.contains(raw as? String ?? "") { Text(raw as? String ?? "").tag(raw as? String ?? "") }
                            ForEach(options, id: \.self) { Text($0) }
                        }.labelsHidden().frame(width: 150)
                        remove(key)
                    }.help(key)
                } else {
                    field(key, item.label)
                }
            } else if let n = raw as? Int {
                let isDuration = ["ThrottleInterval", "ExitTimeOut", "TimeOut"].contains(key)
                HStack(spacing: 8) {
                    Text(item.label)
                    Spacer()
                    if key == "Umask" { Text(L("Oktal \(String(n, radix: 8))", "Octal \(String(n, radix: 8))")).foregroundStyle(.secondary) }
                    TextField(L("Wert", "Value"), value: Binding(get: { plist[key] as? Int ?? 0 }, set: { plist[key] = $0 }),
                              format: .number.grouping(.never))
                        .monospacedDigit().textFieldStyle(EditorInputStyle()).frame(width: 110)
                    if isDuration { Text(L("Sekunden", "seconds")).foregroundStyle(.secondary) }
                    remove(key)
                }.help(key)
                if key == "Nice" && !(-20...20).contains(n) { hint(L("Wähle eine Priorität zwischen −20 und 20.", "Choose a priority between −20 and 20.")) }
                if isDuration && !(0...Int(UInt32.max)).contains(n) {
                    hint(L("Erlaubt sind 0 bis 4.294.967.295 Sekunden.", "Enter a value between 0 and 4,294,967,295 seconds."))
                }
            } else {
                PropertyNode(name: key, value: value(key), remove: { plist.removeValue(forKey: key) })
            }
        }
    }

    @ViewBuilder private func group(_ section: EditorSection, inlineExtras: Bool) -> some View {
        // The activation panel owns the Disabled switch and key removal.
        let items = ServiceKey.all.filter { $0.section == section && $0.id != "Disabled" && plist[$0.id] != nil }
        let extra = (inlineExtras && section == .other ? plist.keys.filter { !ServiceKey.names.contains($0) } : []).sorted()
        if !items.isEmpty || !extra.isEmpty {
            EditorCard(section: section) {
                ForEach(items) { option($0) }
                if daemon == false && items.contains(where: \.daemonOnly) {
                    hint(L("Einige dieser Einstellungen wirken nur bei Daemons.", "Some of these settings apply only to daemons."))
                }
                ForEach(extra, id: \.self) { key in
                    PropertyNode(name: key, value: value(key), remove: { plist.removeValue(forKey: key) })
                }
                if section == .execution, let cwd = plist["WorkingDirectory"] as? String {
                    if !cwd.hasPrefix("/") {
                        hint(L("Gib für den Arbeitsordner einen absoluten Pfad an.", "Enter an absolute path for the working directory."))
                    } else if (try? URL(fileURLWithPath: cwd).resourceValues(forKeys: [.isDirectoryKey]).isDirectory) != true {
                        hint(L("Der Arbeitsordner wurde nicht gefunden.", "The working directory couldn’t be found."))
                    }
                }
                if section == .logging, (plist["WorkingDirectory"] as? String)?.hasPrefix("/") != true,
                   ["StandardOutPath", "StandardErrorPath"].compactMap({ plist[$0] as? String }).contains(where: { !$0.hasPrefix("/") }) {
                    hint(L("Relative Ausgabepfade benötigen einen absoluten Arbeitsordner.", "Relative output paths require an absolute working directory."))
                }
            }
        }
    }

    private func form(inlineExtras: Bool) -> some View {
        ScrollView {
            VStack(spacing: 16) {
                command
                triggers
                ForEach(Array(EditorSection.allCases.dropFirst(2)), id: \.self) {
                    group($0, inlineExtras: inlineExtras)
                }
                Button { showingPalette = true } label: { Label(L("Schlüssel hinzufügen", "Add Keys"), systemImage: "plus.circle") }
                    .buttonStyle(.borderless).padding(.bottom, 6)
            }
            .padding(narrow ? 10 : 20)
            .dropDestination(for: String.self) { ids, _ in
                guard !showingPalette, let id = ids.first, let item = ServiceKey.all.first(where: { $0.id == id }),
                      item.available(forDaemon: daemon), plist[id] == nil else { return false }
                plist[id] = item.initial
                return true
            }
        }
    }

    var body: some View {
        let layout = PropertyLayout(plist, knownKeys: ServiceKey.names)
        Group {
            switch layout {
            case .form:
                form(inlineExtras: true).disabled(readOnly)
            case .separateExtras where !browsingExtras:
                VStack(spacing: 0) {
                    form(inlineExtras: false).disabled(readOnly)
                    Divider()
                    Button { browsingExtras = true } label: {
                        Label(L("Weitere Eigenschaften", "Additional Properties"), systemImage: "folder")
                    }.padding(10)
                }
            case .separateExtras:
                PropertyBrowser(plist: $plist, readOnly: readOnly, backToForm: { browsingExtras = false })
            case .browser:
                PropertyBrowser(plist: $plist, readOnly: readOnly, homebrew: homebrew,
                                addKey: { showingPalette = true }, onSchedule: onSchedule)
            }
        }
        .onChange(of: layout) { _, _ in browsingExtras = false }
        .popover(isPresented: $showingPalette) {
            KeyPalette(plist: $plist, isPresented: $showingPalette, daemon: daemon)
        }
        .alert(L("„\(pendingRemoval ?? "")“ mit allen Einträgen entfernen?", "Remove “\(pendingRemoval == "Zeitplan" ? "Schedule" : pendingRemoval ?? "")” and all its entries?"),
               isPresented: Binding(get: { pendingRemoval != nil }, set: { if !$0 { pendingRemoval = nil } }),
               presenting: pendingRemoval) { key in
            Button(L("Abbrechen", "Cancel"), role: .cancel) {}
            Button(L("Entfernen", "Remove"), role: .destructive) {
                if key == "Zeitplan" {
                    plist.removeValue(forKey: "StartCalendarInterval")
                    plist.removeValue(forKey: "StartInterval")
                } else { plist.removeValue(forKey: key) }
            }
        }
    }
}

private enum PropertyKind: String, CaseIterable {
    case text = "Text"
    case integer = "Ganzzahl"
    case real = "Dezimal"
    case boolean = "Ja/Nein"
    case map = "Objekt"
    case array = "Liste"
    case date = "Datum"
    case data = "Daten"

    var title: String {
        switch self {
        case .text: rawValue
        case .integer: L(rawValue, "Integer")
        case .real: L(rawValue, "Decimal")
        case .boolean: L(rawValue, "Yes/No")
        case .map: L(rawValue, "Dictionary")
        case .array: L(rawValue, "Array")
        case .date: L(rawValue, "Date")
        case .data: L(rawValue, "Data")
        }
    }

    static func of(_ value: Any) -> PropertyKind {
        if let number = value as? NSNumber {
            if CFGetTypeID(number) == CFBooleanGetTypeID() { return .boolean }
            return ["f", "d"].contains(String(cString: number.objCType)) ? .real : .integer
        }
        if value is [String: Any] { return .map }
        if value is [Any] { return .array }
        if value is Date { return .date }
        if value is Data { return .data }
        return .text
    }
    var empty: Any {
        switch self {
        case .text: ""
        case .integer: 0
        case .real: 0.0
        case .boolean: false
        case .array: [Any]()
        case .map: [String: Any]()
        case .date: Date()
        case .data: Data()
        }
    }
    var isContainer: Bool { self == .map || self == .array }
}

private struct PropertyName: View {
    let name: String
    let change: (String) -> Bool
    @State private var draft: String?
    @FocusState private var editing: Bool
    @State private var invalid = false

    private func commit() {
        guard let candidate = draft, name != candidate else { return }
        if !candidate.isEmpty && change(candidate) { draft = nil }
        else { invalid = true; draft = nil }
    }

    var body: some View {
        TextField(L("Schlüssel", "Key"), text: Binding(get: { draft ?? name }, set: { draft = $0; invalid = false }))
            .focused($editing)
            .textFieldStyle(.plain)
            .font(.system(size: 12, design: .monospaced))
            .onSubmit { commit() }
            .onChange(of: editing) { _, active in if !active { commit() } }
            .help(L("\(name)\nSchlüssel umbenennen", "\(name)\nRename Key"))
            .alert(L("Dieser Schlüssel ist leer oder bereits belegt.", "This key is empty or already in use."), isPresented: $invalid) { Button("OK") {} }
    }
}

private struct PropertyScalar: View {
    @Binding var value: Any
    @State private var draft: String?
    @FocusState private var editing: Bool

    private var text: String {
        if let data = value as? Data { return data.base64EncodedString() }
        return String(describing: value)
    }
    private func parsed(_ string: String) -> Any? {
        switch PropertyKind.of(value) {
        case .integer: return Int(string)
        case .real:
            guard let real = Double(string.replacingOccurrences(of: ",", with: ".")), real.isFinite else { return nil }
            return real
        case .data: return Data(base64Encoded: string)
        default: return string
        }
    }

    var body: some View {
        switch PropertyKind.of(value) {
        case .boolean:
            Toggle((value as? Bool ?? false) ? L("Ja", "Yes") : L("Nein", "No"),
                   isOn: Binding(get: { value as? Bool ?? false }, set: { value = $0 }))
                .toggleStyle(.switch).controlSize(.small)
        case .date:
            DatePicker(L("Datum", "Date"), selection: Binding(get: { value as? Date ?? Date() }, set: { value = $0 }))
                .datePickerStyle(.compact).labelsHidden().controlSize(.small)
        default:
            HStack(spacing: 4) {
                TextField(PropertyKind.of(value) == .data ? "Base64" : L("Wert", "Value"), text: Binding(get: { draft ?? text }, set: { written in
                    draft = written
                    if let converted = parsed(written) { value = converted }
                }))
                .textFieldStyle(EditorInputStyle())
                .focused($editing)
                .onChange(of: editing) { _, active in if !active { draft = nil } }
                .onChange(of: text) { _, _ in
                    if !editing { draft = nil }
                }
                if let draft, parsed(draft) == nil {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                        .help(L("Ungültige Eingabe. Der letzte gültige Wert bleibt erhalten.", "Invalid input. The last valid value has been kept."))
                }
            }.frame(minWidth: 65)
        }
    }
}

// Load only visible rows of the current level. Moving into a group replaces
// the previous rows instead of nesting another stack of controls under each.
struct PropertyBrowser: View {
    @Environment(\.narrowEditor) private var narrow
    @Binding var plist: Fields
    let readOnly: Bool
    var homebrew = false
    var addKey: (() -> Void)? = nil
    var onSchedule: (() -> Void)? = nil
    var backToForm: (() -> Void)? = nil
    @State var location = PropertyLocation()
    @State private var filter = ""

    private var current: Binding<Any> {
        let target = location
        return Binding(get: { target.value(in: plist) ?? Fields() }, set: { updated in
            guard !readOnly, let root = target.replacing(in: plist, with: updated) else { return }
            plist = root
        })
    }

    private func move(to path: [PropertyStep]) {
        filter = ""
        location.path = path
    }

    var body: some View {
        let value = location.value(in: plist) ?? ""
        let map = value as? Fields
        let list = value as? [Any]
        let extras = backToForm != nil && location.path.isEmpty
        let entries = map?.keys.filter { !extras || !ServiceKey.names.contains($0) }
            .sorted().map(PropertyStep.key) ?? (list ?? []).indices.map(PropertyStep.index)
        let visible = filter.isEmpty ? entries : entries.filter { $0.name.localizedCaseInsensitiveContains(filter) }
        let title = location.path.last?.name ?? (extras ? L("Weitere Eigenschaften", "Additional Properties") : L("Eigenschaften", "Properties"))
        let children = PropertyChildren(value: current, context: title)
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                if !location.path.isEmpty {
                    GlyphButton("chevron.left", L("Zurück", "Back"), .active, size: 13) {
                        move(to: Array(location.path.dropLast()))
                    }
                } else if let backToForm {
                    GlyphButton("chevron.left", L("Zurück zum Formular", "Back to Form"), .active, size: 13, perform: backToForm)
                }
                Text(verbatim: title).font(.headline).lineLimit(1).truncationMode(.middle)
                    .help(location.path.map(\.name).joined(separator: " › "))
                Spacer(minLength: 0)
                Text(entries.count == 1 ? L("1 Eintrag", "1 entry") : L("\(entries.count) Einträge", "\(entries.count) entries"))
                    .foregroundStyle(Color.muted).font(.callout)
                if !readOnly {
                    if location.path.isEmpty, let addKey {
                        if let onSchedule {
                            GlyphButton("calendar", L("Zeitplan bearbeiten", "Edit Schedule"), .active, size: 14, perform: onSchedule)
                        }
                        Button(action: addKey) { Label(L("Schlüssel", "Key"), systemImage: "plus") }
                            .keyboardShortcut("p", modifiers: [.command, .shift])
                    } else if !location.path.isEmpty {
                        if narrow {
                            children.addControl.labelStyle(.iconOnly).help(L("Eintrag hinzufügen", "Add Entry"))
                        } else {
                            children.addControl
                        }
                    }
                }
            }.frame(height: 32).padding(.bottom, 6)
            TextField(L("Auf dieser Ebene suchen", "Search This Level"), text: $filter).textFieldStyle(.roundedBorder)
                .padding(.bottom, 10)
            Divider()
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(visible, id: \.self) { entry in
                        VStack(alignment: .leading, spacing: 0) {
                            Group {
                                if readOnly || (homebrew && location.path.isEmpty && entry == .key("Label")) {
                                    readOnlyRow(entry, entry.child(of: value) ?? "")
                                } else {
                                    children.row(entry, enter: { move(to: location.path + [entry]) })
                                }
                            }.padding(.vertical, 7)
                            Divider()
                        }
                    }
                }
            }
            .id(location)
            .accessibilityIdentifier("propertyRows")
            .overlay {
                if visible.isEmpty {
                    Text(entries.isEmpty ? L("Keine Einträge", "No Entries") : L("Keine Treffer", "No Results")).foregroundStyle(.secondary)
                }
            }
        }
        .padding(12)
        .background(Color.paper, in: RoundedRectangle(cornerRadius: 12))
        .padding(10)
        .onChange(of: map == nil && list == nil, initial: true) { _, missing in
            if missing { move(to: []) }
        }
    }

    @ViewBuilder private func readOnlyRow(_ step: PropertyStep, _ value: Any) -> some View {
        if let count = (value as? Fields)?.count ?? (value as? [Any])?.count {
            Button { move(to: location.path + [step]) } label: {
                HStack {
                    Image(systemName: "folder").foregroundStyle(Color.active)
                    Text(verbatim: step.name).lineLimit(1).truncationMode(.middle)
                    Spacer()
                    Text("\(count)").monospacedDigit().foregroundStyle(Color.muted)
                    Image(systemName: "chevron.right").font(.caption).foregroundStyle(Color.muted)
                }.frame(minHeight: 25).contentShape(Rectangle())
            }.buttonStyle(.plain).help(step.name)
        } else {
            VStack(alignment: .leading, spacing: 4) {
                Text(verbatim: step.name).foregroundStyle(Color.muted).font(.callout)
                Text(verbatim: displayValue(value)).monospaced().textSelection(.enabled)
            }
        }
    }

    private func displayValue(_ value: Any) -> String {
        if PropertyKind.of(value) == .boolean { return (value as? Bool) == true ? L("Ja", "Yes") : L("Nein", "No") }
        if let data = value as? Data { return data.base64EncodedString() }
        return String(describing: value)
    }
}

private struct PropertyChildren: View {
    @Binding var value: Any
    var context = ""
    var compact = false

    private func binding(_ step: PropertyStep) -> Binding<Any> {
        Binding(get: { step.child(of: value) ?? "" }, set: { new in
            if let updated = step.replacingChild(in: value, with: new) { value = updated }
        })
    }

    private func add(_ kind: PropertyKind = .text, after: Int? = nil) {
        if var map = value as? [String: Any] {
            let base = context == "EnvironmentVariables" ? "VARIABLE" : L("Schlüssel", "Key")
            var key = base
            var suffix = 2
            while map[key] != nil { key = base + "_\(suffix)"; suffix += 1 }
            map[key] = kind.empty
            value = map
        } else if var array = value as? [Any] {
            array.insert(kind.empty, at: after.map { min(array.count, $0 + 1) } ?? array.count)
            value = array
        }
    }

    @ViewBuilder func row(_ step: PropertyStep, enter: (() -> Void)? = nil) -> some View {
        switch step {
        case .key(let key):
            PropertyNode(name: key, value: binding(step), remove: {
                guard var current = value as? Fields else { return }
                current.removeValue(forKey: key)
                value = current
            }, rename: { next in
                guard var current = value as? Fields, current[next] == nil,
                      let old = current.removeValue(forKey: key) else { return false }
                current[next] = old
                value = current
                return true
            }, sibling: { add() }, compact: compact, enter: enter)
        case .index(let i):
            PropertyNode(name: step.name, value: binding(step), remove: {
                guard var current = value as? [Any], current.indices.contains(i) else { return }
                current.remove(at: i)
                value = current
            }, sibling: { add(after: i) }, compact: compact, enter: enter)
        }
    }

    @ViewBuilder var addControl: some View {
        if compact {
            Button { add(context == "MachServices" || context == "PathState" || context == "OtherJobEnabled" ? .boolean : .text) } label: {
                Label(context == "EnvironmentVariables" ? L("Variable hinzufügen", "Add Variable") : L("Eintrag hinzufügen", "Add Entry"), systemImage: "plus")
            }.buttonStyle(.borderless)
        } else {
            Menu {
                ForEach(PropertyKind.allCases, id: \.self) { kind in
                    Button(kind.title) { add(kind) }
                }
            } label: {
                Label(L("Eintrag hinzufügen", "Add Entry"), systemImage: "plus.circle")
            }.menuStyle(.borderlessButton).fixedSize()
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            if let map = value as? Fields {
                ForEach(map.keys.sorted(), id: \.self) { key in row(.key(key)) }
            } else if let items = value as? [Any] {
                ForEach(items.indices, id: \.self) { i in row(.index(i)) }
            }
            addControl
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct PropertyNode: View {
    @Environment(\.narrowEditor) private var narrow
    let name: String
    @Binding var value: Any
    let remove: () -> Void
    var rename: ((String) -> Bool)? = nil
    var sibling: (() -> Void)? = nil
    var compact = false
    var enter: (() -> Void)? = nil
    @State private var open = true
    @State private var nextKind: PropertyKind?
    @State private var confirmRemoval = false

    private var kind: PropertyKind { PropertyKind.of(value) }
    private var count: Int { (value as? [String: Any])?.count ?? (value as? [Any])?.count ?? 0 }
    private var needsConfirmation: Bool {
        kind.isContainer ? count > 0 : (value as? String)?.isEmpty != true
    }

    private func convert(_ to: PropertyKind) {
        let was = value
        let text = String(describing: was)
        switch to {
        case .text: value = kind.isContainer ? "" : text
        case .integer: value = Int(text) ?? 0
        case .real: value = Double(text) ?? 0
        case .boolean: value = ["1", "true", "yes", "ja"].contains(text.lowercased())
        default: value = to.empty
        }
        nextKind = nil
        open = true
    }

    @ViewBuilder private var disclosure: some View {
        if kind.isContainer {
            if let enter {
                EditorAction("chevron.right", L("Einträge öffnen", "Open Entries"), enter)
            } else {
                EditorAction(open ? "chevron.down" : "chevron.right", open ? L("Zuklappen", "Collapse") : L("Aufklappen", "Expand")) { open.toggle() }
            }
        } else if !compact { Color.clear.frame(width: 20, height: 1) }
    }

    @ViewBuilder private var key: some View {
        if let rename { PropertyName(name: name, change: rename) }
        else { Text(name).font(.system(size: 12, design: .monospaced)).lineLimit(1).help(name) }
    }

    private func selectKind(_ target: PropertyKind) {
        guard target != kind else { return }
        if needsConfirmation { nextKind = target } else { convert(target) }
    }

    @ViewBuilder private var editor: some View {
        if kind.isContainer {
            Text(count == 1 ? L("1 Eintrag", "1 entry") : L("\(count) Einträge", "\(count) entries")).foregroundStyle(.secondary)
        } else {
            PropertyScalar(value: $value).id(kind)
        }
    }

    @ViewBuilder private var actions: some View {
        if let sibling, !compact { EditorAction("plus.circle", L("Daneben einfügen", "Insert After"), sibling) }
        EditorAction("minus.circle", L("Eintrag entfernen", "Remove Entry")) {
            if kind.isContainer && count > 0 { confirmRemoval = true } else { remove() }
        }.foregroundStyle(.secondary)
    }

    @ViewBuilder private var typeMenu: some View {
        if !compact || kind.isContainer {
            Menu {
                ForEach(PropertyKind.allCases, id: \.self) { target in
                    Button(target.title) { selectKind(target) }.disabled(target == kind)
                }
            } label: { Text(kind.title) }
            .controlSize(.small)
            .frame(width: 85)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if narrow {
                HStack(spacing: 6) {
                    disclosure
                    key.frame(maxWidth: .infinity, alignment: .leading)
                    actions
                }
                HStack(spacing: 6) {
                    typeMenu
                    editor
                }
            } else {
                HStack(spacing: 6) {
                    disclosure
                    key.frame(minWidth: 65, idealWidth: 148, maxWidth: 180, alignment: .leading)
                    typeMenu
                    editor
                    Spacer(minLength: 0)
                    actions
                }
            }
            if enter == nil && open && kind.isContainer {
                AnyView(PropertyChildren(value: $value, context: name).padding(.leading, narrow ? 12 : 22))
            }
        }
        .alert(L("Datentyp ändern?", "Change Data Type?"), isPresented: Binding(get: { nextKind != nil }, set: { if !$0 { nextKind = nil } }), presenting: nextKind) { next in
            Button(L("Abbrechen", "Cancel"), role: .cancel) { nextKind = nil }
            Button(L("Ändern", "Change"), role: .destructive) { convert(next) }
        } message: { _ in Text(L("Dabei können der bisherige Wert und untergeordnete Einträge verloren gehen.", "The current value and its child entries may be lost.")) }
        .alert(L("„\(name)“ mitsamt allen Einträgen entfernen?", "Remove “\(name)” and all its entries?"), isPresented: $confirmRemoval) {
            Button(L("Abbrechen", "Cancel"), role: .cancel) {}
            Button(L("Entfernen", "Remove"), role: .destructive, action: remove)
        }
    }
}
