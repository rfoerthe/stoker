import Foundation

struct ScheduleRule: Identifiable {
    enum Frequency: String, CaseIterable {
        case everyMinute = "Jede Minute"
        case hourly = "Stündlich"
        case daily = "Täglich"
        case weekly = "Wöchentlich"
        case monthly = "Monatlich"
        case yearly = "Jährlich"
        case custom = "Benutzerdefiniert"

        var title: String {
            switch self {
            case .everyMinute: L(rawValue, "Every Minute")
            case .hourly: L(rawValue, "Hourly")
            case .daily: L(rawValue, "Daily")
            case .weekly: L(rawValue, "Weekly")
            case .monthly: L(rawValue, "Monthly")
            case .yearly: L(rawValue, "Yearly")
            case .custom: L(rawValue, "Custom")
            }
        }
    }

    let id = UUID()
    private(set) var frequency: Frequency
    var record: CronSchedule.Record

    init(_ record: CronSchedule.Record) {
        self.record = record
        switch record.keys.sorted() {
        case []: frequency = .everyMinute
        case ["Minute"]: frequency = .hourly
        case ["Hour", "Minute"]: frequency = .daily
        case ["Hour", "Minute", "Weekday"]: frequency = .weekly
        case ["Day", "Hour", "Minute"]: frequency = .monthly
        case ["Day", "Hour", "Minute", "Month"]: frequency = .yearly
        default: frequency = .custom
        }
        if invalidField != nil || record["Month"] == 0 { frequency = .custom }
    }

    mutating func select(_ newFrequency: Frequency) {
        guard frequency != newFrequency else { return }
        frequency = newFrequency
        guard frequency != .custom else { return }
        let old = record
        func valid(_ index: Int, fallback: Int) -> Int {
            guard let value = old[CronSchedule.keys[index]], CronSchedule.limits[index].contains(value) else {
                return fallback
            }
            return value
        }
        record = [:]
        guard frequency != .everyMinute else { return }
        record["Minute"] = valid(0, fallback: 0)
        guard frequency != .hourly else { return }
        record["Hour"] = valid(1, fallback: 9)
        if frequency == .weekly { record["Weekday"] = valid(4, fallback: 1) }
        if frequency == .monthly || frequency == .yearly { record["Day"] = valid(2, fallback: 1) }
        if frequency == .yearly { record["Month"] = valid(3, fallback: 1) }
    }

    // Only the two clock fields are stored. Use a fixed reference day in UTC
    // for the picker so changing time zones or DST never shifts the wall time.
    var time: Date {
        get {
            let hours = Double(record["Hour"] ?? 9)
            let minutes = Double(record["Minute"] ?? 0)
            return Date(timeIntervalSinceReferenceDate: hours * 3600 + minutes * 60)
        }
        set {
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = .gmt
            record["Hour"] = calendar.component(.hour, from: newValue)
            record["Minute"] = calendar.component(.minute, from: newValue)
        }
    }

    var invalidField: String? {
        for index in CronSchedule.keys.indices {
            let key = CronSchedule.keys[index]
            guard let value = record[key] else { continue }
            // Keep existing legacy Month = 0 intact until the user changes it.
            if key == "Month" && value == 0 { continue }
            if !CronSchedule.limits[index].contains(value) { return CronSchedule.names[index] }
        }
        return nil
    }
}

struct ScheduleDraft {
    var hasInterval: Bool
    var interval: String
    var unit: Int
    var rules: [ScheduleRule]

    init(plist: Fields) {
        hasInterval = plist["StartInterval"] != nil
        let seconds = plist["StartInterval"] as? Int ?? 3600
        unit = [3600, 60, 1].first { seconds.isMultiple(of: $0) } ?? 1
        interval = String(seconds / unit)
        rules = CronSchedule.records(in: plist).map(ScheduleRule.init)
    }

    var seconds: Int? {
        guard let value = Int(interval), value > 0, value <= Int(UInt32.max) / unit else { return nil }
        return value * unit
    }

    var issue: String? {
        if hasInterval && seconds == nil {
            return L("Gib eine ganze Zahl zwischen 1 und \(Int(UInt32.max) / unit) ein.", "Enter a whole number between 1 and \(Int(UInt32.max) / unit).")
        }
        for (index, rule) in rules.enumerated() {
            if let field = rule.invalidField {
                return L("Prüfe das Feld „\(field)“ im \(index + 1). Termin.", "Check the “\(field)” field in event \(index + 1).")
            }
            // A weekday can still match independently of the day of the month.
            if let month = rule.record["Month"], month > 0,
               let day = rule.record["Day"], rule.record["Weekday"] == nil,
               day > [31, 29, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31][month - 1] {
                return L("Im \(index + 1). Termin gibt es diesen Tag im gewählten Monat nicht.", "The selected month has no such day in event \(index + 1).")
            }
        }
        return nil
    }

    func note(throttle: Int) -> String? {
        if hasInterval, let seconds, seconds < throttle {
            return L("Der Mindestabstand von \(throttle) Sekunden ist länger als das Intervall.", "The minimum gap of \(throttle) seconds exceeds the interval.")
        }
        for rule in rules {
            let row = rule.record
            if row["Month"] == 0 { return L("Prüfe den alten Monatswert 0. Die Monate reichen von 1 bis 12.", "Check the legacy month value 0. Valid months range from 1 to 12.") }
            if row["Day"] != nil && row["Weekday"] != nil { return L("Der Termin gilt, wenn der Monatstag oder der Wochentag zutrifft.", "This event runs when either the day of the month or the weekday matches.") }
            if !row.isEmpty && row["Minute"] == nil { return L("Ohne feste Minute gilt die Regel für jede passende Minute.", "If no minute is specified, the rule applies to every matching minute.") }
        }
        return nil
    }

    @discardableResult
    mutating func addCron(_ expression: String) throws -> Int {
        let expanded = try CronSchedule.expand(expression)
        let existing = Set(rules.map(\.record))
        let extra = expanded.filter { !existing.contains($0) }
        guard rules.count + extra.count <= CronSchedule.maximum else {
            throw CronSchedule.Problem(L("Es sind höchstens 10.000 Termine möglich.", "You can add up to 10,000 events."))
        }
        rules.append(contentsOf: extra.map(ScheduleRule.init))
        return extra.count
    }

    func applying(to plist: Fields) -> Fields? {
        guard issue == nil else { return nil }
        var result = plist
        result["StartInterval"] = hasInterval ? seconds : nil
        switch rules.count {
        case 0: result.removeValue(forKey: "StartCalendarInterval")
        case 1: result["StartCalendarInterval"] = rules[0].record
        default: result["StartCalendarInterval"] = rules.map(\.record)
        }
        return result
    }
}
