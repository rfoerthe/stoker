import AppKit
import SwiftUI
import UniformTypeIdentifiers
import UserNotifications

struct PreferencesPanel: View {
    let desk: Desk
    let page: PreferencesPage
    let defaults: UserDefaults
    let resize: (CGFloat) -> Void

    var body: some View {
        PreferencesForm(desk: desk, page: page, defaults: defaults, resize: resize)
            .defaultAppStorage(defaults)
            .environment(\.locale, AppLanguage.locale)
    }
}

private struct PreferencesForm: View {
    @ObservedObject var desk: Desk
    let page: PreferencesPage
    let defaults: UserDefaults
    let resize: (CGFloat) -> Void
    private enum Notice {
        case local, allowed, denied, failed(String)

        var message: String {
            switch self {
            case .local:
                return L("Bei diesem Start erscheinen Hinweise nur in der App.", "Alerts will appear only in the app for this session.")
            case .allowed:
                return L("macOS kann Hinweise zu geänderten Diensten anzeigen.", "macOS can notify you of changes to services.")
            case .denied:
                return L("Mitteilungen sind ausgeschaltet. Änderungen bleiben in der App sichtbar.",
                         "Notifications are off. You can still see changes in the app.")
            case .failed(let reason):
                return L("Änderungen erscheinen nur in der App. ", "Changes appear only in the app. ") + reason
            }
        }
    }

    @State private var notice: Notice?
    @State private var customPaths = [Domain: [String]]()
    @AppStorage(AppLanguage.preferenceKey) private var language: AppLanguage = .system
    @AppStorage("syncName") private var syncName = true
    @AppStorage("prefix") private var prefix = "local"
    @AppStorage("program") private var program = "/usr/bin/env"
    @AppStorage("textEditor") private var textEditor = ""
    @AppStorage("hideNonPlist") private var hideNonPlist = true
    @AppStorage("watch") private var watch = false
    @AppStorage("excludes") private var excludes = ""
    @AppStorage("polling") private var polling = 10
    @AppStorage("menuExtra") private var menuExtra = false
    @AppStorage("session") private var session = "Letzte Auswahl"
    @AppStorage("fixedSelection") private var fixedSelection = ""
    @AppStorage("showPid") private var showPid = false
    @AppStorage("showExtension") private var showExtension = false
    @AppStorage("hideNoStart") private var hideNoStart = false
    @AppStorage("hideOverride") private var hideOverride = false
    @AppStorage("hideOutputSuggestion") private var hideOutputSuggestion = false
    @AppStorage("hideStandardOutPath") private var hideStandardOutPath = false
    @AppStorage("hideStandardErrorPath") private var hideStandardErrorPath = false
    @AppStorage("permanentRemoval") private var permanentRemoval = false
    @AppStorage("hideOldKeys") private var hideOldKeys = false
    @AppStorage("hideDeprecatedKeys") private var hideDeprecated = false
    @AppStorage("hideUnsupportedKeys") private var hideLegacy = false
    @AppStorage("hideDaemonKeys") private var hideDaemon = false
    @AppStorage("theme") private var theme = "System"

    private func selectFile(editor: Bool) {
        let panel = NSOpenPanel()
        panel.prompt = L("Auswählen", "Choose")
        panel.message = editor
            ? L("Wähle die App zum Bearbeiten von Skripten.", "Choose an app for editing scripts.")
            : L("Wähle das Standardprogramm für neue Dienste.", "Choose the default program for new services.")
        panel.canChooseDirectories = false
        if editor {
            panel.directoryURL = URL(fileURLWithPath: "/Applications")
            panel.allowedContentTypes = [.applicationBundle]
        } else {
            panel.showsHiddenFiles = true
        }
        guard let parent = NSApp.keyWindow as? PreferencesWindow else { return }
        panel.beginSheetModal(for: parent) { response in
            guard response == .OK, let url = panel.url else { return }
            if editor { textEditor = url.path } else { program = url.path }
        }
    }

    private func refreshSources() {
        for domain in [Domain.customAgent, .customDaemon] {
            customPaths[domain] = (defaults.stringArray(forKey: domain.rawValue) ?? []).sorted()
        }
    }

    private func addSource(_ domain: Domain) {
        let panel = NSOpenPanel()
        panel.prompt = L("Hinzufügen", "Add")
        panel.message = L("Wähle Dateien oder Ordner für „\(domain.title)“.", "Choose files or folders for \(domain.title).")
        panel.canChooseDirectories = true
        panel.canChooseFiles = true
        panel.allowsMultipleSelection = true
        panel.allowedContentTypes = [.propertyList]
        guard let parent = NSApp.keyWindow as? PreferencesWindow else { return }
        panel.beginSheetModal(for: parent) { response in
            guard response == .OK else { return }
            desk.paths(panel.urls, add: true, domain: domain)
            refreshSources()
            desk.refresh()
        }
    }

    private func requestAlerts() {
        guard watch, !snapshotMode else { notice = nil; return }
        guard Bundle.main.bundleURL.pathExtension == "app" else {
            notice = .local
            return
        }
        Task { @MainActor in
            do {
                let allowed = try await UNUserNotificationCenter.current().requestAuthorization(options: [.alert])
                guard watch else { return }
                notice = allowed ? .allowed : .denied
            } catch {
                notice = .failed(error.localizedDescription)
            }
        }
    }

    private var general: some View {
        Form {
            Section {
                Picker(L("Sprache", "Language"), selection: $language) {
                    ForEach(AppLanguage.allCases, id: \.self) { choice in
                        Text(choice.title).tag(choice)
                    }
                }
                .accessibilityIdentifier("interfaceLanguage")
                .onChange(of: language) { _, choice in AppLanguage.apply(choice) }
            }
            Section(L("Neue Dienste", "New Services")) {
                TextField(L("Präfix der Kennung", "Label prefix"), text: $prefix, prompt: Text("local"))
                HStack {
                    TextField(L("Standardprogramm", "Default program"), text: $program, prompt: Text("/usr/bin/env"))
                    Button { selectFile(editor: false) } label: { Image(systemName: "folder") }
                        .help(L("Programm wählen", "Choose a program")).accessibilityLabel(L("Programm wählen", "Choose a program"))
                }
            }
            Section(L("Dienstdateien", "Service Files")) {
                LabeledContent(L("Texteditor für Skripte", "Script editor")) {
                    Text(textEditor.isEmpty ? "TextEdit" : URL(fileURLWithPath: textEditor).deletingPathExtension().lastPathComponent)
                        .lineLimit(1).truncationMode(.middle).help(textEditor)
                    Button(L("Wählen …", "Choose…")) { selectFile(editor: true) }
                    if !textEditor.isEmpty {
                        Button { textEditor = "" } label: { Image(systemName: "arrow.counterclockwise") }
                            .help(L("TextEdit verwenden", "Use TextEdit")).accessibilityLabel(L("TextEdit verwenden", "Use TextEdit"))
                    }
                }
                Toggle(L("Beim Umbenennen auch die Kennung ändern", "Update the label when renaming a service"), isOn: $syncName)
                Toggle(isOn: $permanentRemoval) {
                    Text(L("Eigene Dienstdateien endgültig löschen", "Permanently delete my service files"))
                    Text(L("Nach der Bestätigung wird der Papierkorb übersprungen.", "After you confirm, Stoker skips the Trash."))
                }
            }
            Section(L("Start und Menüleiste", "Startup and Menu Bar")) {
                Picker(L("Dienst beim Öffnen", "Service to show at launch"), selection: $session) {
                    Text(L("Letzte Auswahl", "Last Selected Service")).tag("Letzte Auswahl")
                    Text(L("Erster Dienst", "First Service")).tag("Erster Dienst")
                    Text(L("Feste Auswahl", "Specific Service")).tag("Feste Auswahl")
                }
                .onChange(of: session) { _, choice in
                    if choice == "Feste Auswahl", fixedSelection.isEmpty, let item = desk.selected, !desk.temporary {
                        fixedSelection = item.id
                    }
                }
                if session == "Feste Auswahl" {
                    HStack {
                        Text(fixedSelection.isEmpty ? L("Noch kein Dienst gewählt", "No service selected") : URL(fileURLWithPath: fixedSelection).lastPathComponent)
                            .foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle).help(fixedSelection)
                        Spacer()
                        Button(L("Aktuelle Auswahl übernehmen", "Use Current Selection")) { fixedSelection = desk.selected?.id ?? "" }
                            .disabled(desk.selected == nil || desk.temporary)
                    }
                }
                Toggle(L("Favoriten in der Menüleiste anzeigen", "Show favorites in the menu bar"), isOn: $menuExtra)
            }
        }
    }

    private var appearance: some View {
        Form {
            Section(L("Dienstliste", "Service List")) {
                Picker(L("Erscheinungsbild", "Appearance"), selection: $theme) {
                    Text("System").tag("System")
                    Text(L("Hell", "Light")).tag("Hell")
                    Text(L("Dunkel", "Dark")).tag("Dunkel")
                }.pickerStyle(.segmented)
                Toggle(L("Dateien ohne Endung .plist ausblenden", "Hide files without a .plist extension"), isOn: $hideNonPlist)
                Toggle(L("Dateiendung .plist anzeigen", "Show the .plist extension"), isOn: $showExtension)
                Toggle(L("Prozessnummer anstelle von „Läuft“ anzeigen", "Show the process ID instead of “Running”"), isOn: $showPid)
            }
            Section(L("Prüfhinweise", "Validation Messages")) {
                Toggle(L("Fehlende Startbedingung ausblenden", "Hide warnings about missing start conditions"), isOn: $hideNoStart)
                Toggle(L("Abweichende Systemvorgabe ausblenden", "Hide warnings about conflicting macOS overrides"), isOn: $hideOverride)
                Toggle(L("Hinweise zu veralteten Schlüsseln ausblenden", "Hide warnings about deprecated keys"), isOn: $hideOldKeys)
                Toggle(L("Vorschlag für ein Fehlerprotokoll ausblenden", "Hide suggestions to set up an error log"), isOn:$hideOutputSuggestion)
                Toggle(L("Bei Fehlern nicht auf die Ausgabe hinweisen", "Hide output reminders after an error"), isOn:$hideStandardOutPath)
                Toggle(L("Bei Fehlern nicht auf das Fehlerprotokoll hinweisen", "Hide error log reminders after an error"), isOn:$hideStandardErrorPath)
            }
            Section(L("Schlüsselpalette", "Key Palette")) {
                Toggle(L("Veraltete Schlüssel ausblenden", "Hide deprecated keys"), isOn: $hideDeprecated)
                Toggle(L("Alte Startregeln ausblenden", "Hide legacy start rules"), isOn: $hideLegacy)
                Toggle(L("Bei Agenten reine Daemon-Schlüssel ausblenden", "Hide daemon-only keys for agents"), isOn: $hideDaemon)
            }
        }
    }

    private var monitoring: some View {
        Form {
            Section {
                LabeledContent(L("Aktualisierung", "Refresh interval")) {
                    Text(L("Alle \(polling) Sekunden", "Every \(polling) seconds")).monospacedDigit()
                    Stepper(L("Aktualisierung in Sekunden", "Refresh interval in seconds"), value: $polling, in: 2...120)
                        .labelsHidden().accessibilityValue(L("\(polling) Sekunden", "\(polling) seconds"))
                }
                Toggle(L("Änderungen an Dienstdateien melden", "Notify me when service files change"), isOn: $watch)
                    .onChange(of: watch) { _, _ in requestAlerts() }
                if let notice {
                    Text(notice.message).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            } header: {
                Text(L("Dienste beobachten", "Monitor Services"))
            } footer: {
                Text(L("Während die App läuft, vergleicht sie die Dienstdateien bei jeder Aktualisierung. macOS fragt bei Bedarf nach der Erlaubnis für Mitteilungen.",
                  "While Stoker is running, it checks for changes to service files at each refresh. macOS may ask for permission to send notifications."))
            }
            Section {
                TextEditor(text: $excludes)
                    .font(.system(size: 12, design: .monospaced))
                    .frame(height: 105).accessibilityLabel(L("Ausgenommene Kennungen", "Excluded labels"))
                    .scrollContentBackground(.hidden)
                    .autocorrectionDisabled()
            } header: {
                Text(L("Von der Überwachung ausnehmen", "Exclude from Monitoring"))
            } footer: {
                Text(L("Gib pro Zeile eine Kennung oder ein Muster ein. Das Sternchen in „local.test.*“ steht für beliebige Zeichen.",
                  "Enter one label or pattern per line. The asterisk in “local.test.*” matches any sequence of characters."))
            }
        }
    }

    private var sources: some View {
        Form {
            Section {
                Text(L("Füge einzelne Dienstdateien oder ganze Ordner hinzu. Wenn du eine Quelle entfernst, bleiben ihre Dateien auf dem Mac erhalten.",
                  "Add individual service files or entire folders. Removing a source leaves its files on your Mac."))
                    .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            ForEach([Domain.customAgent, .customDaemon]) { domain in
                Section(domain.title) {
                    ForEach(customPaths[domain] ?? [], id: \.self) { path in
                        HStack(spacing: 8) {
                            Image(systemName: "doc").foregroundStyle(.secondary)
                            Text((path as NSString).abbreviatingWithTildeInPath)
                                .lineLimit(1).truncationMode(.middle).help(path)
                            Spacer()
                            Button {
                                desk.paths([URL(fileURLWithPath: path)], add: false, domain: domain)
                                refreshSources()
                                desk.refresh()
                            } label: {
                                Image(systemName: "minus.circle")
                            }
                            .buttonStyle(.borderless)
                            .accessibilityLabel(L("Quelle entfernen", "Remove source")).help(L("Aus der Liste entfernen", "Remove from the list"))
                        }
                    }
                    Button { addSource(domain) } label: { Label(L("Quelle hinzufügen", "Add Source"), systemImage: "plus") }
                        .buttonStyle(.borderless)
                }
            }
        }
        .onAppear(perform: refreshSources)
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) { event in
            if event.object is PreferencesWindow { refreshSources() }
        }
    }

    @ViewBuilder private var pane: some View {
        switch page {
        case .general: general
        case .appearance: appearance
        case .updates: monitoring
        case .appUpdates: UpdateSettings(updates: .shared)
        case .sources: sources
        }
    }

    // Before macOS 15 the grouped form doesn't expose its scroll geometry.
    private var suggestedHeight: CGFloat {
        switch page {
        case .general: session == "Feste Auswahl" ? 598 : 558
        case .appearance: 705
        case .appUpdates: 490
        case .updates: notice == nil ? 385 : 430
        case .sources: 300 + 38 * CGFloat(customPaths.values.reduce(0) { $0 + $1.count })
        }
    }

    var body: some View {
        Group {
            if #available(macOS 15, *) {
                pane.onScrollGeometryChange(for: CGFloat.self) { geometry in
                    geometry.contentSize.height + geometry.contentInsets.top + geometry.contentInsets.bottom
                } action: { _, height in
                    resize(height)
                }
            } else {
                pane.onChange(of: suggestedHeight, initial: true) { _, height in resize(height) }
            }
        }
        .id(page)
        .formStyle(.grouped)
        .onChange(of: theme) { _, _ in desk.onStatusUpdate?() }
        .onChange(of: menuExtra) { _, _ in desk.onStatusUpdate?() }
        .onChange(of: [hideNonPlist, hideOverride, hideNoStart, hideOldKeys, hideStandardOutPath,
                       hideStandardErrorPath, hideOutputSuggestion, showPid]) { _, _ in
            if !snapshotMode { desk.refresh() }
        }
    }
}

enum HelpTopic: String, CaseIterable {
    case about = "Was ist Stoker?"
    case start = "Erste Schritte"
    case services = "Dienstarten"
    case edit = "Dienste bearbeiten"
    case run = "Laufzeit und Status"
    case cron = "Crontab"
    case loginItems = "Anmeldeobjekte"
    case logs = "Fehler finden"
    case privacy = "Zugriff und Daten"
    case keys = "Kurzbefehle"

    var title: String {
        switch self {
        case .about: L(rawValue, "What Is Stoker?")
        case .start: L(rawValue, "Getting Started")
        case .services: L(rawValue, "Service Types")
        case .edit: L(rawValue, "Editing Services")
        case .run: L(rawValue, "Runtime and Status")
        case .cron: rawValue
        case .loginItems: L(rawValue, "Login Items")
        case .logs: L(rawValue, "Troubleshooting")
        case .privacy: L(rawValue, "Access and Data")
        case .keys: L(rawValue, "Shortcuts")
        }
    }

    var icon: String {
        switch self {
        case .about: "info.circle"
        case .start: "play.circle"
        case .services: "square.grid.2x2"
        case .edit: "slider.horizontal.3"
        case .run: "waveform.path.ecg"
        case .cron: "calendar.badge.clock"
        case .loginItems: "person.crop.circle.badge.checkmark"
        case .logs: "text.alignleft"
        case .privacy: "lock.shield"
        case .keys: "keyboard"
        }
    }
}

extension Domain {
    var helpDescription: String {
        switch self {
        case .user:
            L("Diese Agenten gehören nur zu deinem Konto. Wähle diesen Bereich etwa für ein Skript, das nach deiner Anmeldung Dateien sortiert. Zum Sichern brauchst du normalerweise keine Administratorrechte.",
              "These agents run in your user account. Choose this category for a script that organizes files after you log in, for example. You usually won’t need an administrator’s approval to save changes.")
        case .globalAgent:
            L("Die Definition gilt für alle Konten auf dem Mac. Der Agent kann für jede angemeldete Person separat laufen. Zum Sichern brauchst du eine Administratorfreigabe.",
              "Each definition applies to all user accounts on this Mac. The agent can run separately for each user who signs in. Saving changes requires an administrator’s approval.")
        case .globalDaemon:
            L("Ein solcher Dienst kann schon vor der ersten Anmeldung starten, etwa um den Mac nachts zu sichern. Zum Sichern der Dienstdatei und zum Laden brauchst du eine Administratorfreigabe.",
              "These services can start before anyone logs in, for example to back up your Mac overnight. You need an administrator’s approval to save the service file and load the daemon.")
        case .systemAgent:
            L("Diese Agenten liefert macOS mit. Sie übernehmen Aufgaben in der jeweiligen Benutzersitzung. Ihre Definitionen sind schreibgeschützt.",
              "macOS supplies these agents to perform tasks in individual user sessions. Their definitions are read-only.")
        case .systemDaemon:
            L("Diese Dienste gehören zu macOS und können auch ohne angemeldete Benutzer laufen. Ihre Definitionen sind schreibgeschützt.",
              "These built-in macOS services can run even when no one is logged in. Their definitions are read-only.")
        case .server:
            L("Dieser Bereich erscheint, wenn Stoker Dienste der App „Server“ findet. Sie laufen auf Systemebene. Die mitgelieferten Definitionen sind schreibgeschützt.",
              "This category appears when Stoker finds services provided by the Server app. They run system-wide and their definitions are read-only.")
        case .brew:
            L("Hier verwaltest du Dienste aus Homebrew-Paketen für dein Benutzerkonto, etwa einen Datenbankserver. Du kannst sie direkt im Editor anpassen. Homebrew legt die Kennung fest. Die Paketdatei bleibt unverändert. Systemweit eingerichtete Homebrew-Dienste findest du unter „Globale Daemons“.",
              "Manage Homebrew services such as database servers for your user account. You can customize them in the editor. Homebrew sets the label. The original package file stays intact. For system-wide Homebrew services, see Global Daemons.")
        case .customAgent:
            L("Unter „Einstellungen“ → „Eigene Dienste“ wählst du Dateien oder Ordner für dein Benutzerkonto. Die Dateien bleiben am gewählten Ort. Klicke anschließend beim gewünschten Agenten auf „Laden“.",
              "Open Settings → Custom Services and select files or folders for your user account. The files stay where you saved them. Select an agent and click Load.")
        case .customDaemon:
            L("Wähle unter „Einstellungen“ → „Eigene Dienste“ eine Quelle für systemweite Dienste. Zum Laden brauchst du eine Administratorfreigabe. Wenn du die Quelle entfernst, bleiben ihre Dateien erhalten.",
              "Open Settings → Custom Services and choose a source for system-wide services. Loading a daemon requires an administrator’s approval. Removing the source leaves its files in place.")
        case .templates:
            L("Unter „Werkzeuge“ findest du gespeicherte Muster. Vorlagen haben nur die Reiter „Editor“ und „Assistent“, weil sie selbst nie laufen. Wähle „Als Dienst anlegen“, um aus einer Vorlage einen eigenen Dienst zu erstellen.",
              "Find your saved templates under Tools. Templates have only the Editor and Assistant tabs because they never run on their own. Choose Create Service to turn a template into a service.")
        }
    }

    var helpLocation: String? {
        switch self {
        case .brew:
            let personal = (HomebrewService.storage.path as NSString).abbreviatingWithTildeInPath
            return L("Pakete in /opt/homebrew/opt oder /usr/local/opt\nEigene Fassungen in \(personal)",
              "Packages in /opt/homebrew/opt or /usr/local/opt\nYour custom versions in \(personal)")
        case .customAgent, .customDaemon: return nil
        default: return directory.map { ($0.path as NSString).abbreviatingWithTildeInPath }
        }
    }
}

/// A hypothetical user agent with one daily trigger and no system override.
/// Only the example's state changes when the reader tries a combination.
private struct BackupExample: View {
    @State private var enabled = true
    @State private var loaded = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label(L("Beispiel zum Ausprobieren", "Try It Yourself"), systemImage: "clock")
                .font(.headline).foregroundStyle(Color.active)
                .accessibilityAddTraits(.isHeader)
            Text(L("Es ist 17:55 Uhr. Ein Benutzeragent soll täglich um 18 Uhr eine Sicherung starten. Deine Auswahl ändert nur dieses Beispiel.",
              "It’s 5:55 PM. A user agent is scheduled to run a backup at 6 PM every day. Your choices affect only this example."))
                .fixedSize(horizontal: false, vertical: true).lineSpacing(2)
            Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 8) {
                GridRow {
                    Text(L("Gespeicherte Vorgabe", "Saved setting"))
                    Picker(L("Gespeicherte Vorgabe", "Saved setting"), selection: $enabled) {
                        Text(L("Aktiviert", "Enabled")).tag(true)
                        Text(L("Deaktiviert", "Disabled")).tag(false)
                    }.frame(maxWidth: .infinity, alignment: .leading).accessibilityIdentifier("exampleEnabled")
                }
                GridRow {
                    Text(L("Zustand jetzt", "Current state"))
                    Picker(L("Zustand jetzt", "Current state"), selection: $loaded) {
                        Text(L("Geladen", "Loaded")).tag(true)
                        Text(L("Entladen", "Unloaded")).tag(false)
                    }.frame(maxWidth: .infinity, alignment: .leading).accessibilityIdentifier("exampleLoaded")
                }
                Divider().gridCellUnsizedAxes(.horizontal)
                result(L("Heute um 18 Uhr", "Today at 6 PM"), loaded ? L("Die Sicherung startet.", "The backup starts.") : L("Die Sicherung fällt aus.", "The backup is skipped."), active: loaded)
                result(L("Nächste Anmeldung", "Next login"), enabled ? L("macOS lädt den Dienst.", "macOS loads the service.") : L("macOS lädt den Dienst nicht.", "macOS won’t load the service."), active: enabled)
            }
            .labelsHidden().pickerStyle(.segmented)
        }
        .padding(14)
        .background(Color.rail, in: RoundedRectangle(cornerRadius: 10))
    }

    private func result(_ time: String, _ outcome: String, active: Bool) -> some View {
        GridRow {
            Text(time).foregroundStyle(.secondary)
            HStack(spacing: 6) {
                Image(systemName: active ? "checkmark.circle.fill" : "minus.circle")
                    .foregroundStyle(active ? Color.active : Color.muted)
                    .accessibilityHidden(true)
                Text(outcome).fontWeight(.medium).fixedSize(horizontal: false, vertical: true)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

struct HelpPanel: View {
    @Environment(\.dismiss) private var dismiss
    @State var topic: HelpTopic = .about

    private func paragraph(_ title: String, _ detail: String) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title).font(.headline)
            Text(detail).foregroundStyle(.secondary).lineSpacing(2).fixedSize(horizontal: false, vertical: true)
        }
    }

    private var introduction: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text(L("Mit Stoker siehst und steuerst du die Programme, die auf deinem Mac im Hintergrund laufen.",
                "Stoker lets you see and control the programs that run in the background on your Mac."))
                .font(.title3).fixedSize(horizontal: false, vertical: true)
            paragraph(L("Was sind Hintergrunddienste?", "What are background services?"),
                L("Viele Aufgaben erledigt dein Mac, ohne dass du ein Programm öffnest: Updates suchen, Dateien sichern, eine Datenbank bereitstellen oder ein eigenes Skript ausführen. macOS startet und überwacht diese Dienste mit „launchd“. Was wann laufen soll, steht für jeden Dienst in einer eigenen Datei, der Jobdefinition.",
                  "Your Mac handles many tasks without you opening an app: checking for updates, backing up files, providing a database, or running your own script. macOS starts and monitors these services with “launchd”. Each service has its own file, the job definition, that says what to run and when."))
            paragraph(L("Wobei hilft dir Stoker?", "How does Stoker help?"),
                L("Diese Dateien liegen in mehreren Ordnern verteilt und lassen sich sonst nur von Hand und im Terminal verwalten. Stoker zeigt sie in einem Fenster.",
                  "These files are spread across several folders, and you would otherwise manage them by hand and in Terminal. Stoker shows them all in one window."))
            processTip(L("Überblick", "Overview"), icon: "square.grid.2x2",
                L("Du siehst, welche Dienste es gibt, woher sie stammen und ob sie laufen, bereitstehen oder fehlgeschlagen sind.",
                  "See which services exist, where they come from, and whether they are running, ready, or have failed."))
            processTip(L("Bearbeiten", "Edit"), icon: "slider.horizontal.3",
                L("Du legst eigene Dienste an oder änderst vorhandene in einem Formular. Stoker weist dich auf Fehler hin, bevor du sicherst.",
                  "Create your own services or change existing ones in a form. Stoker points out mistakes before you save."))
            processTip(L("Steuern", "Control"), icon: "play.circle",
                L("Du lädst, startest und beendest Dienste und legst Zeitpläne fest. Vorhandene Einträge aus einer Crontab kannst du übernehmen.",
                  "Load, start, and stop services and set schedules. You can also import entries from an existing crontab."))
            processTip(L("Fehler finden", "Troubleshoot"), icon: "text.alignleft",
                L("Status und Protokolle helfen dir herauszufinden, warum ein Dienst nicht läuft. Auf Wunsch beantwortet ein KI-Modell Fragen dazu, was ein Dienst macht.",
                  "Status and logs help you find out why a service isn’t running. If you like, an AI model can answer questions about what a service does."))
            paragraph(L("Kann ich etwas kaputt machen?", "Can I break anything?"),
                L("Dienste von macOS und aus App-Paketen sind geschützt: Stoker kann sie weder ändern noch beenden. Du kannst sie ansehen und als Vorlage kopieren. Bei allen anderen Diensten wirken Änderungen auf dein echtes System. Ändere oder beende deshalb nur Dienste, deren Aufgabe du kennst. Ansehen ist immer unbedenklich.",
                  "Services that belong to macOS or an app bundle are protected: Stoker can’t change or stop them. You can view them and copy them as templates. For all other services, changes affect your actual system, so only change or stop services whose purpose you know. Looking around is always safe."))
            paragraph(L("Wie geht es weiter?", "Where to go next"),
                L("„Erste Schritte“ zeigt dir, wie du einen Dienst findest und anlegst. „Dienstarten“ erklärt die Bereiche in der Seitenleiste.",
                  "Getting Started shows you how to find and create a service. Service Types explains the categories in the sidebar."))
        }
    }

    private var serviceTypes: some View {
        VStack(alignment: .leading, spacing: 16) {
            paragraph(L("Agent oder Daemon?", "Agent or daemon?"),
                L("Ein Agent läuft in einer Benutzersitzung. Ein Daemon läuft unabhängig von der Anmeldung und kann auch nach dem Abmelden weiterarbeiten. Wann das Programm tatsächlich startet, bestimmen die Startbedingungen.",
                  "An agent runs in a user session. A daemon can run independently of a user session and keep working after you log out. Start conditions determine when the program actually runs."))
            paragraph(L("Wo liegt die Definition?", "Where is the definition stored?"),
                L("Die Bereiche in der Seitenleiste zeigen, woher die Dienstdateien stammen. Das Zeichen ~ steht für deinen Benutzerordner.",
                  "The categories in the sidebar tell you where your service files come from. The tilde (~) stands for your home folder."))
            ForEach(Domain.allCases) { domain in
                Divider()
                VStack(alignment: .leading, spacing: 6) {
                    Label(domain.title, systemImage: domain.symbol)
                        .font(.headline).accessibilityAddTraits(.isHeader)
                    Text(domain.helpDescription)
                        .foregroundStyle(.secondary).lineSpacing(2).fixedSize(horizontal: false, vertical: true)
                    if let path = domain.helpLocation {
                        Text(verbatim: path).font(.callout.monospaced())
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            Divider()
            paragraph(L("Dienste aus Apps", "Services bundled with apps"),
                L("Manche Apps enthalten eigene Agenten oder Daemons. Du findest sie unter „Globale Agenten“ oder „Globale Daemons“. Die Definition liegt im App-Paket. Eine Änderung könnte die Signatur der App ungültig machen. Prüfe in den Einstellungen der zugehörigen App, welche Optionen sie für den Dienst anbietet.",
                  "Some apps include their own agents or daemons. Look under Global Agents or Global Daemons. The definition lives inside the app bundle, and editing it could invalidate the app’s signature. Check the app’s settings for ways to customize the service."))
        }
    }

    private func processTip(_ title: String, icon: String, _ detail: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: icon).foregroundStyle(Color.active)
                .frame(width: 28, height: 28)
                .background(Color.focus, in: RoundedRectangle(cornerRadius: 7))
                .accessibilityHidden(true)
            paragraph(title, detail)
        }
    }

    private var processControls: some View {
        VStack(alignment: .leading, spacing: 14) {
            paragraph(L("Pausieren und fortsetzen", "Pause and resume"),
                L("Bei steuerbaren Diensten mit einer Prozessnummer (PID) findest du neben der PID die passende Taste. Du erreichst sie auch über „Dienst“ oder „…“. Sichere oder verwirf offene Änderungen vor dem Pausieren oder Fortsetzen.",
                  "If you can control a service and it has a process ID (PID), a button appears next to the PID. You can also use the Service menu or the “…” menu. Save or discard pending changes before pausing or resuming."))
            processTip(L("Pausieren", "Pause"), icon: "pause.fill",
                L("Klicke auf die beiden Balken und bestätige. Bei „Pausiert“ ruht der Prozess. Er behält seine PID und seinen Arbeitsstand im Speicher. Der Dienst bleibt geladen.",
                  "Click the two bars and confirm. While paused, the process keeps its PID and its work in memory. The service stays loaded."))
            processTip(L("Fortsetzen", "Resume"), icon: "play.fill",
                L("Während der Pause erscheint an derselben Stelle ein Dreieck. Klicke darauf und bestätige, damit derselbe Prozess an der unterbrochenen Stelle weiterarbeitet.",
                  "A triangle replaces the pause button. Click it and confirm to let the same process continue where it left off."))
            processTip(L("Signal senden …", "Send Signal…"), icon: SignalDialog.symbol,
                L("Das Antennensymbol öffnet die Signalauswahl. Suche nach Name, Nummer oder Beschreibung und lies den Hinweis zur Wirkung. Prüfe vor dem Senden Dienst und PID. SIGKILL beendet den Prozess sofort und kann zu Datenverlust führen.",
                  "Click the antenna icon to choose a signal. Search by name, number, or description and read what the signal does. Check the service and PID before sending. SIGKILL stops the process immediately and can cause data loss."))
        }
    }

    private var reloadAndRestart: some View {
        VStack(alignment: .leading, spacing: 14) {
            processTip(L("Dienst → Neu laden", "Service → Reload"), icon: "doc.text",
                L("Du hast die Sicherung auf 19 Uhr verschoben und „Nur sichern“ gewählt. Mit „Neu laden“ übernimmt der geladene Dienst die neue Uhrzeit. Stoker entlädt ihn und liest die gespeicherte Datei erneut ein. Dabei endet ein laufender Prozess. Die Startbedingungen entscheiden, ob das Programm sofort startet oder wartet.",
                  "Suppose you moved the backup to 7 PM and chose Save Only. Use Reload to apply the new time to the loaded service. Stoker unloads the service and reads the saved file again. This ends any running process. The start conditions determine whether the program starts right away or waits."))
            processTip(L("Dienst → Neu starten", "Service → Restart"), icon: "arrow.clockwise",
                L("Wähle diesen Befehl, wenn etwa die Sicherung hängt. macOS beendet den laufenden Prozess und startet das Programm sofort mit den bereits geladenen Einstellungen. Dafür braucht der Dienst eine Prozessnummer (PID). Änderungen in der Datei übernimmst du mit „Neu laden“.",
                  "Use Restart if the backup stops responding. macOS ends the running process and immediately starts the program again with the settings already loaded. The service needs a PID. To apply changes saved in the file, use Reload."))
            paragraph(L("Noch ungesicherte Änderungen", "Unsaved changes"),
                L("Solange du einen Entwurf bearbeitest, ist „Neu laden“ gesperrt. Wähle beim Sichern „Sichern und neu laden“. Bei „Neu starten“ kannst du mit „Sichern und starten“ den Entwurf übernehmen und das Programm sofort ausführen.",
                  "Reload is unavailable while you have unsaved changes. Choose Save and Reload when saving. If you choose Restart, you can select Save and Start to apply the draft and run the program immediately."))
        }
    }

    @ViewBuilder private var article: some View {
        switch topic {
        case .about:
            introduction
        case .start:
            paragraph(L("Einen Dienst finden", "Find a service"),
                L("Wähle links einen Bereich oder suche nach der Kennung. Unter „Dienstarten“ erfährst du, welcher Bereich zu deiner Aufgabe passt.",
                  "Choose a domain in the sidebar or search by label. See Service Types to find the right domain for your task."))
            paragraph(L("Zwei Dienste vergleichen", "Compare two services"),
                L("Klicke in der Liste mit der rechten Maustaste auf den zweiten Dienst und wähle „In neuem Fenster öffnen“. So kannst du beide Fenster nebeneinander anordnen.",
                  "Right-click the second service in the list and choose Open in New Window. You can then arrange the two windows side by side."))
            paragraph(L("Dienst umbenennen", "Rename a service"),
                L("Entlade den Dienst, falls er geladen ist. Klicke in der Liste mit der rechten Maustaste auf den Dienst und wähle „Dienst umbenennen …“. Gib den neuen Dateinamen ein. Der Dialog zeigt dir, ob sich auch die Kennung ändert.",
                  "Unload the service if it’s loaded. Right-click it in the list, choose Rename Service…, and enter the new filename. The dialog tells you whether the label will change too."))
            paragraph(L("Einstellungen", "Settings"),
                L("Öffne über „Stoker“ → „Einstellungen …“ das Einstellungsfenster. Oben wechselst du zwischen den vier Bereichen. Änderungen werden automatisch gespeichert. Mit ⌘W schließt du das Fenster. Beim nächsten Öffnen siehst du wieder den zuletzt gewählten Bereich.",
                  "Choose Stoker → Settings… and use the toolbar to switch between the four sections. Changes are saved automatically. Press ⌘W to close the window. Stoker remembers the last section you visited."))
            paragraph(L("Sprache", "Language"),
                L("Unter „Einstellungen“ → „Allgemein“ kannst du direkt zwischen Deutsch und Englisch wechseln. Mit „Systemstandard“ folgt Stoker der Sprache von macOS. Die Sprache für diese App kannst du auch in den Systemeinstellungen unter „Allgemein“ → „Sprache & Region“ → „Programme“ festlegen.",
                  "In Settings → General, choose Deutsch or English to switch languages immediately. With System Default, Stoker follows macOS. You can also set a language for this app in System Settings → General → Language & Region → Applications."))
            paragraph(L("Einen Dienst anlegen", "Create a service"),
                L("Lege einen neuen Benutzeragenten an, gib ihm eine eindeutige Kennung und wähle sein Programm. Trage jedes Argument in eine eigene Zeile ein, auch wenn es Leerzeichen enthält.",
                  "Create a user agent, give it a unique label, and choose its program. Enter each argument on a separate line, even if it contains spaces."))
            paragraph(L("Den ersten Start festlegen", "Choose when to start"),
                L("„Beim Laden starten“ führt das Programm beim Laden aus. Für regelmäßige Starts wähle einen Zeitplan. Du kannst einen Dienst auch ohne Startbedingung von Hand starten.",
                  "Run at Load starts the program as soon as the service loads. Use a schedule for recurring tasks. You can also start a service manually without a start condition."))
            paragraph(L("Sichern und laden", "Save and load"),
                L("Mit „Nur sichern“ änderst du die Datei. Bei „Sichern und neu laden“ wartet die App auf das vollständige Entladen. Für globale Daemons gibst du beide Schritte zusammen frei. „Beim Laden starten“ kann den Dienst auch dann starten, wenn „Aktiv halten“ ausgeschaltet ist.",
                  "Save Only updates the file. With Save and Reload, Stoker waits until the service is fully unloaded before loading it again. For global daemons, one approval covers both steps. Run at Load can start the program even if Keep Alive is off."))
            paragraph(L("Jobdefinition löschen", "Delete a job definition"),
                L("Klicke oben auf den Papierkorb oder wähle per Rechtsklick auf den Dienst „Jobdefinition löschen …“. Ist der Dienst geladen, entlade ihn zuerst. Prüfe vor dem Bestätigen den Dateipfad. Standardmäßig verschiebt die App nur die Definition in den Papierkorb.",
                  "Unload the service first if it’s loaded. Click the trash icon at the top or choose “Delete Job Definition…” from the service’s shortcut menu. Check the file path before confirming. By default, Stoker moves only the definition to the Trash."))
        case .services:
            serviceTypes
        case .edit:
            paragraph(L("Schreibgeschützte Dienste", "Read-only services"),
                L("Neben dem Dienstnamen siehst du ein Schloss. Der Hinweis im Editor erklärt den Grund. Klicke auf „Kopie anlegen“, behalte „Vorlagen“ bei und wähle „Erstellen“. Nun kannst du die Kopie unter einer eigenen Kennung bearbeiten und sichern. Der ursprüngliche Dienst bleibt unverändert.",
                  "A lock appears next to the service name. The editor explains why the service is protected. Click Create Copy, leave Templates selected, and click Create. You can now edit the copy and save it under a new label. The original service stays unchanged."))
            paragraph(L("Eine Kopie als Dienst verwenden", "Use a copy as a service"),
                L("Einige Hilfsprogramme funktionieren nur innerhalb ihrer App. Ein Pfad im Paket ist an die App gebunden. Prüfe vor dem Laden eines eigenen Dienstes das Programm, die Startbedingungen und die Namen der Mach-Dienste. Eine Kopie ersetzt den ursprünglichen Dienst nicht.",
                  "Some helper programs work only inside their parent app. A path inside the app bundle depends on that app. Before loading your own service, check the program, start conditions, and Mach service names. The original service remains in place."))
            paragraph(L("Änderungen verwerfen", "Discard changes"),
                L("Klicke neben „Sichern“ auf „Verwerfen“ und bestätige. Der Dienst bleibt ausgewählt und der Editor zeigt wieder die gespeicherten Werte. Bei einem neuen, noch nie gesicherten Dienst wird der Entwurf entfernt.",
                  "Click Discard next to Save and confirm. The service stays selected and the editor shows the saved values again. If you have never saved the service, Stoker removes the draft."))
            paragraph(L("Homebrew-Dienste", "Homebrew services"),
                L("Wähle links „Homebrew“ und bearbeite den Dienst im Editor. Als Ausgangspunkt dient der passende Benutzeragent, falls vorhanden, sonst die Paketvorgabe. „Nur sichern“ speichert deine Fassung für später. Mit „Sichern und laden“ oder „Sichern und neu laden“ übergibst du sie direkt an Homebrew. Auch nach dem Entladen bleibt deine Fassung erhalten. Lade den Dienst über Stoker, damit Homebrew sie wieder verwendet.",
                  "Choose Homebrew in the sidebar and edit the service. Stoker starts with the matching user agent if available, or the package defaults. Save Only stores your version for later. Save and Load or Save and Reload passes it straight to Homebrew. Your version remains available after unloading. Load the service in Stoker to use it again."))
            paragraph(L("Schlüssel hinzufügen", "Add Keys"),
                L("Markiere in der Schlüsselpalette einen oder mehrere Einträge. Deine Auswahl bleibt beim Suchen und Filtern erhalten. Mit „Hinzufügen“ übernimmst du alle markierten Schlüssel in den Entwurf und schließt die Palette. Mit „Abbrechen“ verwirfst du die Auswahl.",
                  "Select one or more entries in the key palette. Searching and filtering preserve your selection. Click Add to apply the selected keys to the draft and close the palette. Click Cancel to discard the selection."))
            paragraph(L("XML-Vorschau", "XML preview"),
                L("Über das Code-Symbol oben rechts im Editor blendest du die XML-Spalte ein oder aus. Sie zeigt Änderungen am Entwurf sofort an. Ziehe die Trennlinie, um die Breite anzupassen.",
                  "Click the code icon at the top right of the editor to show or hide the XML column. It reflects draft changes immediately. Drag the divider to adjust the width."))
            paragraph(L("In Xcode öffnen", "Open in Xcode"),
                L("Wenn Xcode installiert ist, findest du bei bearbeitbaren Diensten das Xcode-Symbol in der XML-Vorschau und „In Xcode öffnen“ im Menü „…“. Bei schreibgeschützten Diensten sind beide ausgeblendet. Der Zusatz „Kopie“ bedeutet, dass Änderungen in Xcode nur die temporäre Kopie betreffen.",
                  "If Xcode is installed, editable services have an Xcode icon in the XML preview and an Open in Xcode command in the “…” menu. Both are hidden for read-only services. “Copy” means your edits in Xcode affect only the temporary copy."))
            paragraph(L("Verschachtelte Werte", "Nested values"),
                L("Große Listen und Objekte öffnest du Ebene für Ebene. Unter „Weitere Eigenschaften“ findest du umfangreiche Zusatzdaten. Bestätige umbenannte Schlüssel mit der Eingabetaste.",
                  "Browse large lists and objects one level at a time. Look under Additional Properties for larger sets of extra data. Press Return to confirm a new key name."))
            paragraph(L("Vorlagen", "Templates"),
                L("Wähle „Vorlagen“ und klicke auf das Plus über der Liste. Gib einen Namen ein und klicke auf „Erstellen“. Bearbeite die Vorlage im Editor und sichere sie. In Textwerten kannst du #Label# als Platzhalter verwenden. Beim Sichern des daraus erstellten Dienstes wird die Kennung eingesetzt.",
                  "Select Templates and click the plus button above the list. Enter a name and click Create. Edit and save the template. You can use #Label# as a placeholder in text values. When you save a service created from this template, Stoker replaces the placeholder with the service label."))
            paragraph(L("Zeitplan bearbeiten", "Edit a schedule"),
                L("Öffne im Editor unter „Startbedingungen“ den Zeitplan. Mit „Termin hinzufügen“ kannst du zum Beispiel „Wöchentlich“, einen Wochentag und die Uhrzeit wählen. Unter „Benutzerdefiniert“ steht „Alle“ für jeden Wert des jeweiligen Feldes. Ein festes Intervall gilt zusätzlich zu den Kalenderterminen.",
                  "Open Schedule under Start Conditions in the editor. Click Add Event and choose a frequency such as Weekly, a day of the week, and a time. Under Custom, “Any” matches every value in that field. A fixed interval runs in addition to calendar events."))
            paragraph(L("Cron-Ausdruck hinzufügen", "Add Cron Expression"),
                L("Klappe im Zeitplan „Cron-Ausdruck hinzufügen“ auf. Gib Minute, Stunde, Tag, Monat und Wochentag ein. Ein Sternchen steht für alle Werte. Klicke auf „Hinzufügen“ und prüfe die Termine. „Übernehmen“ überträgt den Zeitplan in den Entwurf. Sichere anschließend den Dienst.",
                  "Expand Add Cron Expression in the schedule. Enter the minute, hour, day of the month, month, and day of the week. An asterisk matches every value. Click Add and check the events. Click Apply to update the draft, then save the service."))
        case .run:
            paragraph(L("Aktiviert oder deaktiviert?", "Enabled or disabled?"),
                L("Im Editor unter „Aktivierung“ siehst du farbig hervorgehoben „Laden erlaubt“ oder „Laden gesperrt“. Maßgeblich sind die gespeicherten Einstellungen. Sie entscheiden, ob macOS den Dienst etwa bei der nächsten Anmeldung laden darf.",
                  "In the editor, Activation shows “Load Allowed” or “Loading Blocked” in color. The saved settings determine whether macOS can load the service, for example the next time you log in."))
            paragraph(L("Geladen oder entladen?", "Loaded or unloaded?"),
                L("Ist der Dienst geladen, prüft macOS seine Startbedingungen. Das Programm kann dabei noch warten. „Entladen“ stoppt den Dienst bis zum nächsten Laden. Die Datei bleibt erhalten.",
                  "When a service is loaded, macOS checks its start conditions. The program may still be waiting to run. Unload stops the service until it’s loaded again. The file stays in place."))
            BackupExample()
            paragraph(L("Woran erkenne ich den aktuellen Zustand?", "How do I check the current state?"),
                L("Unter „Jetzt“ siehst du den Status. Bei „Bereit“ wartet der geladene Dienst auf seinen Einsatz. Während der Sicherung siehst du „Läuft“ und eine Prozessnummer (PID). Nach dem Entladen steht dort „Nicht geladen“.",
                  "Look under Now. Ready means the service is loaded and waiting to run. During the backup, you’ll see Running and a process ID (PID). After unloading, you’ll see Not Loaded."))
            processControls
            paragraph(L("Starten, stoppen oder entladen?", "Start, stop, or unload?"),
                L("„Starten“ lädt den Dienst bei Bedarf und startet das Programm. „Stoppen“ fordert macOS auf, den aktuellen Prozess zu beenden. Stoker prüft anschließend die PID. Der Dienst bleibt geladen und kann beim nächsten Termin einen neuen Prozess starten. Mit „Entladen“ verhinderst du weitere Starts bis zum nächsten Laden.",
                  "Start loads the service if necessary and runs the program immediately. Stop asks macOS to end the current process. Stoker then checks the PID. The service stays loaded and can start a new process at the next scheduled time or on request. Unload prevents further starts until you load the service again."))
            reloadAndRestart
            paragraph(L("Beim Laden starten und aktiv halten", "Run at Load and Keep Alive"),
                L("Mit „Beim Laden starten“ läuft das Programm gleich beim Laden an. Ist „Aktiv halten“ eingeschaltet, kann macOS das Programm nach dem Stoppen sofort wieder starten. Bleibt ein erwarteter Start aus, prüfe auch die erlaubten Hintergrundobjekte in den Systemeinstellungen.",
                  "Run at Load starts the program when the service loads. If Keep Alive is on, macOS may start the program again immediately after you stop it. If the program doesn’t start when expected, check the background items allowed in System Settings."))
            paragraph(L("Dienstdatei", "Service File"),
                L("Dieser Schalter ändert zuerst deinen Entwurf. Klicke auf „Sichern“, um die Vorgabe in die Datei zu übernehmen. Mit „Nur sichern“ bleibt ein bereits geladener Dienst geladen. Im Beispiel kann die Sicherung deshalb heute um 18 Uhr noch starten.",
                  "This switch changes your draft. Click Save to update the file. If you choose Save Only, a loaded service stays loaded. In the example, today’s backup can still run at 6 PM."))
            paragraph(L("macOS-Systemvorgabe", "macOS Override"),
                L("„Keine Vorgabe“ bedeutet, dass die gespeicherte Dienstdatei entscheidet. „Aktiviert“ erlaubt das Laden, „Deaktiviert“ sperrt es. Diese festen Vorgaben haben Vorrang vor der Datei und bleiben nach einem Neustart erhalten.",
                  "No Override means the saved service file determines whether the service can load. Enabled allows loading and Disabled blocks it. These explicit settings take precedence over the file and persist after a restart."))
            paragraph(L("Die Vorgabe ändern", "Change the override"),
                L("Sichere oder verwirf zuerst offene Änderungen. Wähle dann „Aktiviert“ oder „Deaktiviert“ und bestätige die Änderung. Sobald macOS eine feste Vorgabe gespeichert hat, kannst du zwischen diesen beiden Werten wechseln. Stoker kann den Eintrag eines einzelnen Dienstes nicht löschen. Deshalb ist „Keine Vorgabe“ dann gesperrt.",
                  "Save or discard pending changes first. Select Enabled or Disabled and confirm. Once macOS stores an override, you can switch between those two values. Stoker can’t remove an individual service’s override, so No Override is then unavailable."))
            paragraph(L("Jetzt und künftig ausschalten", "Turn a service off now and for future logins"),
                L("Bei „Keine Vorgabe“ schalte „Dienstdatei“ aus und klicke auf „Sichern“. Wähle bei einem geladenen Dienst „Sichern und entladen“, sonst „Nur sichern“. Hat macOS eine eigene Vorgabe, wähle „Deaktiviert“. Klicke anschließend auf „Entladen“, falls der Dienst noch geladen ist.",
                  "If No Override is selected, turn off Service File and click Save. Choose Save and Unload for a loaded service or Save Only if it’s already unloaded. If macOS has an override, select Disabled and then click Unload if the service is still loaded."))
            paragraph(L("Besonderheit bei Homebrew", "How Homebrew works"),
                L("Im Bereich „Homebrew“ verwendet Stoker für „Laden“ und „Entladen“ die Start- und Stoppfunktion von Homebrew. Dadurch kann sich auch der automatische Start bei der Anmeldung ändern. „Neu laden“ startet den Dienst über Homebrew neu und berücksichtigt deine gespeicherte persönliche Fassung.",
                  "For Homebrew services, Load and Unload use Homebrew’s start and stop commands. This can also change whether the service starts automatically at login. Reload restarts the service through Homebrew and uses your saved custom version if available."))
            paragraph(L("Statuswechsel", "Status changes"),
                L("Beim Laden, Entladen, Neuladen und Stoppen erscheint ein Wartekreis, bis macOS den Wechsel bestätigt oder Stoker ein Problem meldet.",
                  "When you load, unload, reload, or stop a service, a progress indicator appears until macOS confirms the change or Stoker reports a problem."))
            paragraph(L("Aktualisierung", "Refresh"),
                L("Die App liest den Zustand regelmäßig neu ein. Die Überwachung und der Schnellzugriff über die Menüleiste sind während der Laufzeit der App verfügbar.",
                  "Stoker checks the status periodically. Monitoring and menu bar shortcuts are available while the app is running."))
        case .cron:
            paragraph(L("Was ist eine Crontab?", "What is a crontab?"),
                L("Eine Crontab ist eine Liste von Befehlen mit Ausführungszeiten. Öffne unter „Werkzeuge“ den Eintrag „Crontab“. Stoker kann daraus Dienste anlegen oder Zeitpläne von Diensten als Dateien exportieren. Die installierte Crontab bleibt unverändert.",
                  "A crontab lists commands and when to run them. Choose Crontab under Tools. Stoker can create services from these commands or export service schedules to files. Your installed crontab stays unchanged."))
            paragraph(L("Eine Zeile ausprobieren", "Try an example"),
                L("Wähle „Importieren“ und klicke im leeren Dialog auf „Beispiel einsetzen“. Die fünf Felder stehen für Minute, Stunde, Tag im Monat, Monat und Wochentag. Der Beispielbefehl würde montags bis freitags um 09:00 Uhr laufen. Beim Einsetzen wird nichts ausgeführt.",
                  "Choose Import, then click Insert Example in the empty dialog. The five fields specify the minute, hour, day of the month, month, and day of the week. The sample command would run at 9 AM Monday through Friday. Inserting the example doesn’t run it."))
            paragraph(L("Eine Crontab einlesen", "Read a crontab"),
                L("Füge Text ein oder wähle „Datei öffnen …“. Bei einer Benutzer-Crontab folgt der Befehl direkt auf den Zeitplan. Steht davor noch ein Benutzername, wähle „System-Crontab“. Prüfe die Befehle und korrigiere markierte Fehler im Text.",
                  "Paste text or click “Open File…” to read a crontab. In a User Crontab, the command follows the schedule directly. If a username appears before the command, choose System Crontab. Review the commands and correct any flagged errors in the text."))
            paragraph(L("Einträge übernehmen", "Select entries"),
                L("Markiere die gewünschten Zeilen. „Alle“ wählt die gültigen Treffer der Suche aus. „Nur Auswahl“ zeigt deine Markierungen. Unter „Umgebung“ kannst du einzelne Variablen abwählen. Benötigt ein Befehl eine Shell, legt Stoker diese Ausführung automatisch fest.",
                  "Check the rows you want. All selects every valid search result. Selected Only shows your checked rows. Under Environment, you can exclude individual variables. Use Direct to run a program without a shell. If a command requires a shell, Stoker selects Shell automatically."))
            paragraph(L("Dienste anlegen", "Create services"),
                L("Klicke auf „Importieren …“ und wähle den Bereich und den Dateinamen. Eine einzelne Zeile öffnet sich als Entwurf. Bei mehreren Zeilen bestätigst du das Sichern der neuen Dienste gemeinsam.",
                  "Click Import… and choose the domain and filename. A single entry opens as a draft. For multiple entries, you confirm saving the new services together."))
            paragraph(L("Dateien exportieren", "Export files"),
                L("Wähle „Exportieren“ und markiere die Dienste. In der Dateivorschau kannst du bei mehreren Benutzern zwischen den Dateien wechseln. „Exportieren …“ sichert eine Datei pro Benutzer. Kalendertermine und „Beim Laden starten“ werden übernommen, andere Startbedingungen entfallen.",
                  "Choose Export and select the services. If several users are involved, switch between files in the preview. Click Export… to save a file for each user. The export includes calendar events and Run at Load. Other start conditions are omitted."))
        case .loginItems:
            paragraph(L("Was sind Anmeldeobjekte?", "What are login items?"),
                L("Apps, Dokumente und Ordner, die macOS nach deiner Anmeldung öffnet. Die Liste gilt nur für dein Benutzerkonto. Sie entspricht „Bei der Anmeldung öffnen“ in den Systemeinstellungen. Öffne sie unter „Werkzeuge“ → „Anmeldeobjekte“.",
                  "Apps, documents, and folders that macOS opens after you log in. The list applies only to your user account and matches Open at Login in System Settings. Choose Login Items under Tools to see it."))
            paragraph(L("Hinzufügen und entfernen", "Add and remove"),
                L("Klicke auf das Plus und wähle eine App, ein Dokument oder einen Ordner. Mit dem Minus entfernst du den ausgewählten Eintrag. Die Datei selbst bleibt erhalten, und eine laufende App läuft weiter.",
                  "Click the plus button and choose an app, document, or folder. The minus button removes the selected entry. The file itself is kept, and a running app keeps running."))
            paragraph(L("Zugriff erlauben", "Allow access"),
                L("Stoker liest und ändert die Liste über „System Events“, ein Hilfsprogramm von macOS. Beim ersten Öffnen fragt macOS, ob du das erlaubst. Ändern kannst du das in den Systemeinstellungen unter „Datenschutz & Sicherheit“ → „Automation“.",
                  "Stoker reads and changes the list through System Events, a macOS helper. macOS asks for your permission the first time you open the list. You can change this in System Settings → Privacy & Security → Automation."))
            paragraph(L("Hintergrundaktivitäten von Apps", "Background activity of apps"),
                L("Manche Apps starten bei der Anmeldung über einen eigenen Dienst und fehlen deshalb in dieser Liste. Ob sie im Hintergrund laufen dürfen, legst du in den Systemeinstellungen fest.",
                  "Some apps start at login through their own service and don’t appear in this list. Use System Settings to choose whether they may run in the background."))
        case .logs:
            paragraph(L("Hinweise lesen", "Review messages"),
                L("Prüfe zunächst Programm, Arbeitsordner, Argumente und Startbedingungen im Editor. Hinweise beziehen sich auf die Datei, der Status beschreibt die letzte Ausführung.",
                  "Check the program, working directory, arguments, and start conditions in the editor. Validation messages refer to the file. Status shows the results of the last run."))
            paragraph(L("Ausgaben aufzeichnen", "Record output"),
                L("Lege über die Schlüsselpalette getrennte Dateien für Ausgabe und Fehlerausgabe fest. Verwende beschreibbare Pfade. Sichere und lade anschließend den Dienst neu.",
                  "Use the key palette to add separate output and error log files. Choose paths with write access, then save and reload the service."))
            paragraph(L("Protokolle prüfen", "Check the logs"),
                L("Öffne die Protokolle des Dienstes. Ohne konfigurierte Ausgabepfade oder die nötigen Leserechte kann die Ansicht leer bleiben. Der Status hilft, wenn ein Programm schon beim Start scheitert.",
                  "Open the service’s Logs tab. If no output paths are configured or you lack permission to read the files, the view may be empty. Check Status for the reason the last run failed."))
        case .privacy:
            paragraph(L("Systemrechte", "System permissions"),
                L("Änderungen an globalen Diensten können eine Bestätigung durch macOS verlangen. Geschützte Systemdateien sind schreibgeschützt. Bei fehlenden Rechten bleiben einige Statusdaten und Protokolle verborgen.",
                  "Changes to global services may require administrator approval. Protected system files are read-only. Some status information and logs are hidden if you lack the required permissions."))
            paragraph(L("Eigene Dateien", "Your files"),
                L("Durch das Hinzufügen eines Ordners werden dessen Dienstdateien nur in die Übersicht aufgenommen. Lade ausschließlich Dienste, deren Programme und Argumente du kennst.",
                  "Adding a folder simply lists its service files in Stoker. Load only services whose programs and arguments you recognize and trust."))
            paragraph(L("Updates für Stoker", "Stoker Updates"),
                L("Unter „Einstellungen“ › „Updates“ kannst du die automatische Suche beim Start und jede Stunde ausschalten, Beta-Versionen einbeziehen und die Anzeige der Neuigkeiten festlegen. „Jetzt suchen“ funktioniert auch bei ausgeschalteter Automatik. Die Suche auf GitHub überträgt keine Dienstdaten. Starte die Installation im Banner oder in den Einstellungen. Stoker prüft Prüfsumme und Signatur und startet danach neu.",
                  "In Settings › Updates, you can turn off checks at launch and every hour, include beta versions and choose when to show release notes. Check Now works even with automatic checks off. Checks on GitHub send no service data. Start installation from the banner or Settings. Stoker verifies the checksum and signature, then restarts."))
            paragraph(L("Assistent", "Assistant"),
                L("Wähle einen lokalen oder externen Anbieter. Beim Senden können die gesamte Dienstdefinition, Dateipfad, Prüfhinweise und Gesprächsverlauf an diesen Anbieter gehen. Prüfe zuvor die Vorschau auf Zugangsdaten und private Inhalte. Die Modelleinstellungen bleiben nach dem Beenden erhalten. Der API-Schlüssel liegt im macOS-Schlüsselbund.\n\nMit „Claude Code“ oder „ChatGPT (Codex)“ nutzt du dein bestehendes Abo. Installiere dafür das jeweilige Programm und melde dich dort an. Fehlt es, zeigt der Assistent einen Hinweis mit Link zur Installationsanleitung. Stoker startet es im Hintergrund, liest deine Zugangsdaten nicht und gibt dem Modell keinen Zugriff auf Dateien oder Befehle. Die Modelle deines Abos lädt Stoker automatisch. „Standardmodell“ überlässt die Wahl dem Programm.",
                  "Choose a local or external provider. Requests can include the entire service definition, file path, validation messages, and conversation history. Review the preview for sensitive information before sending. Stoker remembers your model settings and stores the API key in the macOS keychain.\n\nChoose Claude Code or ChatGPT (Codex) to use your existing subscription. Install the program and sign in there first. If it’s missing, the assistant shows a hint with a link to the installation guide. Stoker runs it in the background, doesn’t read your credentials, and gives the model no access to files or commands. Stoker loads the models of your subscription automatically. “Default model” leaves the choice to the program."))
            paragraph(L("Mitteilungen", "Notifications"),
                L("Die optionale Überwachung kann Dienstkennungen in Mitteilungen anzeigen. In den Systemeinstellungen kannst du die Anzeige der Vorschau einschränken.",
                  "Monitoring can display service labels in notifications. In System Settings, you can choose when notification previews appear."))
        case .keys:
            VStack(spacing: 13) {
                shortcut(L("Neuen Dienst anlegen", "New Service"), "⌘N")
                shortcut(L("Aus der Zwischenablage", "From Clipboard"), "⇧⌘N")
                shortcut(L("Datei öffnen", "Open File"), "⌘O")
                shortcut(L("Neues Fenster", "New Window"), "⌥⌘T")
                shortcut(L("Änderungen sichern", "Save Changes"), "⌘S")
                shortcut(L("Kopie exportieren", "Export Copy"), "⇧⌘S")
                shortcut(L("Suchen", "Search"), "⌘F")
                shortcut(L("Filter anzeigen", "Show Filters"), "⌥⌘F")
                shortcut(L("Liste aktualisieren", "Refresh List"), "⌘R")
                shortcut(L("Schlüsselpalette im Editor", "Open Key Palette in Editor"), "⇧⌘P")
                shortcut(L("Dienst starten", "Start Service"), "⇧⌘T")
                shortcut(L("XML kopieren", "Copy XML"), "⇧⌘C")
                shortcut(L("Notizen", "Notes"), "⌥⌘N")
                shortcut(L("Jobdefinition löschen", "Delete Job Definition"), "⌘⌫")
                shortcut(L("Einstellungen", "Settings"), "⌘,")
                shortcut(L("Dieses Fenster schließen", "Close This Window"), "esc")
            }
        }
    }

    private func shortcut(_ name: String, _ keys: String) -> some View {
        HStack {
            Text(name)
            Spacer()
            Text(keys).font(.system(size: 13, weight: .medium, design: .monospaced))
                .padding(.horizontal, 8).padding(.vertical, 4)
                .background(.secondary.opacity(0.1), in: RoundedRectangle(cornerRadius: 6))
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                VStack(alignment: .leading, spacing: 7) {
                    Text(L("Hilfe", "Help")).font(.title2.bold()).padding(.horizontal, 10).padding(.bottom, 12)
                    ForEach(HelpTopic.allCases, id: \.self) { item in
                        Button { topic = item } label: {
                            HStack {
                                Image(systemName: item.icon).frame(width: 18)
                                Text(item.title)
                                Spacer()
                            }.padding(9).contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(item == topic ? Color.active : Color.ink)
                        .background(item == topic ? Color.focus : .clear, in: RoundedRectangle(cornerRadius: 8))
                        .accessibilityAddTraits(item == topic ? .isSelected : [])
                    }
                    Spacer()
                }.frame(width: 175).padding(14).padding(.top, 10)
                Divider()
                ScrollView {
                    VStack(alignment: .leading, spacing: 18) {
                        Text(topic.title).font(.title2.bold())
                        article
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .textSelection(.enabled).padding(24)
                }
                .id(topic).background(Color(nsColor: .controlBackgroundColor))
            }
            Divider()
            HStack {
                Spacer()
                Button(L("Schließen", "Close")) { dismiss() }.keyboardShortcut(.defaultAction)
            }.padding(.horizontal, 20).padding(.vertical, 14)
        }
        .frame(width: 692, height: 515)
        .background(Color.rail)
        .onExitCommand { dismiss() }
    }
}
