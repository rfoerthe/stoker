import SwiftUI
import AppKit

struct ToolSheet: View {
    @ObservedObject var desk: Desk
    let tool: Tool

    @ViewBuilder var body: some View {
        switch tool {
        case .help: HelpPanel()
        case .schedule:
            let editor = ScheduleEditor(plist: desk.editable)
            if #available(macOS 15, *) {
                editor.presentationSizing(.fitted)
            } else {
                editor
            }
        case .cron:
            let dialog = CronPanel(jobs: desk.jobs.map(\.plist), onImport: desk.prepareCron)
            if #available(macOS 15, *) {
                dialog.presentationSizing(.fitted)
            } else {
                dialog
            }
        case .loginItems:
            let dialog = LoginItemsPanel()
            if #available(macOS 15, *) {
                dialog.presentationSizing(.fitted)
            } else {
                dialog
            }
        case .new, .rename: DefinitionDialog(desk: desk, rename: tool == .rename)
        case .notes: NoteDialog(desk: desk)
        case .signal:
            let dialog = SignalDialog(desk: desk, target: desk.signalRecipient)
            if #available(macOS 15, *) {
                dialog.presentationSizing(.fitted)
            } else {
                dialog
            }
        case .changes: ChangesDialog(desk: desk)
        case .importFiles: ImportDialog(desk: desk)
        }
    }
}

struct ToolFrame<Content: View, Actions: View>: View {
    let title: String
    let icon: String
    let subtitle: String
    @ViewBuilder let content: () -> Content
    @ViewBuilder let actions: () -> Actions

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            HStack(spacing: 13) {
                Image(systemName: icon)
                    .font(.system(size: 21, weight: .medium))
                    .foregroundStyle(Color.active)
                    .frame(width: 44, height: 44)
                    .background(Color.focus, in: RoundedRectangle(cornerRadius: 12))
                VStack(alignment: .leading, spacing: 4) {
                    Text(title).font(.system(size: 19, weight: .semibold))
                    Text(subtitle).font(.callout).foregroundStyle(Color.muted)
                        .lineLimit(2).truncationMode(.middle).textSelection(.enabled)
                }
                Spacer(minLength: 0)
            }
            content()
            HStack(spacing: 9) { actions() }
        }
        .padding(24)
        .foregroundStyle(Color.ink)
        .frame(width: 520)
        .background(Color.canvas)
    }
}

private struct ToolButtons: View {
    let title: String
    var disabled = false
    let action: () -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        Spacer()
        Button(L("Abbrechen", "Cancel")) { dismiss() }
            .keyboardShortcut(.cancelAction).buttonStyle(CapsuleButton())
        Button(title, action: action)
            .keyboardShortcut(.defaultAction).buttonStyle(CapsuleButton(primary: true))
            .disabled(disabled)
    }
}

private struct DefinitionDialog: View {
    @ObservedObject var desk: Desk
    let rename: Bool
    @State private var name: String
    @State private var domain: Domain
    @State private var folder: URL?
    @State private var error: String?
    @FocusState private var focus: Bool

    init(desk: Desk, rename: Bool) {
        self.desk = desk
        self.rename = rename
        _name = State(initialValue: rename ? desk.renameTarget?.url.deletingPathExtension().lastPathComponent ?? "" : desk.defaultName)
        _domain = State(initialValue: rename ? desk.renameTarget?.domain ?? .user : desk.defaultDomain)
    }

    private var batch: Bool { !rename && desk.pending.count > 1 }
    private var destination: URL? {
        rename ? desk.renameTarget?.url.deletingLastPathComponent() : domain.directory ?? folder
    }
    private var title: String {
        if rename { return L("Dienst umbenennen", "Rename Service") }
        if batch { return L("\(desk.pending.count) Dienste importieren", "Import \(desk.pending.count) Services") }
        return domain == .templates ? L("Neue Vorlage", "New Template") : L("Neuer Dienst", "New Service")
    }
    private var subtitle: String {
        if rename { return desk.renameTarget?.label ?? L("Dienstdatei", "Service File") }
        if batch { return L("Für jeden Zeitplan wird eine eigene Datei angelegt.", "Each schedule will be saved in its own file.") }
        if domain == .templates { return L("Vorlagen lassen sich als Ausgangspunkt für Dienste verwenden.", "Use templates as a starting point for new services.") }
        return L("Du kannst den Entwurf vor dem Sichern bearbeiten.", "You can edit the draft before saving it.")
    }
    private var blocked: Bool {
        name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || destination == nil ||
            (rename && desk.renameRestriction != nil)
    }

    var body: some View {
        ToolFrame(title: title, icon: rename ? "pencil" : "doc.badge.plus", subtitle: subtitle) {
            VStack(alignment: .leading, spacing: 12) {
                if !rename {
                    Picker(L("Bereich", "Domain"), selection: $domain) {
                        ForEach(Domain.allCases.filter { !$0.readOnly }) { item in
                            Label(item.title, systemImage: item.symbol).tag(item)
                        }
                    }
                    .onChange(of: domain) { _, _ in error = nil }
                }
                HStack(spacing: 6) {
                    TextField(L("Dateiname", "File Name"), text: $name, prompt: Text("local.job"))
                        .textFieldStyle(.roundedBorder)
                        .focused($focus)
                        .onChange(of: name) { _, _ in error = nil }
                    if !name.hasSuffix(".plist") { Text(".plist").foregroundStyle(Color.muted) }
                }
                HStack {
                    Label(destination?.path ?? L("Kein Speicherort gewählt", "No location selected"), systemImage: "folder")
                        .foregroundStyle(Color.muted).font(.callout)
                        .truncationMode(.middle).lineLimit(1)
                        .help(destination?.path ?? "")
                    Spacer(minLength: 4)
                    if !rename && domain.directory == nil {
                        Button(L("Ordner wählen …", "Choose Folder…"), action: pickFolder)
                    }
                }
                if rename {
                    if let reason = desk.renameRestriction {
                        hint(reason, warn: true)
                    } else if preferences.object(forKey: "syncName") as? Bool ?? true {
                        hint(L("Die Kennung wird an den Dateinamen angepasst.", "The label will be updated to match the file name."))
                    } else {
                        hint(L("Die Kennung bleibt unverändert.", "The label will stay the same."))
                    }
                } else if batch {
                    let stem = (try? Disk.filename(name)) ?? name
                    hint(L("Die Dateinamen beginnen mit \(stem).plist und \(stem)-1.plist.", "File names will start with \(stem).plist and \(stem)-1.plist."))
                } else if domain == .globalDaemon || domain == .globalAgent {
                    hint(L("Zum Sichern ist die Freigabe eines Administrators erforderlich.", "Saving requires administrator approval."))
                } else if domain == .customDaemon || domain == .customAgent {
                    hint(L("Die Datei bleibt im gewählten Ordner und wird als eigener Dienst angezeigt.", "The file stays in the selected folder and appears as a custom service."))
                }
                if !rename, desk.seed?["BundleProgram"] != nil {
                    if domain == .templates {
                        hint(L("Diese Vorlage enthält einen Programmpfad innerhalb einer App. Du kannst sie bearbeiten, ohne den ursprünglichen Dienst zu ändern oder einen zweiten zu starten.", "The program path in this template points inside an app. You can edit the template without changing the original service or starting another one."))
                    } else {
                        hint(L("Der Pfad im Paket gilt nur innerhalb der App. Entferne im Editor „Pfad im Paket“, wähle ein Programm und prüfe, ob die Mach-Dienste eigene Namen benötigen.", "The bundle path is valid only inside the app. Remove “Path in Bundle” in the editor, choose a program, and check whether the Mach services need distinct names."))
                    }
                }
                if let error { hint(error, warn: true) }
            }
            .padding(16).background(Color.paper, in: RoundedRectangle(cornerRadius: 12))
        } actions: {
            ToolButtons(title: rename ? L("Umbenennen", "Rename") : batch ? L("Importieren", "Import") : L("Erstellen", "Create"), disabled: blocked) {
                do {
                    if rename { try desk.rename(name) }
                    else { try desk.make(name: name, domain: domain, folder: folder) }
                } catch { self.error = error.localizedDescription }
            }
        }
        .onAppear { focus = true }
    }

    private func hint(_ text: String, warn: Bool = false) -> some View {
        Label(text, systemImage: warn ? "exclamationmark.triangle" : "info.circle")
            .font(.callout).foregroundStyle(warn ? Color.red : Color.muted)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func pickFolder() {
        let picker = NSOpenPanel()
        picker.canChooseFiles = false
        picker.canChooseDirectories = true
        picker.canCreateDirectories = true
        picker.prompt = L("Auswählen", "Choose")
        picker.directoryURL = folder
        if picker.runModal() == .OK { folder = picker.url; error = nil }
    }
}

private struct ImportDialog: View {
    @ObservedObject var desk: Desk
    @State private var domain = Domain.customAgent

    var body: some View {
        ToolFrame(title: L("Eigene Dienste hinzufügen", "Add Custom Services"), icon: "square.and.arrow.down",
                  subtitle: L("Die Dateien bleiben am bisherigen Speicherort. Es wird kein Dienst geladen.", "Files stay in their current location. No services will be loaded.")) {
            VStack(alignment: .leading, spacing: 12) {
                Picker(L("Bereich", "Domain"), selection: $domain) {
                    Text(L("Eigene Agenten", "Custom Agents")).tag(Domain.customAgent)
                    Text(L("Eigene Daemons", "Custom Daemons")).tag(Domain.customDaemon)
                }.pickerStyle(.segmented).labelsHidden()
                Text(domain == .customAgent ? L("Agenten laufen im Benutzerkonto.", "Agents run in the user account.") : L("Daemons laufen auf Systemebene und benötigen beim Laden eine Freigabe.", "Daemons run at the system level and require approval to load."))
                    .foregroundStyle(Color.muted).font(.callout).fixedSize(horizontal: false, vertical: true)
                ScrollView {
                    VStack(alignment: .leading, spacing: 9) {
                        ForEach(desk.importURLs, id: \.self) { url in
                            HStack {
                                Image(systemName: url.hasDirectoryPath ? "folder" : "doc.text").foregroundStyle(Color.active)
                                Text(url.path).lineLimit(1).truncationMode(.middle).help(url.path)
                                Spacer(minLength: 0)
                            }
                        }
                    }.padding(12)
                }
                .frame(height: min(185, 23 + CGFloat(desk.importURLs.count) * 26))
                .background(Color.paper, in: RoundedRectangle(cornerRadius: 10))
            }
        } actions: {
            ToolButtons(title: L("Hinzufügen", "Add"), disabled: desk.importURLs.isEmpty) { desk.importCustom(domain) }
        }
    }
}

private struct NoteDialog: View {
    @ObservedObject var desk: Desk
    let job: Service?
    @State private var text: String
    @State private var folder: String
    @State private var favorite: Bool

    init(desk: Desk) {
        self.desk = desk
        job = desk.selected
        let key = desk.choice ?? ""
        _text = State(initialValue: desk.notes[key] ?? "")
        _folder = State(initialValue: desk.folders[key] ?? "")
        _favorite = State(initialValue: desk.favorites.contains(key))
    }

    var body: some View {
        ToolFrame(title: L("Notizen und Favoriten", "Notes and Favorites"), icon: "note.text", subtitle: job?.label ?? L("Kein Dienst ausgewählt", "No Service Selected")) {
            VStack(alignment: .leading, spacing: 12) {
                TextEditor(text: $text)
                    .font(.body).scrollContentBackground(.hidden).padding(10)
                    .frame(height: 145).background(Color.paper, in: RoundedRectangle(cornerRadius: 10))
                    .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.rule))
                    .accessibilityLabel(L("Notiz", "Note"))
                Text(L("Notizen werden lokal und getrennt von der Dienstdatei gespeichert.", "Notes are stored locally, separately from the service file."))
                    .font(.caption).foregroundStyle(Color.muted)
                Toggle(L("Als Favorit anzeigen", "Show as Favorite"), isOn: $favorite)
                if favorite {
                    TextField(L("Ordner im Schnellzugriff", "Quick Access Folder"), text: $folder, prompt: Text(L("Optional, z. B. Arbeit/Server", "Optional, e.g. Work/Server")))
                        .textFieldStyle(.roundedBorder)
                }
            }
        } actions: {
            ToolButtons(title: L("Sichern", "Save"), disabled: job == nil || job?.id != desk.choice) {
                guard let job, job.id == desk.choice else { return }
                let normalized = folder.split(separator: "/").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                    .filter { !$0.isEmpty }.joined(separator: "/")
                desk.folders[job.id] = normalized.isEmpty ? nil : normalized
                preferences.set(desk.folders, forKey: "folders")
                desk.setNote(text)
                if desk.favorites.contains(job.id) != favorite { desk.favorite(job) }
                else { desk.applyFilter(); desk.onStatusUpdate?() }
                desk.tool = nil
            }
        }
    }
}

private struct ChangesDialog: View {
    @ObservedObject var desk: Desk
    @State private var search = ""
    @State private var showMonitoring = false
    @AppStorage("watch") private var watch = false
    private var visible: [Change] {
        desk.changes.filter { search.isEmpty || ($0.label + " " + $0.title).localizedCaseInsensitiveContains(search) }
    }
    var body: some View {
        ToolFrame(title: L("Änderungen", "Changes"), icon: "clock.arrow.circlepath",
                  subtitle: watch ? L("Dateiänderungen seit dem Start der App.", "File changes since Stoker started.") : L("Aktiviere die Überwachung in den Einstellungen, um Änderungen zu sehen.", "Turn on monitoring in Settings to see changes.")) {
            VStack(spacing: 10) {
                TextField(L("Änderungen durchsuchen", "Search changes"), text: $search).textFieldStyle(.roundedBorder)
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(visible) { change in
                            HStack(spacing: 10) {
                                Image(systemName: change.text == "Entfernt" ? "minus.circle" : change.text == "Hinzugefügt" ? "plus.circle" : "pencil.circle")
                                    .foregroundStyle(change.text == "Entfernt" ? Color.red : Color.active)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(change.label).lineLimit(1).truncationMode(.middle).textSelection(.enabled)
                                    Text(change.title).font(.caption).foregroundStyle(Color.muted)
                                }
                                Spacer()
                                Text(change.date, style: .time).font(.caption).foregroundStyle(Color.muted)
                            }.padding(11)
                            Divider()
                        }
                    }
                }
                .overlay {
                    if visible.isEmpty {
                        Text(search.isEmpty ? L("Noch keine Änderungen", "No Changes Yet") : L("Keine Treffer", "No Results")).foregroundStyle(Color.muted)
                    }
                }
                .frame(height: 250).background(Color.paper, in: RoundedRectangle(cornerRadius: 10))
            }
        } actions: {
            if !watch {
                Button(L("Einstellungen …", "Settings…")) {
                    showMonitoring = true
                    desk.tool = nil
                }.buttonStyle(CapsuleButton())
            }
            Spacer()
            Button(L("Fertig", "Done")) { desk.tool = nil }.keyboardShortcut(.defaultAction).buttonStyle(CapsuleButton(primary: true))
        }
        .onDisappear {
            if showMonitoring { desk.onOpenSettings?(.updates) }
        }
    }
}

struct FilterPanel: View {
    @ObservedObject var desk: Desk
    private let yesNo = ["Alle", "Aktiviert", "Deaktiviert"]

    var body: some View {
        VStack(alignment: .leading, spacing: 13) {
            HStack {
                Text(L("Filtern und sortieren", "Filter and Sort")).font(.headline)
                Spacer()
                Text(L("\(desk.count) Treffer", "\(desk.count) matches")).font(.callout).monospacedDigit().foregroundStyle(Color.muted)
            }
            Divider()
            row(L("Suchbereich", "Search in"), $desk.filters.scope, ["Überall", "Name", "Programm", "Notizen"])
            row(L("Sortierung", "Sort by"), $desk.filters.sort, ["Bereich", "Name", "Status", "Geändert"])
            Divider()
            row(L("Laufzeit", "Runtime"), $desk.filters.runtime, ["Alle", "Geladen", "Nicht geladen", "Läuft", "Pausiert", "Bereit", "Gestoppt", "Fehler", "Signal", "Unbekannt", "Vorlage"])
            row(L("Prüfung", "Validation"), $desk.filters.validation, ["Alle", "Gültig", "Warnung", "Fehler", "Ungültig"])
            row(L("Dienstdatei", "Service File"), $desk.filters.file, yesNo)
            row(L("Systemvorgabe", "macOS Override"), $desk.filters.override, ["Alle"] + SystemPolicy.allCases.map(\.rawValue))
            row(L("Hintergrund", "Background"), $desk.filters.background, yesNo).disabled(desk.background.isEmpty)
            Button {
                desk.requestBackground()
            } label: {
                Label(desk.background.isEmpty ? L("Hintergrundstatus abfragen …", "Check Background Status…") : L("Hintergrundstatus aktualisieren …", "Refresh Background Status…"), systemImage: "arrow.clockwise")
                    .font(.callout)
            }
            .buttonStyle(.link)
            Divider()
            HStack {
                Button(L("Zurücksetzen", "Reset")) { desk.filters = Filters() }
                    .buttonStyle(CapsuleButton()).disabled(!desk.filters.active)
                Spacer()
                Button(L("Fertig", "Done")) { desk.filterOpen = false }
                    .keyboardShortcut(.defaultAction).buttonStyle(CapsuleButton(primary: true))
            }
        }
        .foregroundStyle(Color.ink).frame(width: 299).padding(17).tint(Color.brand)
    }

    private func row(_ title: String, _ value: Binding<String>, _ values: [String]) -> some View {
        HStack {
            Text(title)
            Spacer()
            Picker(title, selection: value) {
                ForEach(values, id: \.self) { Text(Filters.title($0)).tag($0) }
            }
            .labelsHidden().frame(width: 164)
        }
    }
}
