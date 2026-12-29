import SwiftUI
import AppKit
import OSLog

private enum LogStream: String, CaseIterable {
    case stdout = "Ausgabe", stderr = "Fehlerausgabe", system = "launchd"
    var title: String {
        switch self {
        case .stdout: return L(rawValue, "Output")
        case .stderr: return L(rawValue, "Error Output")
        case .system: return rawValue
        }
    }
    var key: String {
        switch self {
        case .stdout: return "StandardOutPath"
        case .stderr: return "StandardErrorPath"
        case .system: return ""
        }
    }
}

private struct LogFailure: LocalizedError {
    var errorDescription: String?
    init(_ text: String) { errorDescription = text }
}

private struct LogSource: Equatable {
    let stream: LogStream
    let label: String
    let file: URL?
    let path: String

    init(_ stream: LogStream, job: Service, plist: [String: Any]) {
        self.stream = stream
        label = job.label
        path = plist[stream.key] as? String ?? ""
        if path.hasPrefix("/") {
            file = URL(fileURLWithPath: path).standardizedFileURL
        } else if !path.isEmpty, let dir = plist["WorkingDirectory"] as? String, dir.hasPrefix("/") {
            file = URL(fileURLWithPath: dir, isDirectory: true).appendingPathComponent(path).standardizedFileURL
        } else {
            file = nil
        }
    }

    var description: String {
        if stream == .system { return L("Systemprotokoll für ", "System log for ") + label }
        return file?.path ?? (path.isEmpty ? stream.key : path)
    }

    // Only offer the trash action for an ordinary, private, non-executable log file.
    func trashCandidate() -> LogCandidate? {
        guard let file, ["out", "err", "log", "stdout", "stderr"].contains(file.pathExtension.lowercased()) else { return nil }
        let fm = FileManager.default
        let actual = file.resolvingSymlinksInPath()
        let roots = [fm.homeDirectoryForCurrentUser, fm.temporaryDirectory, URL(fileURLWithPath: "/private/tmp")]
        guard roots.contains(where: { actual.path.hasPrefix($0.resolvingSymlinksInPath().path + "/") }),
              fm.isDeletableFile(atPath: file.path) else { return nil }
        var state = stat()
        guard lstat(file.path, &state) == 0, (state.st_mode & S_IFMT) == S_IFREG,
              (state.st_mode & 0o111) == 0, state.st_nlink == 1, state.st_uid == getuid() else { return nil }
        return LogCandidate(url: file, inode: state.st_ino, device: state.st_dev)
    }
}

private struct LogCandidate: Equatable {
    var url: URL
    var inode: ino_t
    var device: dev_t
}

private struct LogCursor {
    var offset: UInt64 = 0
    var inode: ino_t?
    var trailing = Data()
    var nextDate: Date?
    static let maximum = 256 * 1024

    mutating func read(_ source: LogSource) throws -> String {
        if source.stream == .system { return try system(source.label) }
        guard let url = source.file else {
            if source.path.isEmpty {
                throw LogFailure(L("Lege im Editor unter „\(source.stream.key)“ einen Dateipfad für diese Ausgabe fest.", "Set a file path for this output under “\(source.stream.key)” in the editor."))
            }
            throw LogFailure(L("Ein relativer Pfad benötigt ein absolutes Arbeitsverzeichnis.", "A relative path requires an absolute working directory."))
        }

        // Open non-blocking before inspecting the descriptor so pipes and devices cannot stall a refresh.
        let fd = open(url.path, O_RDONLY | O_CLOEXEC | O_NONBLOCK | O_NOFOLLOW)
        guard fd >= 0 else {
            if errno == ENOENT { throw LogFailure(L("Die Datei existiert noch nicht. Sie kann beim nächsten Start des Dienstes entstehen.", "The file does not exist yet. It may be created the next time the service starts.")) }
            if errno == EACCES || errno == EPERM { throw LogFailure(L("Dir fehlt die Leseberechtigung für diese Datei.", "You don’t have permission to read this file.")) }
            throw LogFailure(L("Datei nicht lesbar. \(String(cString: strerror(errno)))", "Can’t read file. \(String(cString: strerror(errno)))"))
        }
        let file = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        defer { try? file.close() }
        var details = stat()
        guard fstat(fd, &details) == 0, (details.st_mode & S_IFMT) == S_IFREG else {
            throw LogFailure(L("Nur reguläre Protokolldateien lassen sich anzeigen.", "Only regular log files can be displayed."))
        }
        let size = UInt64(details.st_size)
        var prefix = ""
        if inode != details.st_ino || size < offset {
            if inode != nil { prefix = L("\n── Neue Datei ──\n", "\n── New file ──\n") }
            inode = details.st_ino
            offset = 0
            trailing.removeAll()
        }
        if size - offset > Self.maximum {
            offset = size - UInt64(Self.maximum)
            trailing.removeAll()
            prefix += L("… Ältere Ausgabe ausgeblendet …\n", "… Earlier output hidden …\n")
        }
        guard offset < size else { return prefix }
        try file.seek(toOffset: offset)
        let bytes = try file.read(upToCount: Int(size - offset)) ?? Data()
        offset += UInt64(bytes.count)
        trailing.append(bytes)
        // Keep a split multibyte character for the next update.
        let end = trailing.count
        if let start = trailing.suffix(4).lastIndex(where: { $0 & 0xc0 != 0x80 }) {
            let b = trailing[start]
            let length = b >= 0xf0 ? 4 : b >= 0xe0 ? 3 : b >= 0xc0 ? 2 : 1
            if end - start < length {
                let body = trailing.prefix(start)
                trailing = Data(trailing.suffix(end - start))
                return prefix + String(decoding: body, as: UTF8.self)
            }
        }
        defer { trailing.removeAll() }
        return prefix + String(decoding: trailing, as: UTF8.self)
    }

    private mutating func system(_ label: String) throws -> String {
        guard !label.isEmpty else { throw LogFailure(L("Für die Suche im Systemprotokoll fehlt die Kennung.", "A label is required to search the system log.")) }
        let store = try OSLogStore(scope: .system)
        let until = Date()
        let start = nextDate ?? until.addingTimeInterval(-15 * 60)
        let predicate = NSPredicate(format: "process == %@ AND eventMessage CONTAINS[c] %@", "launchd", label)
        let entries = try store.getEntries(at: store.position(date: start), matching: predicate)
        var text = ""
        let format = DateFormatter()
        format.dateFormat = "HH:mm:ss.SSS"
        for entry in entries {
            if entry.date >= until { break }
            guard entry.date >= start, entry.composedMessage.localizedCaseInsensitiveContains(label) else { continue }
            text += "\(format.string(from: entry.date))  \(entry.composedMessage)\n"
            if text.utf8.count > Self.maximum * 2 { text = String(text.suffix(Self.maximum)) }
        }
        nextDate = until
        return text
    }
}

struct LogPanel: View {
    let job: Service
    let plist: [String: Any]
    @State private var stream: LogStream
    @State private var paused = false
    @State private var query = ""
    @State private var content = ""
    @State private var problem: String?
    @State private var cursor = LogCursor()
    @State private var candidate: LogCandidate?
    @State private var pendingTrash: LogCandidate?
    @State private var trashError: String?
    @State private var loading = false
    @State private var refreshKey = UUID()

    init(job: Service, plist: [String: Any]) {
        self.job = job
        self.plist = plist
        let initial: LogStream = plist["StandardOutPath"] != nil ? .stdout : plist["StandardErrorPath"] != nil ? .stderr : .system
        _stream = State(initialValue: initial)
    }

    private var source: LogSource { LogSource(stream, job: job, plist: plist) }

    var body: some View {
        VStack(spacing: 12) {
            Picker(L("Protokoll", "Log"), selection: $stream) {
                ForEach(LogStream.allCases, id: \.self) { Text($0.title).tag($0) }
            }
            .labelsHidden().pickerStyle(.segmented)

            HStack(spacing: 8) {
                Image(systemName: stream == .system ? "desktopcomputer" : "doc.plaintext")
                Text(source.description).lineLimit(1).truncationMode(.middle).textSelection(.enabled).help(source.description)
                Spacer(minLength: 4)
                if loading { ProgressView().controlSize(.small) }
                if let file = source.file {
                    control(L("Im Finder zeigen", "Show in Finder"), icon: "folder") {
                        NSWorkspace.shared.activateFileViewerSelecting([file])
                    }
                    control(L("In den Papierkorb legen", "Move to Trash"), icon: "trash") { pendingTrash = candidate }
                        .disabled(candidate == nil)
                        .help(candidate == nil ? L("Nur eigene, reguläre Protokolldateien lassen sich verschieben.", "Only regular log files you own can be moved to the Trash.") : L("Datei in den Papierkorb legen", "Move File to Trash"))
                }
            }
            .font(.callout).foregroundStyle(.secondary)

            HStack(spacing: 8) {
                control(paused ? L("Fortsetzen", "Resume") : L("Pausieren", "Pause"), icon: paused ? "play.fill" : "pause.fill") {
                    paused.toggle()
                    if !paused { refreshKey = UUID() }
                }
                control(L("Jetzt aktualisieren", "Refresh Now"), icon: "arrow.clockwise") { refreshKey = UUID() }
                control(L("Zeitstempel einsetzen", "Insert Timestamp"), icon: "flag") {
                    let stamp = Date().formatted(date: .numeric, time: .standard)
                    append("\n── \(stamp) ──\n")
                }
                control(L("Ansicht leeren", "Clear View"), icon: "eraser") { content = "" }
                HStack(spacing: 5) {
                    Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                    TextField(L("Im Protokoll suchen", "Search log"), text: $query).textFieldStyle(.plain)
                    if !query.isEmpty {
                        Button { query = "" } label: { Image(systemName: "xmark.circle.fill") }.buttonStyle(.plain)
                    }
                }
                .padding(6).background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 7))
            }

            if let problem {
                Label(problem, systemImage: "info.circle").font(.callout)
                    .foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading)
            }
            ZStack {
                LogText(text: content, query: query, follow: !paused)
                if content.isEmpty {
                    VStack(spacing: 8) {
                        Image(systemName: "text.alignleft").font(.title2)
                        Text(loading ? L("Protokoll wird gelesen …", "Reading log…") : L("Keine Einträge", "No Entries")).font(.headline)
                        if stream == .system && problem == nil && !loading {
                            Text(L("Nur zugängliche Meldungen dieses Dienstes aus den letzten 15 Minuten und neue Einträge.", "Shows available messages for this service from the last 15 minutes and any new entries.")).font(.caption)
                        }
                    }
                    .foregroundStyle(.secondary).multilineTextAlignment(.center).padding(25)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).stroke(.quaternary))

            HStack {
                Label(paused ? L("Pausiert", "Paused") : L("Automatische Aktualisierung", "Automatic Updates"), systemImage: paused ? "pause.circle" : "circle.fill")
                    .foregroundStyle(paused ? Color.secondary : Color.accentColor)
                Spacer()
                if !query.isEmpty && content.range(of: query, options: .caseInsensitive) == nil {
                    Text(L("Keine Treffer", "No Results"))
                } else {
                    Text(L("Max. 256 KiB pro Abruf", "Up to 256 KiB per update"))
                }
            }
            .font(.caption).foregroundStyle(.secondary)
        }
        .padding(18)
        .onChange(of: source) { _, _ in
            cursor = LogCursor()
            content = ""
            candidate = nil
            problem = nil
            paused = false
            refreshKey = UUID()
        }
        .task(id: refreshKey) {
            let context = source
            repeat {
                loading = true
                let before = cursor
                let result = await Task.detached(priority: .utility) {
                    var next = before
                    do {
                        let chunk = try next.read(context)
                        return (next, chunk, context.trashCandidate(), Optional<String>.none)
                    } catch {
                        return (before, "", nil, Optional(error.localizedDescription))
                    }
                }.value
                guard !Task.isCancelled, source == context else { return }
                loading = false
                cursor = result.0
                append(result.1)
                candidate = result.2
                problem = result.3
                if paused { return }
                do { try await Task.sleep(for: .seconds(context.stream == .system ? 5 : 1)) }
                catch { return }
            } while !paused && !Task.isCancelled
        }
        .alert(L("Protokolldatei in den Papierkorb legen?", "Move Log File to Trash?"), isPresented: Binding(get: { pendingTrash != nil }, set: { if !$0 { pendingTrash = nil } }), presenting: pendingTrash) { item in
            Button(L("Abbrechen", "Cancel"), role: .cancel) {}
            Button(L("In den Papierkorb", "Move to Trash"), role: .destructive) {
                do {
                    guard source.trashCandidate() == item else { throw LogFailure(L("Die Datei hat sich geändert. Bitte versuche es erneut.", "The file has changed. Please try again.")) }
                    try FileManager.default.trashItem(at: item.url, resultingItemURL: nil)
                    content = ""
                    cursor = LogCursor()
                    candidate = nil
                    refreshKey = UUID()
                } catch { trashError = error.localizedDescription }
            }
        } message: { item in
            Text(item.url.path)
        }
        .alert(L("Datei konnte nicht verschoben werden", "Could Not Move File"), isPresented: Binding(get: { trashError != nil }, set: { if !$0 { trashError = nil } })) {
            Button("OK") {}
        } message: { Text(trashError ?? "") }
    }

    private func append(_ chunk: String) {
        guard !chunk.isEmpty else { return }
        content.append(chunk)
        if content.utf8.count > LogCursor.maximum {
            content = String(decoding: content.utf8.suffix(LogCursor.maximum), as: UTF8.self)
        }
    }

    private func control(_ title: String, icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon).frame(width: 19, height: 19)
        }
        .help(title).accessibilityLabel(title)
    }
}

// NSTextView keeps selection and keyboard copying available even for large log buffers.
private struct LogText: NSViewRepresentable {
    let text: String
    let query: String
    let follow: Bool

    final class Coordinator { var query = "" }
    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSTextView.scrollableTextView()
        guard let view = scroll.documentView as? NSTextView else { return scroll }
        view.isEditable = false
        view.isSelectable = true
        view.isRichText = false
        view.textContainerInset = NSSize(width: 8, height: 10)
        view.font = .monospacedSystemFont(ofSize: 12, weight: .regular)
        view.textColor = .textColor
        view.backgroundColor = .textBackgroundColor
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        guard let view = scroll.documentView as? NSTextView, let storage = view.textStorage,
              view.string != text || context.coordinator.query != query else { return }
        let changedSearch = context.coordinator.query != query
        context.coordinator.query = query
        if view.string != text { view.string = text }
        let string = text as NSString
        let full = NSRange(location: 0, length: string.length)
        storage.beginEditing()
        storage.removeAttribute(.backgroundColor, range: full)
        var first: NSRange?
        if !query.isEmpty {
            var step = full
            while step.length > 0 {
                let match = string.range(of: query, options: .caseInsensitive, range: step)
                guard match.location != NSNotFound, match.length > 0 else { break }
                if first == nil { first = match }
                storage.addAttribute(.backgroundColor, value: NSColor.systemYellow.withAlphaComponent(0.45), range: match)
                step = NSRange(location: NSMaxRange(match), length: string.length - NSMaxRange(match))
            }
        }
        storage.endEditing()
        if changedSearch, let first { view.scrollRangeToVisible(first) }
        else if follow && query.isEmpty { view.scrollToEndOfDocument(nil) }
    }
}
