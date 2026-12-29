import SwiftUI

enum ActivationStatus: String {
    case allowed = "Laden erlaubt"
    case blocked = "Laden gesperrt"
    case unknown = "Status unbekannt"
    case draft = "Noch nicht gesichert"
    case template = "Vorlage"

    var title: String {
        switch self {
        case .allowed: return L(rawValue, "Load Allowed")
        case .blocked: return L(rawValue, "Loading Blocked")
        case .unknown: return L(rawValue, "Status Unknown")
        case .draft: return L(rawValue, "Not Yet Saved")
        case .template: return L(rawValue, "Template")
        }
    }

    var color: Color {
        switch self {
        case .allowed: return .mintGreen
        case .blocked: return .orange
        default: return .muted
        }
    }

    var symbol: String {
        switch self {
        case .allowed: return "checkmark.circle.fill"
        case .blocked: return "lock.fill"
        case .unknown: return "questionmark.circle"
        case .draft: return "pencil"
        case .template: return "doc.on.doc"
        }
    }
}

@MainActor extension Desk {
    // The badge always describes the saved service. A draft can only preview a change.
    func activationStatus(for job: Service) -> ActivationStatus {
        if job.domain == .templates { return .template }
        if temporary { return .draft }
        guard job.statusKnown, job.overrideKnown, job.error == nil else { return .unknown }
        return job.enabled ? .allowed : .blocked
    }

    func fileActivation(for job: Service) -> Binding<Bool> {
        let fields = editable
        return Binding(get: {
            !(fields.wrappedValue["Disabled"] as? Bool ?? false)
        }, set: { enabled in
            guard !self.busy, self.choice == job.id, !job.readOnly else { return }
            if enabled && job.plist["Disabled"] == nil {
                fields.wrappedValue.removeValue(forKey: "Disabled")
            } else {
                fields.wrappedValue["Disabled"] = !enabled
            }
        })
    }
}

// A SwiftUI segmented Picker ignores disabled individual choices on macOS.
// Keep the verified selection visible while the user confirms a new policy.
private struct SystemPolicyPicker: NSViewRepresentable {
    let current: SystemPolicy
    let request: (SystemPolicy) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSSegmentedControl {
        let control = NSSegmentedControl(labels: SystemPolicy.allCases.map(\.title),
                                         trackingMode: .selectOne, target: context.coordinator,
                                         action: #selector(Coordinator.selectPolicy(_:)))
        control.controlSize = .small
        control.setAccessibilityIdentifier("systemActivation")
        control.setContentHuggingPriority(.defaultLow, for: .horizontal)
        control.setContentCompressionResistancePriority(.required, for: .horizontal)
        return control
    }

    func updateNSView(_ control: NSSegmentedControl, context: Context) {
        context.coordinator.picker = self
        control.isEnabled = context.environment.isEnabled
        control.setAccessibilityLabel(L("macOS-Systemvorgabe", "macOS Override"))
        for (index, policy) in SystemPolicy.allCases.enumerated() {
            if control.label(forSegment: index) != policy.title {
                control.setLabel(policy.title, forSegment: index)
            }
            if policy == current { control.selectedSegment = index }
            if policy == .inherited {
                control.setEnabled(current == .inherited, forSegment: index)
                control.setToolTip(current == .inherited
                    ? L("Die gespeicherte Dienstdatei entscheidet.", "Follows the saved service file.")
                    : L("Stoker kann eine bestehende macOS-Vorgabe ändern, aber nicht entfernen.", "Stoker can change a macOS override but cannot remove it."),
                    forSegment: index)
            }
        }
    }

    @MainActor final class Coordinator: NSObject {
        var picker: SystemPolicyPicker
        init(_ picker: SystemPolicyPicker) { self.picker = picker }

        @objc func selectPolicy(_ sender: NSSegmentedControl) {
            let index = sender.selectedSegment
            let policies = SystemPolicy.allCases
            sender.selectedSegment = policies.firstIndex(of: picker.current) ?? -1
            guard policies.indices.contains(index), sender.isEnabled, sender.isEnabled(forSegment: index),
                  policies[index] != picker.current else { return }
            let request = picker.request
            DispatchQueue.main.async { request(policies[index]) }
        }
    }
}

struct ActivationPanel: View {
    @ObservedObject var desk: Desk
    let job: Service
    let requestSystemChange: (ServiceAction) -> Void

    private var fileCaption: String {
        if job.readOnly { return L("Schreibgeschützt", "Read-only") }
        if desk.temporary || desk.pendingService(job).disabledInFile != job.disabledInFile {
            return ActivationStatus.draft.title
        }
        return L("Mit „Sichern“ übernehmen", "Choose “Save” to apply")
    }

    private func systemCaption(_ policy: SystemPolicy) -> String {
        if desk.dirty { return L("Zuerst sichern oder verwerfen", "Save or discard changes first") }
        return policy == .inherited ? L("Die gespeicherte Dienstdatei entscheidet.", "Follows the saved service file.") : L("Hat Vorrang vor der Datei · nicht löschbar", "Overrides the file · cannot be removed")
    }

    private var fileControl: some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 5) {
                    Text(L("Dienstdatei", "Service File")).fontWeight(.medium)
                    if desk.draft["Disabled"] != nil && !job.readOnly {
                        Button { desk.editable.wrappedValue.removeValue(forKey: "Disabled") } label: {
                            Image(systemName: "arrow.counterclockwise").font(.caption)
                        }
                        .buttonStyle(.borderless)
                        .help(L("Schlüssel „Disabled“ entfernen und den Standardwert verwenden", "Remove the “Disabled” key and use the default setting"))
                        .accessibilityLabel(L("Dateivorgabe zurücksetzen", "Reset File Setting"))
                    }
                }
                Text(fileCaption).font(.caption).foregroundStyle(Color.muted)
            }
            Spacer(minLength: 0)
            Toggle(L("Dienstdatei", "Service File"), isOn: desk.fileActivation(for: job))
                .labelsHidden().accessibilityIdentifier("fileActivation")
                .help(job.protection?.reason ?? L("Legt beim Sichern fest, ob die Dienstdatei das Laden erlaubt.", "Sets whether the service file allows loading when you save it."))
        }
        .disabled(job.readOnly || desk.busy)
    }

    private var systemControl: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(L("macOS-Systemvorgabe", "macOS Override")).fontWeight(.medium)
            if !desk.temporary, let current = job.systemPolicy {
                SystemPolicyPicker(current: current) { policy in
                    guard let action = desk.systemActivationAction(for: job, choosing: policy) else { return }
                    requestSystemChange(action)
                }
                .disabled(!SystemPolicy.allCases.contains { desk.systemActivationAction(for: job, choosing: $0) != nil })
                .help(job.protection?.reason ?? L("Eine feste Vorgabe hat Vorrang vor der Dienstdatei. Du kannst sie ändern, aber in Stoker nicht entfernen.", "A macOS override takes precedence over the service file. You can change it in Stoker but cannot remove it."))
                Text(systemCaption(current)).font(.caption).foregroundStyle(Color.muted)
            } else {
                Text(desk.temporary ? L("Erst nach dem Sichern verfügbar", "Available after saving") : L("Nicht verfügbar", "Unavailable"))
                    .font(.caption).foregroundStyle(Color.muted)
            }
        }
    }

    var body: some View {
        let status = desk.activationStatus(for: job)
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "power").foregroundStyle(Color.active).accessibilityHidden(true)
                Text(L("Aktivierung", "Activation")).font(.headline).accessibilityAddTraits(.isHeader)
                Spacer()
                Label(status.title, systemImage: status.symbol)
                    .font(.system(size: 12, weight: .semibold)).foregroundStyle(status.color)
                    .padding(.horizontal, 9).frame(height: 23)
                    .background(status.color.opacity(0.11), in: Capsule())
                    .accessibilityIdentifier("effectiveActivation")
            }
            HStack(spacing: 16) {
                fileControl.frame(maxWidth: .infinity)
                if job.domain != .templates {
                    Color.rule.frame(width: 1, height: 48)
                    systemControl.frame(minWidth: 258, maxWidth: .infinity, alignment: .leading)
                }
            }
            .toggleStyle(.switch).controlSize(.small).font(.body)
            if let hint = desk.statusHint(for: job) {
                let warning = desk.pendingService(job).activationConflict || job.backgroundDisabled == true
                Label {
                    Text(hint).fixedSize(horizontal: false, vertical: true)
                } icon: {
                    Image(systemName: warning ? "exclamationmark.triangle.fill" : "info.circle")
                        .foregroundStyle(warning ? Color.orange : Color.active)
                }
                .font(.callout)
            }
        }
        .foregroundStyle(Color.ink)
        .padding(.vertical, 12).padding(.horizontal, 21)
        .background(Color.paper)
    }
}
