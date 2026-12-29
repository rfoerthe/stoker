import SwiftUI

struct ScheduleEditor: View {
    @Binding var plist: Fields
    @Environment(\.dismiss) private var dismiss
    @State private var draft: ScheduleDraft
    @State private var showCron = false
    @State private var expression = ""
    @State private var cronError: Error?
    @State private var removeAll = false
    @State private var listHeight: CGFloat = 48
    @State private var reveal: UUID?

    init(plist: Binding<Fields>) {
        _plist = plist
        _draft = State(initialValue: ScheduleDraft(plist: plist.wrappedValue))
    }

    private var hasExpression: Bool {
        !expression.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private func appendCron() {
        guard hasExpression else { return }
        do {
            let count = try draft.addCron(expression)
            if count > 0 { reveal = draft.rules[draft.rules.count - count].id }
            expression = ""
            cronError = count == 0 ? CronSchedule.Problem(L("Diese Termine sind bereits vorhanden.", "These events are already in the schedule.")) : nil
        } catch { cronError = error }
    }

    private func apply() {
        guard !hasExpression, let updated = draft.applying(to: plist) else { return }
        plist = updated
        dismiss()
    }

    private var interval: some View {
        VStack(spacing: 12) {
            HStack(spacing: 10) {
                Image(systemName: "timer").foregroundStyle(Color.active).font(.title3)
                VStack(alignment: .leading, spacing: 3) {
                    Text(L("Festes Intervall", "Fixed Interval")).font(.headline)
                    Text(L("Der Zeitabstand gilt unabhängig von den Kalenderterminen.", "The interval applies independently of calendar events."))
                        .font(.callout).foregroundStyle(.secondary)
                }
                Spacer()
                Toggle(L("Festes Intervall", "Fixed Interval"), isOn: $draft.hasInterval).labelsHidden().toggleStyle(.switch)
            }
            if draft.hasInterval {
                Divider()
                HStack(spacing: 8) {
                    Text(L("Zeitabstand", "Interval"))
                    Spacer()
                    TextField(L("Anzahl", "Amount"), text: $draft.interval)
                        .accessibilityLabel(L("Zeitabstand", "Interval"))
                        .textFieldStyle(.roundedBorder)
                        .monospacedDigit().multilineTextAlignment(.trailing)
                        .frame(width: 110)
                    Stepper(L("Zeitabstand ändern", "Change interval"), value: Binding(get: {
                        min(max(Int(draft.interval) ?? 1, 1), Int(UInt32.max) / draft.unit)
                    }, set: { draft.interval = String($0) }), in: 1...(Int(UInt32.max) / draft.unit))
                    .labelsHidden()
                    Picker(L("Einheit", "Unit"), selection: $draft.unit) {
                        Text(draft.interval == "1" ? L("Sekunde", "second") : L("Sekunden", "seconds")).tag(1)
                        Text(draft.interval == "1" ? L("Minute", "minute") : L("Minuten", "minutes")).tag(60)
                        Text(draft.interval == "1" ? L("Stunde", "hour") : L("Stunden", "hours")).tag(3600)
                    }.labelsHidden().frame(width: 120)
                }
            }
        }
        .padding(14)
        .background(Color.paper, in: RoundedRectangle(cornerRadius: 10))
    }

    private var appointments: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Image(systemName: "calendar").foregroundStyle(Color.active).font(.title3)
                Text(L("Kalendertermine", "Calendar Events")).font(.headline)
                Text("\(draft.rules.count)").monospacedDigit().foregroundStyle(.secondary).font(.callout)
                    .padding(.horizontal, 7).padding(.vertical, 2).background(Color.canvas, in: Capsule())
                Spacer()
                if draft.rules.count > 1 {
                    Button(L("Alle entfernen", "Remove All"), role: .destructive) { removeAll = true }
                        .confirmationDialog(L("Alle Kalendertermine entfernen?", "Remove all calendar events?"), isPresented: $removeAll) {
                            Button(L("Alle entfernen", "Remove All"), role: .destructive) { draft.rules.removeAll() }
                            Button(L("Abbrechen", "Cancel"), role: .cancel) {}
                        } message: { Text(L("Das feste Intervall bleibt unverändert.", "The fixed interval will stay the same.")) }
                }
                Button {
                    guard draft.rules.count < CronSchedule.maximum else { return }
                    let rule = ScheduleRule(["Hour": 9, "Minute": 0])
                    draft.rules.insert(rule, at: 0)
                    reveal = rule.id
                } label: {
                    Label(L("Termin hinzufügen", "Add Event"), systemImage: "plus")
                }
                .disabled(draft.rules.count >= CronSchedule.maximum)
            }.padding(.vertical, 12)
            if !draft.rules.isEmpty {
                Divider()
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(spacing: 0) {
                            ForEach($draft.rules) { $rule in
                                let id = rule.id
                                ScheduleRuleRow(rule: $rule) {
                                    draft.rules.removeAll { $0.id == id }
                                }
                                .padding(.vertical, 11)
                                .overlay(alignment: .bottom) {
                                    if id != draft.rules.last?.id { Divider() }
                                }
                                .id(id)
                            }
                        }
                        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height in
                            if height > 0 { listHeight = ceil(height) }
                        }
                    }
                    .scrollBounceBehavior(.basedOnSize)
                    .onChange(of: reveal) { _, id in
                        if let id { proxy.scrollTo(id, anchor: .top) }
                    }
                }
                // Leave the interval, Cron field and actions accessible even with thousands of rules.
                .frame(height: min(listHeight, showCron ? 105 : draft.hasInterval ? 144 : 192))
            }
        }
        .padding(.horizontal, 14)
        .background(Color.paper, in: RoundedRectangle(cornerRadius: 10))
    }

    private var cron: some View {
        DisclosureGroup(isExpanded: $showCron) {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    TextField("0 9 * * 1-5", text: Binding(get: { expression }, set: {
                        expression = $0
                        cronError = nil
                    }))
                        .textFieldStyle(.roundedBorder)
                        .font(.body.monospaced())
                        .autocorrectionDisabled()
                        .accessibilityLabel(L("Cron-Ausdruck", "Cron expression"))
                        .onSubmit(appendCron)
                    Button(L("Hinzufügen", "Add"), action: appendCron).disabled(!hasExpression)
                }
                if let message = cronError?.localizedDescription {
                    Label(message, systemImage: "exclamationmark.triangle")
                        .foregroundStyle(.secondary).font(.callout).lineLimit(2).help(message)
                } else {
                    Text(L("Das Beispiel steht für Montag bis Freitag um 09:00 Uhr. Ein Sternchen (*) steht für alle Werte.", "This example runs Monday through Friday at 9:00 AM. An asterisk (*) matches all values."))
                        .font(.callout).foregroundStyle(.secondary)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            .padding(.top, 8)
        } label: {
            Text(L("Cron-Ausdruck hinzufügen", "Add Cron Expression")).font(.headline)
        }
        .padding(14)
        .background(Color.paper, in: RoundedRectangle(cornerRadius: 10))
    }

    var body: some View {
        let issue = draft.issue
        let pending = hasExpression ? L("Füge den Cron-Ausdruck hinzu oder leere das Feld.", "Add the cron expression or clear the field.") : nil
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Image(systemName: "calendar.badge.clock").font(.title2)
                    .foregroundStyle(Color.active).frame(width: 38, height: 38)
                    .background(Color.focus, in: RoundedRectangle(cornerRadius: 10))
                VStack(alignment: .leading, spacing: 3) {
                    Text(L("Zeitplan", "Schedule")).font(.title2.bold()).accessibilityAddTraits(.isHeader)
                    if let label = plist["Label"] as? String {
                        Text(verbatim: label).font(.callout).foregroundStyle(.secondary)
                            .lineLimit(1).truncationMode(.middle).help(label)
                    }
                }
                Spacer()
            }.padding(.horizontal, 22).padding(.vertical, 16)
            Divider()
            VStack(alignment: .leading, spacing: 14) {
                interval
                appointments
                cron
            }
            .padding(20)
            .background(Color.canvas)
            Divider()
            HStack(spacing: 10) {
                if let hint = issue ?? pending ?? draft.note(throttle: plist["ThrottleInterval"] as? Int ?? 10) {
                    Label {
                        Text(hint).font(.callout)
                    } icon: {
                        Image(systemName: issue == nil ? "info.circle" : "exclamationmark.triangle")
                            .foregroundStyle(issue == nil ? Color.active : Color.red)
                    }
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer()
                Button(L("Abbrechen", "Cancel"), role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button(L("Übernehmen", "Apply"), action: apply)
                    .keyboardShortcut(.defaultAction)
                    .buttonStyle(.borderedProminent)
                    .disabled(issue != nil || hasExpression)
            }
            .padding(.horizontal, 20).padding(.vertical, 15)
        }
        .frame(width: 598)
        .background(Color.paper)
    }
}

private struct ScheduleRuleRow: View {
    @Binding var rule: ScheduleRule
    let remove: () -> Void

    private static var months: [String] {
        AppLanguage.isEnglish
            ? ["January", "February", "March", "April", "May", "June", "July", "August", "September", "October", "November", "December"]
            : ["Januar", "Februar", "März", "April", "Mai", "Juni", "Juli", "August", "September", "Oktober", "November", "Dezember"]
    }

    private static var weekdays: [String] {
        AppLanguage.isEnglish
            ? ["Sunday", "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday"]
            : ["Sonntag", "Montag", "Dienstag", "Mittwoch", "Donnerstag", "Freitag", "Samstag"]
    }

    private func title(_ key: String, _ value: Int) -> String {
        switch key {
        case "Month" where (1...12).contains(value): return Self.months[value - 1]
        case "Weekday" where (0...7).contains(value): return Self.weekdays[value % 7]
        case "Day": return L("\(value).", "\(value)")
        default: return String(format: "%02d", value)
        }
    }

    private func picker(_ index: Int, wildcard: Bool = false) -> some View {
        let key = CronSchedule.keys[index]
        let current = rule.record[key]
        let range = CronSchedule.limits[index]
        let values = key == "Weekday" ? [1, 2, 3, 4, 5, 6, current == 7 ? 7 : 0] : Array(range)
        return Picker(CronSchedule.names[index], selection: $rule.record[key]) {
            if wildcard { Text(L("Alle", "All")).tag(Int?.none) }
            if let current, !range.contains(current) { Text("\(current)").tag(Optional(current)) }
            ForEach(values, id: \.self) { value in
                Text(verbatim: title(key, value)).tag(Optional(value))
            }
        }
        .labelsHidden()
    }

    @ViewBuilder private var options: some View {
        switch rule.frequency {
        case .everyMinute: EmptyView()
        case .hourly:
            Text(L("zur Minute", "at minute")).foregroundStyle(.secondary)
            picker(0).frame(width: 72)
        case .weekly: picker(4).frame(width: 135, alignment: .leading)
        case .monthly: picker(2).frame(width: 80)
        case .yearly:
            picker(2).frame(width: 68)
            picker(3).frame(width: 112)
        case .daily, .custom: EmptyView()
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Picker(L("Wiederholung", "Repeat"), selection: Binding(get: { rule.frequency }, set: { rule.select($0) })) {
                    ForEach(ScheduleRule.Frequency.allCases, id: \.self) { Text($0.title).tag($0) }
                }.labelsHidden().frame(width: 158)
                options
                Spacer(minLength: 0)
                if [.daily, .weekly, .monthly, .yearly].contains(rule.frequency) {
                    Text(L("um", "at")).foregroundStyle(.secondary)
                    DatePicker(L("Uhrzeit", "Time"), selection: $rule.time, displayedComponents: .hourAndMinute)
                        .labelsHidden().datePickerStyle(.stepperField)
                        .environment(\.timeZone, .gmt)
                }
                Button(role: .destructive, action: remove) {
                    Image(systemName: "minus.circle")
                }.buttonStyle(.borderless).help(L("Termin entfernen", "Remove event")).accessibilityLabel(L("Termin entfernen", "Remove event"))
            }
            if rule.frequency == .custom {
                HStack(spacing: 7) {
                    ForEach(CronSchedule.keys.indices, id: \.self) { index in
                        VStack(alignment: .leading, spacing: 3) {
                            Text(CronSchedule.names[index]).font(.caption).foregroundStyle(.secondary)
                            picker(index, wildcard: true)
                        }
                        .frame(width: index < 3 ? 78 : nil, alignment: .leading)
                        .frame(maxWidth: index < 3 ? nil : .infinity, alignment: .leading)
                    }
                }
            }
        }
    }
}
