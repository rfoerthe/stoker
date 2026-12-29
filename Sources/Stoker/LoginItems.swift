import AppKit
import ServiceManagement
import SwiftUI

/// An entry of “Open at Login” in System Settings.
struct LoginItem: Identifiable, Equatable {
    enum Kind { case app, folder, document, missing }

    let name: String
    /// Exactly as System Events reports it, or nil if macOS can't locate the file.
    let path: String?
    let kind: Kind
    var id: String { path ?? "?" + name }

    init(name: String, path: String?) {
        self.name = name
        self.path = path
        var folder: ObjCBool = false
        if let path, FileManager.default.fileExists(atPath: path, isDirectory: &folder) {
            kind = !folder.boolValue ? .document : (path as NSString).pathExtension.lowercased() == "app" ? .app : .folder
        } else {
            kind = .missing
        }
    }

    var kindTitle: String {
        switch kind {
        case .app: "App"
        case .folder: L("Ordner", "Folder")
        case .document: L("Dokument", "Document")
        case .missing: L("Nicht gefunden", "Not Found")
        }
    }
}

/// macOS has not (or no longer) allowed Stoker to control System Events.
struct AutomationDenied: LocalizedError {
    var errorDescription: String? {
        L("Stoker darf „System Events“ nicht steuern.", "Stoker isn’t allowed to control System Events.")
    }
}

/// Reads and changes the login items through System Events. Apple has no other
/// supported interface to the entries of other apps.
enum LoginItems {
    /// Runs an AppleScript with arguments and returns its output.
    typealias Command = (_ script: String, _ arguments: [String]) throws -> String

    static let systemEvents: Command = { script, arguments in
        try Services.run("/usr/bin/osascript", ["-e", script] + arguments)
    }

    static let readScript = """
    on run argv
        tell application "System Events" to set {itemNames, itemPaths} to {name, path} of every login item
        set AppleScript's text item delimiters to character id 31
        return (itemNames as text) & character id 30 & (itemPaths as text)
    end run
    """
    static let addScript = """
    on run argv
        repeat with itemPath in argv
            set itemPath to contents of itemPath
            tell application "System Events" to make new login item at end of login items with properties {path:itemPath, hidden:false}
        end repeat
        return ""
    end run
    """
    static let removePathScript = """
    on run argv
        set itemPath to item 1 of argv
        tell application "System Events" to delete (every login item whose path is itemPath)
        return ""
    end run
    """
    static let removeNameScript = """
    on run argv
        set itemName to item 1 of argv
        tell application "System Events" to delete (every login item whose name is itemName)
        return ""
    end run
    """

    static func parse(_ output: String) throws -> [LoginItem] {
        let output = output.hasSuffix("\n") ? String(output.dropLast()) : output
        let lists = output.components(separatedBy: "\u{1e}")
        guard lists.count == 2 else { throw unreadable }
        if lists.allSatisfy(\.isEmpty) { return [] }
        let names = lists[0].components(separatedBy: "\u{1f}")
        let paths = lists[1].components(separatedBy: "\u{1f}")
        guard names.count == paths.count else { throw unreadable }
        var known = Set<String>()
        return zip(names, paths).map { name, path in
            // AppleScript writes “missing value” for a file that can't be located.
            LoginItem(name: name, path: path.hasPrefix("/") ? path : nil)
        }.filter { known.insert($0.id).inserted }
    }

    private static var unreadable: Problem {
        Problem(L("Die Liste der Anmeldeobjekte ist nicht lesbar.", "The list of login items can’t be read."))
    }

    static func read(run: Command = systemEvents) throws -> [LoginItem] {
        try parse(send(readScript, [], run))
    }

    static func add(_ urls: [URL], run: Command = systemEvents, pause: () -> Void = wait) throws -> [LoginItem] {
        let current = try read(run: run)
        var paths: [String] = []
        for path in urls.map(\.path) where !paths.contains(path) && !contains(path, in: current) { paths.append(path) }
        guard !paths.isEmpty else {
            throw Problem(L("Die Auswahl steht bereits in der Liste.", "The selection is already in the list."))
        }
        _ = try send(addScript, paths, run)
        return try confirm(run, pause) { items in paths.allSatisfy { contains($0, in: items) } }
    }

    static func remove(_ item: LoginItem, run: Command = systemEvents, pause: () -> Void = wait) throws -> [LoginItem] {
        let current = try read(run: run)
        // Someone else already removed it.
        guard current.contains(where: { $0.id == item.id }) else { return current }
        if let path = item.path {
            _ = try send(removePathScript, [path], run)
        } else {
            // Only the name is left to address this entry, so it has to be unique.
            guard current.filter({ $0.name.localizedCaseInsensitiveCompare(item.name) == .orderedSame }).count == 1 else {
                throw Problem(L("Mehrere Anmeldeobjekte heißen „\(item.name)“. Entferne den Eintrag in den Systemeinstellungen.",
                                "Several login items are named “\(item.name)”. Remove the entry in System Settings."))
            }
            _ = try send(removeNameScript, [item.name], run)
        }
        return try confirm(run, pause) { items in !items.contains { $0.id == item.id } }
    }

    /// macOS applies changes with a delay. Only reads again, never repeats the change.
    private static func confirm(_ run: Command, _ pause: () -> Void, _ done: ([LoginItem]) -> Bool) throws -> [LoginItem] {
        for attempt in 0..<6 {
            if attempt > 0 { pause() }
            let items = try read(run: run)
            if done(items) { return items }
        }
        throw Problem(L("macOS hat die Änderung nicht bestätigt. Prüfe die Anmeldeobjekte in den Systemeinstellungen.",
                        "macOS didn’t confirm the change. Check the login items in System Settings."))
    }

    static func wait() { Thread.sleep(forTimeInterval: 0.4) }

    /// macOS may report another path to the same file, for example for Safari.
    private static func contains(_ path: String, in items: [LoginItem]) -> Bool {
        func identifier(_ path: String) -> NSObjectProtocol? {
            try? URL(fileURLWithPath: path).resourceValues(forKeys: [.fileResourceIdentifierKey]).fileResourceIdentifier
        }
        if items.contains(where: { $0.path == path }) { return true }
        guard let file = identifier(path) else { return false }
        return items.contains { $0.path.flatMap(identifier)?.isEqual(file) == true }
    }

    private static func send(_ script: String, _ arguments: [String], _ run: Command) throws -> String {
        do { return try run(script, arguments) } catch {
            if error.localizedDescription.hasSuffix("(-1743)") { throw AutomationDenied() }
            throw error
        }
    }
}

@MainActor final class LoginItemList: ObservableObject {
    @Published private(set) var items: [LoginItem] = []
    @Published private(set) var ready = false
    @Published private(set) var working = false
    @Published private(set) var denied = false
    @Published private(set) var failure: String?
    private let run: LoginItems.Command

    init(run: @escaping LoginItems.Command = LoginItems.systemEvents) { self.run = run }

    func refresh() { perform { try LoginItems.read(run: $0) } }
    func add(_ urls: [URL]) { perform { try LoginItems.add(urls, run: $0) } }
    func remove(_ item: LoginItem) { perform { try LoginItems.remove(item, run: $0) } }

    private func perform(_ work: @escaping (LoginItems.Command) throws -> [LoginItem]) {
        // Even reading can bring up the macOS permission dialog.
        guard !snapshotMode, !working else { return }
        working = true
        failure = nil
        let run = run
        DispatchQueue.global(qos: .userInitiated).async {
            let result = Result { try work(run) }
            var latest = try? result.get()
            // After a failed change, the list still has to show what is really there.
            if case .failure(let error) = result, !(error is AutomationDenied) { latest = try? LoginItems.read(run: run) }
            DispatchQueue.main.async {
                self.working = false
                self.ready = true
                if let latest { self.items = latest }
                if case .failure(let error) = result {
                    self.denied = error is AutomationDenied
                    self.failure = self.denied ? nil : error.localizedDescription
                } else {
                    self.denied = false
                }
            }
        }
    }
}

struct LoginItemsPanel: View {
    @StateObject private var list: LoginItemList
    @State private var selection: LoginItem.ID?
    @State private var removing: LoginItem?
    @Environment(\.dismiss) private var dismiss

    @MainActor init(list: LoginItemList? = nil) {
        _list = StateObject(wrappedValue: list ?? LoginItemList())
    }

    private var selected: LoginItem? { list.items.first { $0.id == selection } }

    var body: some View {
        ToolFrame(title: L("Anmeldeobjekte", "Login Items"), icon: "person.crop.circle.badge.checkmark",
                  subtitle: L("Diese Objekte öffnet macOS nach deiner Anmeldung.", "macOS opens these items after you log in.")) {
            VStack(alignment: .leading, spacing: 12) {
                VStack(spacing: 0) {
                    entries.frame(height: 250)
                    Divider()
                    controls
                }
                .background(Color.paper, in: RoundedRectangle(cornerRadius: 12))
                if let failure = list.failure {
                    Label(failure, systemImage: "exclamationmark.triangle")
                        .font(.callout).foregroundStyle(Color.red).textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        } actions: {
            Button(L("Systemeinstellungen …", "System Settings…")) { SMAppService.openSystemSettingsLoginItems() }
                .buttonStyle(CapsuleButton())
                .help(L("Anmeldeobjekte und Hintergrundaktivitäten in den Systemeinstellungen öffnen",
                        "Open login items and background activity in System Settings"))
            Spacer()
            Button(L("Fertig", "Done")) { dismiss() }
                .keyboardShortcut(.defaultAction).buttonStyle(CapsuleButton(primary: true))
        }
        .onAppear { list.refresh() }
        // The list or the permission may have changed in System Settings meanwhile.
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in list.refresh() }
        .alert(L("„\(removing?.name ?? "")“ entfernen?", "Remove “\(removing?.name ?? "")”?"),
               isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }), presenting: removing) { item in
            Button(L("Entfernen", "Remove"), role: .destructive) { list.remove(item) }
            Button(L("Abbrechen", "Cancel"), role: .cancel) {}
        } message: { _ in
            Text(L("macOS öffnet das Objekt nach der Anmeldung nicht mehr automatisch. Die Datei selbst bleibt erhalten.",
                   "macOS will no longer open the item automatically after login. The file itself is kept."))
        }
    }

    @ViewBuilder private var entries: some View {
        if list.denied {
            ContentUnavailableView {
                Label(L("Kein Zugriff", "No Access"), systemImage: "lock")
            } description: {
                Text(L("Erlaube Stoker in den Systemeinstellungen unter „Datenschutz & Sicherheit“ → „Automation“, „System Events“ zu steuern.",
                       "In System Settings → Privacy & Security → Automation, allow Stoker to control System Events."))
            } actions: {
                Button(L("Automation öffnen …", "Open Automation…")) {
                    if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Automation") {
                        NSWorkspace.shared.open(url)
                    }
                }
            }
        } else if !list.ready {
            ProgressView().controlSize(.small).frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if list.items.isEmpty {
            ContentUnavailableView(L("Keine Anmeldeobjekte", "No Login Items"), systemImage: "person.crop.circle",
                description: Text(L("Klicke auf das Plus, um eine App hinzuzufügen.", "Click the plus button to add an app.")))
        } else {
            List(list.items, selection: $selection) { item in
                LoginItemRow(item: item)
                    .alignmentGuide(.listRowSeparatorLeading) { _ in 39 }
                    .contextMenu {
                        Button(L("Im Finder zeigen", "Show in Finder")) { reveal(item) }.disabled(item.kind == .missing)
                        Button(L("Entfernen …", "Remove…")) { removing = item }.disabled(list.working)
                    }
            }
            .listStyle(.inset).scrollContentBackground(.hidden)
            .onDeleteCommand { if !list.working { removing = selected } }
            .accessibilityLabel(L("Anmeldeobjekte", "Login Items"))
        }
    }

    private var controls: some View {
        HStack(spacing: 4) {
            GlyphButton("plus", L("Anmeldeobjekt hinzufügen …", "Add Login Item…"), perform: pick)
                .disabled(list.working || !list.ready || list.denied)
            GlyphButton("minus", L("Ausgewähltes Objekt entfernen …", "Remove Selected Item…")) { removing = selected }
                .disabled(list.working || selected == nil || list.denied)
            Spacer()
            if list.working && list.ready { ProgressView().controlSize(.small).padding(.trailing, 4) }
            GlyphButton("folder", L("Im Finder zeigen", "Show in Finder")) { if let selected { reveal(selected) } }
                .disabled(selected == nil || selected?.kind == .missing || list.denied)
        }
        .padding(.horizontal, 8).padding(.vertical, 4)
    }

    private func reveal(_ item: LoginItem) {
        guard !snapshotMode, let path = item.path else { return }
        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
    }

    private func pick() {
        guard !snapshotMode else { return }
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.prompt = L("Hinzufügen", "Add")
        panel.message = L("Wähle Apps, Dokumente oder Ordner, die macOS nach der Anmeldung öffnen soll.",
                          "Choose apps, documents, or folders for macOS to open after you log in.")
        if panel.runModal() == .OK { list.add(panel.urls) }
    }
}

private struct LoginItemRow: View {
    let item: LoginItem

    var body: some View {
        HStack(spacing: 11) {
            Group {
                if let path = item.path, item.kind != .missing {
                    Image(nsImage: NSWorkspace.shared.icon(forFile: path)).resizable()
                } else {
                    Image(systemName: "questionmark.app.dashed").resizable().scaledToFit().foregroundStyle(Color.muted)
                }
            }
            .frame(width: 28, height: 28).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: item.name).fontWeight(.medium).lineLimit(1).truncationMode(.middle)
                if let path = item.path {
                    Text(verbatim: path).font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                }
            }
            Spacer(minLength: 8)
            if item.kind == .missing {
                Label(item.kindTitle, systemImage: "exclamationmark.triangle.fill")
                    .font(.callout).foregroundStyle(.orange).fixedSize()
            } else {
                Text(item.kindTitle).font(.callout).foregroundStyle(.secondary).fixedSize()
            }
        }
        .padding(.vertical, 4)
        .help(item.path ?? item.name)
        .accessibilityElement(children: .combine)
    }
}
