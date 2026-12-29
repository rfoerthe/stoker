import Foundation

// One cron expression can represent many calendar records. Keep conversion
// independent of the UI so import and the schedule sheet share the same rules.
enum CronSchedule {
    typealias Record = [String: Int]
    static let keys = ["Minute", "Hour", "Day", "Month", "Weekday"]
    static var names: [String] {
        AppLanguage.isEnglish ? keys : ["Minute", "Stunde", "Tag", "Monat", "Wochentag"]
    }
    static let limits = [0...59, 0...23, 1...31, 1...12, 0...7]
    static let maximum = 10_000
    static let macros = [
        "@yearly": "0 0 1 1 *", "@annually": "0 0 1 1 *", "@monthly": "0 0 1 * *",
        "@weekly": "0 0 * * 0", "@daily": "0 0 * * *", "@midnight": "0 0 * * *",
        "@hourly": "0 * * * *"
    ]

    struct Problem: LocalizedError {
        // The user can change languages while a schedule or crontab is open.
        private let describe: @Sendable () -> String
        var errorDescription: String? { describe() }
        init(_ text: @escaping @autoclosure @Sendable () -> String) { describe = text }
    }

    static func records(in job: [String: Any]) -> [Record] {
        if let one = job["StartCalendarInterval"] as? Record { return [one] }
        return job["StartCalendarInterval"] as? [Record] ?? []
    }

    private struct Slot: Hashable {
        let value: Int?
        var from = 0
        var through = 59
    }

    private static func field(_ token: String, _ index: Int, extended: Bool) throws -> [Slot] {
        if token == "*" { return [Slot(value: nil)] }
        let limit = limits[index]
        let aliases: [String]
        switch index {
        case 3: aliases = ["jan","feb","mar","apr","may","jun","jul","aug","sep","oct","nov","dec"]
        case 4: aliases = ["sun","mon","tue","wed","thu","fri","sat"]
        default: aliases = []
        }

        func endpoint(_ text: String, clock: Bool) throws -> (Int, Int?) {
            if let alias = aliases.firstIndex(of: text.lowercased()) { return (alias + limit.lowerBound, nil) }
            let pair = text.components(separatedBy: ":")
            guard let number = Int(pair[0]), limit.contains(number), !pair[0].hasPrefix("+") else {
                throw Problem(L("\(names[index]) muss zwischen \(limit.lowerBound) und \(limit.upperBound) liegen.", "\(names[index]) must be between \(limit.lowerBound) and \(limit.upperBound)."))
            }
            if pair.count == 1 { return (number, nil) }
            guard clock, pair.count == 2, let minute = Int(pair[1]), limits[0].contains(minute) else {
                throw Problem(L("Ungültige Zeitangabe „\(text)“ für \(names[index]).", "Invalid time “\(text)” for \(names[index])."))
            }
            return (number, minute)
        }

        var values = [Slot]()
        var seen = Set<Slot>()
        for item in token.components(separatedBy: ",") {
            let stepped = item.components(separatedBy: "/")
            let strideValue: Int
            if stepped.count == 1 {
                strideValue = 1
            } else {
                guard stepped.count == 2, let step = Int(stepped[1]), (2...limit.upperBound).contains(step) else {
                    throw Problem(L("\(names[index]) benötigt eine Schrittweite von 2 bis \(limit.upperBound).", "\(names[index]) requires a step between 2 and \(limit.upperBound)."))
                }
                strideValue = step
            }

            let ends = stepped[0].components(separatedBy: "-")
            let first, last: (Int, Int?)
            if stepped[0] == "*" {
                first = (limit.lowerBound, nil)
                last = (limit.upperBound, nil)
            } else if ends.count == 1 {
                first = try endpoint(ends[0], clock: false)
                last = stepped.count == 1 ? first : (limit.upperBound, nil)
            } else if ends.count == 2 {
                let clock = index == 1 && extended && stepped.count == 1
                first = try endpoint(ends[0], clock: clock)
                last = try endpoint(ends[1], clock: clock)
                guard first.0 < last.0 else {
                    throw Problem(L("Bei „\(item)“ muss der erste Wert kleiner als der letzte sein.", "The first value in “\(item)” must be less than the last."))
                }
            } else {
                throw Problem(L("Ungültiger Bereich für \(names[index]).", "Invalid range for \(names[index])."))
            }
            for value in stride(from: first.0, through: last.0, by: strideValue) {
                let slot = Slot(value: value, from: value == first.0 ? (first.1 ?? 0) : 0,
                                through: value == last.0 ? (last.1 ?? 59) : 59)
                if seen.insert(slot).inserted { values.append(slot) }
            }
        }
        return values
    }

    static func expand(_ expression: String, extended: Bool = true) throws -> [Record] {
        let text = expression.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let tokens = (macros[text] ?? text).split(whereSeparator: \.isWhitespace).map(String.init)
        guard tokens.count == keys.count else {
            throw Problem(L("Erwartet werden Minute, Stunde, Tag, Monat und Wochentag.", "Enter the minute, hour, day, month, and weekday."))
        }
        let fields = try tokens.indices.map { try field(tokens[$0], $0, extended: extended) }
        var records = [Record]()
        var seen = Set<Record>()
        for weekday in fields[4] {
            for month in fields[3] {
                for day in fields[2] {
                    for hour in fields[1] {
                        var base = Record()
                        base["Weekday"] = weekday.value
                        base["Month"] = month.value
                        base["Day"] = day.value
                        base["Hour"] = hour.value
                        for minute in fields[0] {
                            let values: [Int?]
                            if let number = minute.value {
                                values = [number]
                            } else if base.isEmpty {
                                values = [nil]
                            } else {
                                values = (hour.from...hour.through).map { $0 }
                            }
                            for minuteValue in values {
                                var row = base
                                row["Minute"] = minuteValue
                                if seen.insert(row).inserted { records.append(row) }
                                if records.count > maximum {
                                    throw Problem(L("Über 10.000 Einträge. Bitte den Zeitraum einschränken.", "More than 10,000 entries. Narrow the time range."))
                                }
                            }
                        }
                    }
                }
            }
        }
        return records
    }

    // Only collapse rows along one axis at a time. This never introduces
    // extra runs for entries such as 08:15 and 09:45.
    static func compact(_ rows: [Record]) -> [String] {
        var groups = rows.map { row in keys.map { row[$0].map { String($0) } ?? "*" } }
        for column in keys.indices {
            var order = [[String]]()
            var buckets = [[String]: Set<Int>]()
            for var group in groups {
                let value = Int(group[column])
                if value != nil { group[column] = "" }
                if buckets[group] == nil {
                    order.append(group)
                    buckets[group] = []
                }
                if let value { buckets[group]?.insert(value) }
            }
            groups = order.map { group in
                guard let values = buckets[group], !values.isEmpty else { return group }
                var merged = group
                merged[column] = values.sorted().map(String.init).joined(separator: ",")
                return merged
            }
        }
        return groups.map { $0.joined(separator: " ") }
    }
}

enum CronFile {
    typealias Job = [String: Any]
    struct Item: Identifiable {
        let id = UUID()
        var label: String?
        var sourceLine: Int?
        var command: String
        var scheduled: String
        var user: String
        var failure: Error?
        var issue: String? { failure?.localizedDescription }
        var title: String {
            if let label { return label }
            if let sourceLine { return L("Zeile \(sourceLine)", "Line \(sourceLine)") }
            return L("Ohne Namen", "Untitled")
        }
        var job: Job = [:]
        var variables = [String: String]()
        var included = Set<String>()
        var shell = false
        var shellRequired = false

        var output: Job {
            var result = job
            let env = variables.filter { included.contains($0.key) }
            if !env.isEmpty { result["EnvironmentVariables"] = env }
            if shell || shellRequired {
                let executable = env["SHELL"].flatMap { $0.hasPrefix("/") ? $0 : nil } ?? "/bin/sh"
                result["ProgramArguments"] = [executable, "-c", command]
                for key in ["StandardInPath", "StandardOutPath", "StandardErrorPath"] {
                    result.removeValue(forKey: key)
                }
            }
            return result
        }
    }

    private static func assignment(_ line: String) -> (String, String)? {
        let pair = line.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
        guard pair.count == 2 else { return nil }
        let name = String(pair[0]).trimmingCharacters(in: .whitespaces)
        guard name.range(of: "^[A-Za-z_][A-Za-z0-9_]*$", options: .regularExpression) != nil else { return nil }
        var value = String(pair[1]).trimmingCharacters(in: .whitespaces)
        if value.count >= 2, (value.first == "\"" || value.first == "'"), value.first == value.last {
            value = String(value.dropFirst().dropLast())
        }
        return (name, value)
    }

    // Only split commands that don't depend on shell quoting or expansion.
    // Preserve all other commands verbatim for the selected shell.
    static func directCommand(_ command: String) -> Job? {
        let parts = command.split(whereSeparator: \.isWhitespace).map(String.init)
        guard parts.first?.hasPrefix("/") == true else { return nil }
        var arguments = [String]()
        var job = Job()
        var index = 0
        while index < parts.count {
            let item = parts[index]
            index += 1
            if item == "2>&1", let path = job["StandardOutPath"] as? String {
                job["StandardErrorPath"] = path
                continue
            }
            let operators = [("2>>", "StandardErrorPath"), ("2>", "StandardErrorPath"),
                             ("1>>", "StandardOutPath"), ("1>", "StandardOutPath"),
                             (">>", "StandardOutPath"), (">", "StandardOutPath"), ("<", "StandardInPath")]
            if let (symbol, key) = operators.first(where: { item.hasPrefix($0.0) }) {
                var value = String(item.dropFirst(symbol.count))
                if value.isEmpty, index < parts.count {
                    value = parts[index]
                    index += 1
                }
                guard job[key] == nil, value.hasPrefix("/"), safeWord(value) else { return nil }
                job[key] = value
            } else {
                guard safeWord(item) else { return nil }
                arguments.append(item)
            }
        }
        guard !arguments.isEmpty else { return nil }
        job["ProgramArguments"] = arguments
        return job
    }

    private static func safeWord(_ value: String) -> Bool {
        !value.isEmpty && value.rangeOfCharacter(from: CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789_@./,:+-=").inverted) == nil
    }

    static func parse(_ text: String, system: Bool, existing: Set<String>) -> [Item] {
        var items = [Item]()
        var variables = [String: String]()
        var index = 1
        for (number, raw) in text.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline).enumerated() {
            let line = String(raw).trimmingCharacters(in: .whitespaces)
            guard !line.isEmpty, !line.hasPrefix("#") else { continue }
            if let (name, value) = assignment(line) {
                variables[name] = value
                continue
            }
            let count = line.hasPrefix("@") ? 1 : 5
            let end = system ? count + 1 : count
            let fields = line.split(maxSplits: end, whereSeparator: \.isWhitespace).map(String.init)
            let schedule = fields.prefix(count).joined(separator: " ")
            let user = system && fields.indices.contains(count) ? fields[count] : ""
            let rawCommand = fields.indices.contains(end) ? fields[end] : ""
            let command = rawCommand.replacingOccurrences(of: "\\%", with: "%")
            var item = Item(sourceLine: number + 1, command: command, scheduled: schedule, user: user)
            do {
                guard !command.isEmpty else { throw CronSchedule.Problem(L("Befehl fehlt.", "Missing command.")) }
                if rawCommand.replacingOccurrences(of: "\\%", with: "").contains("%") {
                    throw CronSchedule.Problem(L("Standardeingabe über % zuerst in eine Datei auslagern.", "First move the standard input after % to a file."))
                }
                if schedule.lowercased() == "@reboot" { item.job["RunAtLoad"] = true }
                else {
                    let records = try CronSchedule.expand(schedule, extended: false)
                    if records.count == 1 { item.job["StartCalendarInterval"] = records[0] }
                    else { item.job["StartCalendarInterval"] = records }
                }
                if system { item.job["UserName"] = user }
                while existing.contains("local.crontab.\(index)") { index += 1 }
                item.label = "local.crontab.\(index)"
                item.job["Label"] = item.title
                index += 1
                if let direct = directCommand(command) { item.job.merge(direct) { _, rhs in rhs } }
                else { item.shellRequired = true }
                item.variables = variables
                item.included = Set(variables.keys)
            } catch { item.failure = error }
            items.append(item)
        }
        return items
    }

    private static func quote(_ word: String) -> String {
        if safeWord(word) { return word }
        return "'" + word.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    static func exportItem(_ job: Job) -> Item {
        let label = job["Label"] as? String
        let user = job["UserName"] as? String ?? NSUserName()
        var item = Item(label: label, command: "", scheduled: "", user: user)
        let rows = CronSchedule.records(in: job)
        let reboot = job["RunAtLoad"] as? Bool == true
        var intervals = CronSchedule.compact(rows)
        if reboot { intervals.append("@reboot") }
        guard !intervals.isEmpty else {
            item.failure = CronSchedule.Problem(L("Kein Kalendertermin oder Start beim Laden.", "No calendar events or Run at Load setting."))
            return item
        }
        guard rows.allSatisfy({ row in
            row.allSatisfy { key, value in
                guard let i = CronSchedule.keys.firstIndex(of: key) else { return false }
                return CronSchedule.limits[i].contains(value)
            }
        }) else {
            item.failure = CronSchedule.Problem(L("Ungültiger Kalendertermin.", "Invalid calendar event."))
            return item
        }

        var args = job["ProgramArguments"] as? [String] ?? []
        if let executable = job["Program"] as? String {
            if args.isEmpty { args.append(executable) }
            else { args[0] = executable }
        }
        guard let executable = args.first, !executable.isEmpty else {
            item.failure = CronSchedule.Problem(L("Programm fehlt.", "Missing program."))
            return item
        }
        let variables = job["EnvironmentVariables"] as? [String: String] ?? [:]
        if !variables.isEmpty {
            args = ["/usr/bin/env"] + variables.keys.sorted().map { "\($0)=\(variables[$0] ?? "")" } + args
        }

        var command = args.map(quote).joined(separator: " ")
        if let dir = job["WorkingDirectory"] as? String, !dir.isEmpty {
            command = "cd \(quote(dir)) && " + command
        }
        if let input = job["StandardInPath"] as? String { command += " < \(quote(input))" }
        let output = job["StandardOutPath"] as? String
        if let output { command += " >> \(quote(output))" }
        if let err = job["StandardErrorPath"] as? String {
            command += output == err ? " 2>&1" : " 2>> \(quote(err))"
        }
        guard !command.contains(where: \.isNewline), !command.contains("\0") else {
            item.failure = CronSchedule.Problem(L("Befehl enthält einen Zeilenumbruch oder ein Nullzeichen.", "The command contains a line break or a null character."))
            return item
        }
        item.command = command.replacingOccurrences(of: "%", with: "\\%")
        item.scheduled = intervals.joined(separator: "\n")
        return item
    }

    static func contents(_ items: [Item]) -> String {
        items.map { item in
            let title = item.title.components(separatedBy: .newlines).joined(separator: " ")
            let lines = item.scheduled.split(separator: "\n").map { "\($0) \(item.command)" }
            return "# \(title)\n" + lines.joined(separator: "\n") + "\n"
        }.joined(separator: "\n")
    }
}

// Keep selection and search separate for import and export. Row edits refer to
// a parsed entry by identity, even when a filter or a new file changes the list.
struct CronSelection {
    private(set) var items: [CronFile.Item]
    private(set) var marked = Set<UUID>()
    var query = ""
    var checkedOnly = false

    init(_ items: [CronFile.Item] = []) {
        self.items = items
    }

    static func forExport(_ jobs: [Fields]) -> Self {
        Self(jobs.map(CronFile.exportItem).sorted { lhs, rhs in
            if (lhs.failure == nil) != (rhs.failure == nil) { return lhs.failure == nil }
            return lhs.title.localizedStandardCompare(rhs.title) == .orderedAscending
        })
    }

    var selected: [CronFile.Item] {
        items.filter { marked.contains($0.id) && $0.failure == nil }
    }

    var visible: [CronFile.Item] {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !term.isEmpty || checkedOnly else { return items }
        return items.filter { item in
            (!checkedOnly || marked.contains(item.id)) &&
                (term.isEmpty || [item.title, item.user, item.command, item.scheduled].contains {
                    $0.localizedStandardContains(term)
                })
        }
    }

    mutating func setMarked(_ value: Bool, id: UUID) {
        guard let item = items.first(where: { $0.id == id }), item.failure == nil else { return }
        if value { marked.insert(id) }
        else { marked.remove(id) }
        if marked.isEmpty { checkedOnly = false }
    }

    mutating func selectVisible() {
        marked.formUnion(visible.filter { $0.failure == nil }.map(\.id))
    }

    mutating func clearSelection() {
        marked.removeAll()
        checkedOnly = false
    }

    mutating func update(_ id: UUID, _ change: (inout CronFile.Item) -> Void) {
        guard let index = items.firstIndex(where: { $0.id == id }) else { return }
        change(&items[index])
    }
}

extension CronFile {
    struct Export: Identifiable {
        let id: String
        let filename: String
        let text: String
    }

    // Preview and file output must use the same grouping, order and contents.
    static func exports(for selected: [Item]) -> [Export] {
        let groups = Dictionary(grouping: selected, by: \.user)
        let separators = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "_.-")).inverted
        return groups.keys.sorted().map { user in
            let name = "crontab_" + user.components(separatedBy: separators).joined(separator: "_")
            return Export(id: user, filename: name, text: contents(groups[user] ?? []))
        }
    }

    static func write(_ files: [Export], to destination: URL) throws {
        if files.count == 1, let file = files.first {
            try Data(file.text.utf8).write(to: destination, options: .atomic)
            return
        }
        guard Set(files.map { $0.filename.lowercased() }).count == files.count else {
            throw CronSchedule.Problem(L("Die Dateinamen sind mehrdeutig. Bitte einzeln exportieren.", "The file names conflict. Export each file separately."))
        }
        let targets = files.map { destination.appendingPathComponent($0.filename) }
        if let taken = targets.first(where: { FileManager.default.fileExists(atPath: $0.path) }) {
            throw CronSchedule.Problem(L("„\(taken.lastPathComponent)“ existiert bereits. Bitte einen anderen Ordner wählen.", "“\(taken.lastPathComponent)” already exists. Choose another folder."))
        }
        for (file, url) in zip(files, targets) {
            try Data(file.text.utf8).write(to: url, options: .withoutOverwriting)
        }
    }
}
