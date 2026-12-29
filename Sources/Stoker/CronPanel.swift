import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct CronPanel: View {
    let jobs: [Fields]
    let onImport: ([Fields]) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var exporting = false
    @State private var input = ""
    @State private var systemTab = false
    @State private var imports = CronSelection()
    @State private var exports = CronSelection()
    @State private var choosingFile = false
    @State private var fileError: String?
    @FocusState private var editing: Bool

    private var selected: [CronFile.Item] {
        exporting ? exports.selected : imports.selected
    }

    private func parseInput() {
        let labels = Set(jobs.compactMap { $0["Label"] as? String })
        imports = CronSelection(CronFile.parse(input, system: systemTab, existing: labels))
    }

    private func openFile(_ result: Result<URL, Error>) {
        do {
            let url = try result.get()
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            input = try String(contentsOf: url, encoding: .utf8)
        } catch { fileError = error.localizedDescription }
    }

    private func saveExport() {
        let files = CronFile.exports(for: selected)
        guard let first = files.first else { return }
        let panel: NSSavePanel
        if files.count == 1 {
            panel = NSSavePanel()
            panel.nameFieldStringValue = first.filename
        } else {
            let folder = NSOpenPanel()
            folder.canChooseDirectories = true
            folder.canCreateDirectories = true
            folder.canChooseFiles = false
            folder.message = L("Pro Benutzer wird eine Crontab im gewählten Ordner angelegt.", "A crontab will be saved in the selected folder for each user.")
            panel = folder
        }
        panel.prompt = L("Exportieren", "Export")
        let complete: (NSApplication.ModalResponse) -> Void = { response in
            guard response == .OK, let url = panel.url else { return }
            do {
                try CronFile.write(files, to: url)
                dismiss()
            } catch { fileError = error.localizedDescription }
        }
        if let window = NSApp.keyWindow {
            panel.beginSheetModal(for: window, completionHandler: complete)
        } else {
            panel.begin(completionHandler: complete)
        }
    }

    private var header: some View {
        HStack(spacing: 12) {
            Image(systemName: "calendar.badge.clock").font(.title2)
                .foregroundStyle(Color.active).frame(width: 38, height: 38)
                .background(Color.focus, in: RoundedRectangle(cornerRadius: 10))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text("Crontab").font(.title2.bold()).accessibilityAddTraits(.isHeader)
                Text(exporting ? L("Eine Crontab pro Benutzer sichern", "Save a crontab for each user") : L("Zeitpläne als neue Dienste übernehmen", "Import schedules as new services"))
                    .font(.callout).foregroundStyle(.secondary)
            }
            Spacer()
            Picker(L("Aktion", "Action"), selection: $exporting) {
                Text(L("Importieren", "Import")).tag(false)
                Text(L("Exportieren", "Export")).tag(true)
            }
            .labelsHidden().pickerStyle(.segmented).frame(width: 234)
            .accessibilityIdentifier("cronMode")
            .onChange(of: exporting) { _, showExport in
                if showExport && exports.items.isEmpty { exports = .forExport(jobs) }
            }
        }
        .padding(.horizontal, 22).padding(.vertical, 16)
    }

    private var source: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                Label(L("Crontab einfügen", "Paste Crontab"), systemImage: "doc.plaintext")
                    .font(.headline)
                Spacer()
                Picker("Format", selection: $systemTab) {
                    Text(L("Benutzer-Crontab", "User Crontab")).tag(false)
                    Text(L("System-Crontab", "System Crontab")).tag(true)
                }
                .labelsHidden().pickerStyle(.menu).fixedSize()
                .accessibilityIdentifier("cronFormat")
                .help(L("Bei einer System-Crontab steht der Benutzername vor dem Befehl.", "In a system crontab, the username precedes the command."))
                .onChange(of: systemTab) { _, _ in parseInput() }
                Button { choosingFile = true } label: {
                    Label(L("Datei öffnen …", "Open File…"), systemImage: "folder")
                }
                .accessibilityIdentifier("openCrontab")
            }
            TextEditor(text: $input)
                .font(.body.monospaced()).autocorrectionDisabled()
                .scrollContentBackground(.hidden).focused($editing)
                .frame(height: 74).padding(7)
                .background(Color.canvas, in: RoundedRectangle(cornerRadius: 8))
                .overlay(alignment: .topLeading) {
                    if input.isEmpty {
                        Text(systemTab ? L("Zeitplan, Benutzername und Befehl pro Zeile", "One schedule, username, and command per line") : L("Zeitplan und Befehl pro Zeile", "One schedule and command per line"))
                            .foregroundStyle(Color.muted).padding(.horizontal, 12).padding(.vertical, 8)
                            .allowsHitTesting(false).accessibilityHidden(true)
                    }
                }
                .overlay(RoundedRectangle(cornerRadius: 8).stroke(editing ? Color.accentColor : Color.rule,
                                                                lineWidth: editing ? 2 : 1))
                .accessibilityLabel(L("Crontab-Text", "Crontab text"))
                .onChange(of: input) { _, _ in parseInput() }
        }
        .padding(14)
        .background(Color.paper, in: RoundedRectangle(cornerRadius: 12))
    }

    private var footer: some View {
        let count = selected.count
        return HStack(spacing: 10) {
            if count > 0 {
                Image(systemName: "checkmark.circle.fill").foregroundStyle(Color.active)
                    .accessibilityHidden(true)
            }
            Text(count == 0 ? L("Keine Auswahl", "No selection") : L("\(count) ausgewählt", "\(count) selected"))
                .monospacedDigit().foregroundStyle(.secondary)
            if !exporting {
                let invalid = imports.items.filter { $0.failure != nil }.count
                if invalid > 0 {
                    Divider().frame(height: 15)
                    Label {
                        Text(invalid == 1 ? L("1 fehlerhafte Zeile", "1 invalid line") : L("\(invalid) fehlerhafte Zeilen", "\(invalid) invalid lines"))
                    } icon: {
                        Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                    }
                    .font(.callout)
                    .help(L("Korrigiere die markierten Zeilen im Eingabefeld, um sie zu übernehmen.", "Correct the highlighted lines in the text field to include them."))
                }
            }
            Spacer()
            Button(L("Abbrechen", "Cancel"), role: .cancel) { dismiss() }
                .keyboardShortcut(.cancelAction)
            Button(exporting ? L("Exportieren …", "Export…") : L("Importieren …", "Import…")) {
                guard !selected.isEmpty else { return }
                if exporting {
                    saveExport()
                } else {
                    onImport(selected.map(\.output))
                    dismiss()
                }
            }
            .buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
            .disabled(count == 0)
            .accessibilityIdentifier("cronSubmit")
        }
        .padding(.horizontal, 20).padding(.vertical, 15)
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            VStack(spacing: 14) {
                if exporting {
                    Label(L("Nur Kalendertermine und „Beim Laden starten“ werden übernommen. Weitere Startbedingungen entfallen.", "Only calendar events and Run at Load are included. Other start conditions are omitted."),
                          systemImage: "info.circle")
                        .font(.callout).foregroundStyle(Color.muted)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .fixedSize(horizontal: false, vertical: true)
                    CronResults(selection: $exports, exporting: true)
                    CronPreview(files: CronFile.exports(for: exports.selected))
                } else {
                    source
                    if input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        CronExample(system: systemTab) { input = $0 }
                    } else {
                        CronResults(selection: $imports, exporting: false)
                    }
                }
            }
            .padding(.horizontal, 20).padding(.vertical, 16)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color.canvas)
            Divider()
            footer
        }
        .frame(width: 752, height: 570)
        .background(Color.paper)
        .fileImporter(isPresented: $choosingFile, allowedContentTypes: [.data], onCompletion: openFile)
        .alert("Crontab", isPresented: Binding(get: { fileError != nil }, set: { if !$0 { fileError = nil } })) {
            Button("OK", role: .cancel) {}
        } message: { Text(fileError ?? "") }
    }
}

private struct CronExample: View {
    let system: Bool
    let insert: (String) -> Void

    var body: some View {
        let fields = CronSchedule.names + (system ? [L("Benutzer", "User")] : []) + [L("Befehl", "Command")]
        let values = ["0", "9", "*", "*", "1-5"] + (system ? [NSUserName()] : []) + ["/usr/bin/true"]
        VStack(spacing: 16) {
            VStack(spacing: 4) {
                Text(L("Beispiel für einen Zeitplan", "Sample Schedule")).font(.headline)
                Text(L("Montag bis Freitag um 09:00 Uhr", "Monday through Friday at 9:00 AM")).font(.callout).foregroundStyle(.secondary)
            }
            HStack(spacing: 6) {
                ForEach(fields.indices, id: \.self) { index in
                    VStack(spacing: 6) {
                        Text(verbatim: values[index]).font(.system(.body, design: .monospaced).weight(.medium))
                            .foregroundStyle(Color.active).lineLimit(1).truncationMode(.middle)
                            .frame(maxWidth: .infinity).frame(height: 33)
                            .background(Color.focus, in: RoundedRectangle(cornerRadius: 7))
                        Text(fields[index]).font(.caption).foregroundStyle(.secondary)
                    }
                    .frame(width: index == fields.count - 1 ? 136 : nil)
                    .accessibilityElement(children: .combine)
                }
            }
            Button(L("Beispiel einsetzen", "Insert Example")) { insert(values.joined(separator: " ")) }
                .accessibilityIdentifier("insertCronExample")
        }
        .padding(22)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.paper, in: RoundedRectangle(cornerRadius: 12))
    }
}

private struct CronResults: View {
    @Binding var selection: CronSelection
    let exporting: Bool

    var body: some View {
        let visible = selection.visible
        let selectable = visible.contains { $0.failure == nil && !selection.marked.contains($0.id) }
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Text(exporting ? L("Dienste", "Services") : L("Einträge", "Entries")).font(.headline)
                Text("\(visible.count)").font(.callout).monospacedDigit().foregroundStyle(.secondary)
                    .padding(.horizontal, 7).padding(.vertical, 2).background(Color.canvas, in: Capsule())
                Spacer(minLength: 4)
                CronSearch(text: $selection.query).frame(width: 212)
                Toggle(L("Nur Auswahl", "Selected Only"), isOn: $selection.checkedOnly)
                    .toggleStyle(.checkbox).disabled(selection.marked.isEmpty)
                Divider().frame(height: 17)
                Button(L("Alle", "All")) { selection.selectVisible() }.disabled(!selectable)
                    .help(L("Alle passenden Einträge auswählen", "Select all matching entries"))
                Button(L("Keine", "None")) { selection.clearSelection() }.disabled(selection.marked.isEmpty)
                    .help(L("Gesamte Auswahl aufheben", "Deselect all entries"))
            }
            .padding(.horizontal, 14).padding(.vertical, 11)
            Divider()
            if visible.isEmpty {
                if selection.items.isEmpty {
                    ContentUnavailableView(exporting ? L("Keine Dienste", "No Services") : L("Keine Zeitpläne", "No Schedules"), systemImage: "calendar",
                        description: Text(exporting ? L("Es gibt keine Dienste zum Exportieren.", "There are no services to export.") : L("Kommentare und Umgebungsvariablen allein ergeben keinen Zeitplan.", "Comments and environment variables alone don’t define a schedule.")))
                } else {
                    ContentUnavailableView {
                        Label(L("Keine Treffer", "No Results"), systemImage: "magnifyingglass")
                    } actions: {
                        Button(L("Filter zurücksetzen", "Reset Filters")) {
                            selection.query = ""
                            selection.checkedOnly = false
                        }
                    }
                }
            } else {
                List(visible) { item in
                    CronResultRow(item: item, exporting: exporting, selection: $selection)
                        .alignmentGuide(.listRowSeparatorLeading) { _ in 28 }
                        .listRowInsets(EdgeInsets(top: 1, leading: 8, bottom: 1, trailing: 8))
                }
                .listStyle(.inset).scrollContentBackground(.hidden)
                .accessibilityLabel(exporting ? L("Dienste für den Export", "Services to export") : L("Erkannte Einträge", "Detected entries"))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(Color.paper)
        .clipShape(RoundedRectangle(cornerRadius: 12))
    }
}

private struct CronResultRow: View {
    let item: CronFile.Item
    let exporting: Bool
    @Binding var selection: CronSelection

    private var checked: Binding<Bool> {
        Binding(get: { selection.marked.contains(item.id) },
                set: { selection.setMarked($0, id: item.id) })
    }

    private func variable(_ key: String) -> Binding<Bool> {
        Binding(get: { item.included.contains(key) }, set: { include in
            selection.update(item.id) {
                if include { $0.included.insert(key) }
                else { $0.included.remove(key) }
            }
        })
    }

    @ViewBuilder private var options: some View {
        if !item.variables.isEmpty {
            Menu(L("Umgebung (\(item.included.count))", "Environment (\(item.included.count))")) {
                ForEach(item.variables.keys.sorted(), id: \.self) { key in
                    Toggle("$\(key)", isOn: variable(key))
                }
            }.fixedSize().help(L("Umgebungsvariablen für den Dienst auswählen", "Choose environment variables for the service"))
        }
        if item.shellRequired {
            Label("Shell", systemImage: "terminal").font(.callout).foregroundStyle(.secondary)
                .frame(width: 92, alignment: .trailing)
                .help(L("Dieser Befehl benötigt eine Shell.", "This command requires a shell."))
        } else {
            Picker(L("Ausführung", "Execution"), selection: Binding(get: { item.shell }, set: { shell in
                selection.update(item.id) { $0.shell = shell }
            })) {
                Text(L("Direkt", "Direct")).tag(false)
                Text("Shell").tag(true)
            }
            .labelsHidden().frame(width: 92).help(L("Befehl direkt oder über eine Shell ausführen", "Run the command directly or in a shell"))
        }
    }

    var body: some View {
        HStack(spacing: 12) {
            Toggle(item.title, isOn: checked).labelsHidden().toggleStyle(.checkbox)
                .disabled(item.failure != nil).accessibilityLabel(item.title)
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 10) {
                    Text(verbatim: item.title).fontWeight(.medium)
                        .lineLimit(1).truncationMode(.middle).help(item.title)
                    if !item.user.isEmpty {
                        Label(item.user, systemImage: "person").foregroundStyle(.secondary)
                            .font(.caption).lineLimit(1)
                    }
                    Spacer(minLength: 0)
                    if !exporting && item.failure == nil { options.controlSize(.small) }
                }
                if let issue = item.issue {
                    Label { Text(issue) } icon: {
                        Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                    }
                    .font(.callout).foregroundStyle(.secondary)
                }
                if !item.scheduled.isEmpty {
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        Text(verbatim: item.scheduled).foregroundStyle(Color.active)
                            .lineLimit(2).frame(maxWidth: 200, alignment: .leading)
                        Text(verbatim: item.command).lineLimit(2).truncationMode(.middle)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .font(.callout.monospaced()).textSelection(.enabled)
                    .help(item.scheduled + " " + item.command)
                }
            }
        }
        .padding(.vertical, 4)
    }
}

private struct CronSearch: NSViewRepresentable {
    @Binding var text: String

    func makeCoordinator() -> Coordinator { Coordinator($text) }

    func makeNSView(context: Context) -> NSSearchField {
        let field = NSSearchField()
        field.delegate = context.coordinator
        return field
    }

    func updateNSView(_ field: NSSearchField, context: Context) {
        field.placeholderString = L("Einträge durchsuchen", "Search entries")
        field.setAccessibilityLabel(L("Einträge durchsuchen", "Search entries"))
        field.toolTip = L("Nach Name, Benutzer, Zeitplan oder Befehl suchen", "Search by name, user, schedule, or command")
        context.coordinator.text = $text
        if field.stringValue != text { field.stringValue = text }
    }

    @MainActor final class Coordinator: NSObject, NSSearchFieldDelegate {
        var text: Binding<String>
        init(_ text: Binding<String>) { self.text = text }
        func controlTextDidChange(_ notification: Notification) {
            if let field = notification.object as? NSSearchField { text.wrappedValue = field.stringValue }
        }
    }
}

private struct CronPreview: View {
    let files: [CronFile.Export]
    @State private var user = ""

    var body: some View {
        let active = files.first { $0.id == user } ?? files.first
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Label(L("Dateivorschau", "File Preview"), systemImage: "doc.text.magnifyingglass").font(.headline)
                Spacer()
                if let active {
                    if files.count > 1 {
                        Picker(L("Datei", "File"), selection: Binding(get: { active.id }, set: { user = $0 })) {
                            ForEach(files) { file in Text(verbatim: file.filename).tag(file.id) }
                        }.labelsHidden().frame(maxWidth: 240, alignment: .trailing)
                    } else {
                        Text(verbatim: active.filename).font(.callout).foregroundStyle(.secondary).lineLimit(1)
                    }
                }
            }.frame(height: 22)
            if let active {
                ScrollView {
                    Text(verbatim: active.text).font(.callout.monospaced()).textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 10).padding(.vertical, 7)
                }
                .id(active.id).frame(height: 90)
                .background(Color.canvas, in: RoundedRectangle(cornerRadius: 8))
            } else {
                Text(L("Wähle Dienste aus, um die Crontab vor dem Export zu prüfen.", "Select services to preview the crontab before exporting."))
                    .foregroundStyle(.secondary).frame(maxWidth: .infinity).frame(height: 90)
                    .background(Color.canvas, in: RoundedRectangle(cornerRadius: 8))
            }
        }
        .padding(14)
        .background(Color.paper, in: RoundedRectangle(cornerRadius: 12))
    }
}
