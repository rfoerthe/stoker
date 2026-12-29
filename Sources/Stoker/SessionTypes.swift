import SwiftUI

struct SessionTypes {
    static let key = "LimitLoadToSessionType"

    enum Choice: String, CaseIterable {
        case aqua = "Aqua"
        case background = "Background"
        case loginWindow = "LoginWindow"

        var explanation: String {
            switch self {
            case .aqua: L("Nach der grafischen Anmeldung (Standard)", "After signing in to the desktop (default)")
            case .background: L("Auch ohne grafische Anmeldung", "Even when no desktop session is active")
            case .loginWindow: L("Während das Anmeldefenster sichtbar ist", "While the login window is visible")
            }
        }
    }

    private(set) var selected: Set<Choice>
    private(set) var additional: [String]

    init?(_ value: Any) {
        let names: [String]
        if let name = value as? String { names = [name] }
        else if let list = value as? [String] { names = list }
        else { return nil }
        selected = Set(names.compactMap(Choice.init(rawValue:)))
        // Existing definitions may include other names. Never discard them on a checkbox edit.
        additional = names.filter { Choice(rawValue: $0) == nil }
    }

    mutating func set(_ choice: Choice, enabled: Bool) {
        if enabled { selected.insert(choice) }
        else if selected.count > 1 { selected.remove(choice) }
    }

    mutating func removeAdditional(at index: Int) {
        guard additional.indices.contains(index) else { return }
        additional.remove(at: index)
    }

    var names: [String] {
        Choice.allCases.filter(selected.contains).map(\.rawValue) + additional
    }

    var propertyValue: Any? {
        let names = self.names
        if names.count == 1 { return names[0] }
        return names.isEmpty ? nil : names
    }
}

struct SessionTypePicker: View {
    @Binding var plist: Fields
    let daemon: Bool

    private var selection: SessionTypes? {
        plist[SessionTypes.key].flatMap(SessionTypes.init)
    }

    private func update(_ change: (inout SessionTypes) -> Void) {
        guard !daemon, var current = selection else { return }
        change(&current)
        plist[SessionTypes.key] = current.propertyValue
    }

    func binding(for choice: SessionTypes.Choice) -> Binding<Bool> {
        Binding(get: { selection?.selected.contains(choice) == true }, set: { enabled in
            update { $0.set(choice, enabled: enabled) }
        })
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if daemon {
                Label(L("Sitzungstypen gelten nur für Agenten. macOS ignoriert dieses Feld bei Daemons.", "Session types apply only to agents. macOS ignores this field for daemons."),
                      systemImage: "info.circle")
                    .font(.callout).foregroundStyle(Color.muted)
            }
            if let selection {
                if !daemon {
                    ForEach(SessionTypes.Choice.allCases, id: \.self) { choice in
                        let last = selection.selected == [choice]
                        HStack(alignment: .firstTextBaseline, spacing: 10) {
                            Toggle(choice.rawValue, isOn: binding(for: choice))
                                .toggleStyle(.checkbox)
                                .disabled(last)
                                .frame(width: 132, alignment: .leading)
                                .help(last ? L("Wähle zuerst einen weiteren Sitzungstyp oder entferne das Feld.", "Select another session type first or remove this field.") : choice.explanation)
                            Text(choice.explanation).font(.callout).foregroundStyle(Color.muted)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    if selection.selected.isEmpty {
                        Label(L("Wähle mindestens einen Sitzungstyp.", "Select at least one session type."), systemImage: "exclamationmark.triangle")
                            .font(.callout).foregroundStyle(.orange)
                    }
                }
                let existing = daemon ? selection.names : selection.additional
                if !existing.isEmpty {
                    Divider()
                    Text(daemon ? L("Gespeicherte Werte", "Saved Values") : L("Weitere Werte aus der Datei", "Other Values in the File"))
                        .font(.callout).foregroundStyle(Color.muted)
                    ForEach(existing.indices, id: \.self) { index in
                        let name = existing[index]
                        HStack {
                            Text(name.isEmpty ? L("Leerer Eintrag", "Empty entry") : name).textSelection(.enabled)
                            Spacer()
                            if !daemon {
                                Button {
                                    update { $0.removeAdditional(at: index) }
                                } label: { Image(systemName: "minus.circle") }
                                .buttonStyle(.borderless).foregroundStyle(.secondary)
                                .help(L("„\(name)“ entfernen", "Remove “\(name)”")).accessibilityLabel(L("„\(name)“ entfernen", "Remove “\(name)”"))
                            }
                        }
                    }
                }
            } else {
                Text(daemon
                     ? L("Den gespeicherten Wert findest du in der XML-Vorschau.", "The saved value is shown in the XML preview.")
                     : L("Das Feld hat ein unerwartetes Format. Entferne es mit dem Minuszeichen und füge „Sitzungstyp“ über die Schlüsselpalette neu hinzu.", "This field has an unexpected format. Use the minus button to remove it, then use Add Keys to add Session Type again."))
                    .font(.callout).foregroundStyle(Color.muted)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
