import Foundation

enum SystemPolicy: String, CaseIterable {
    case inherited = "Keine Vorgabe"
    case enabled = "Aktiviert"
    case disabled = "Deaktiviert"

    var title: String {
        switch self {
        case .inherited: return L(rawValue, "No Override")
        case .enabled: return L(rawValue, "Enabled")
        case .disabled: return L(rawValue, "Disabled")
        }
    }

    // launchctl can set a fixed policy, but cannot clear one service's entry.
    var action: ServiceAction? {
        switch self {
        case .inherited: return nil
        case .enabled: return .enable
        case .disabled: return .disable
        }
    }
}

extension Service {
    var disabledInFile: Bool { plist["Disabled"] as? Bool ?? false }
    var pauseAction: ServiceAction { paused ? .resume : .pause }

    // Unknown data is distinct from a successful lookup with no stored entry.
    var systemPolicy: SystemPolicy? {
        guard domain != .templates, error == nil, statusKnown, overrideKnown else { return nil }
        guard let overrideDisabled else { return .inherited }
        return overrideDisabled ? .disabled : .enabled
    }

    func matchesStatus(of previous: Service) -> Bool {
        id == previous.id && url == previous.url && label == previous.label && domain == previous.domain &&
            runtimeTarget == previous.runtimeTarget && statusKnown == previous.statusKnown &&
            loaded == previous.loaded && pid == previous.pid && paused == previous.paused &&
            overrideKnown == previous.overrideKnown && overrideDisabled == previous.overrideDisabled &&
            backgroundDisabled == previous.backgroundDisabled &&
            disabledInFile == previous.disabledInFile
    }

    // Activation is a policy for loading. A disabled job can still be loaded,
    // so stopping and unloading it must stay available.
    var loadRestriction: String? {
        if !statusKnown { return L("Status unbekannt. Bitte aktualisiere die Dienstliste.", "Unknown status. Refresh the service list.") }
        if backgroundDisabled == true {
            return L("macOS blockiert das Laden. Prüfe die Hintergrundobjekte in den Systemeinstellungen.", "macOS is blocking this service from loading. Check Background Items in System Settings.")
        }
        if !overrideKnown { return L("Die macOS-Systemvorgabe ist unbekannt. Bitte aktualisiere die Dienstliste.", "The macOS override is unknown. Refresh the service list.") }
        if overrideDisabled == true {
            return L("Wähle im Editor unter „macOS-Systemvorgabe“ die Option „Aktiviert“, um das Laden zu erlauben.", "In the editor, choose “Enabled” under “macOS Override” to allow loading.")
        }
        if !enabled { return L("Schalte im Editor unter „Aktivierung“ den Schalter „Dienstdatei“ ein und sichere die Änderung.", "In the editor, turn on “Service File” under “Activation” and save the change.") }
        return nil
    }

    var saveRestriction: String? {
        // Never suggest reloading when the user turned the file switch off,
        // even if an explicit macOS override would allow loading.
        if disabledInFile && statusKnown && overrideKnown && backgroundDisabled != true && overrideDisabled != true {
            return overrideDisabled == false
                ? L("Die Dienstdatei sperrt das Laden. Die macOS-Systemvorgabe erlaubt es weiterhin.", "The service file blocks loading. The macOS override still allows it.")
                : L("Die Dienstdatei sperrt das Laden. Stoker lädt den Dienst beim Sichern nicht.", "The service file blocks loading. Stoker won’t load the service when you save it.")
        }
        return loadRestriction
    }

    func restriction(for action: ServiceAction) -> String? {
        guard Services.canManage(self) else { return L("Dieser Dienst kann nicht gesteuert werden.", "This service cannot be controlled.") }
        guard statusKnown else { return loadRestriction }
        switch action {
        case .load:
            return loaded ? L("Der Dienst ist bereits geladen.", "The service is already loaded.") : loadRestriction
        case .unload:
            return loaded ? nil : L("Der Dienst ist nicht geladen.", "The service isn’t loaded.")
        case .reload:
            return loaded ? loadRestriction : L("Der Dienst ist nicht geladen.", "The service isn’t loaded.")
        case .start:
            return hasRunningProcess ? L("Der Prozess läuft bereits.", "The process is already running.") : loadRestriction
        case .restart:
            return hasRunningProcess ? loadRestriction : L("Es läuft kein Prozess zum Neustarten.", "There is no running process to restart.")
        case .pause where paused:
            return L("Der Prozess ist bereits pausiert.", "The process is already paused.")
        case .resume where !paused:
            return L("Der Prozess ist nicht pausiert.", "The process isn’t paused.")
        case .pause, .resume, .stop:
            return hasRunningProcess ? nil : L("Es läuft kein Prozess.", "No process is running.")
        case .enable, .disable:
            guard overrideKnown else { return loadRestriction }
            return overrideDisabled == (action == .disable) ? L("Diese Systemvorgabe ist bereits gesetzt.", "This macOS override is already set.") : nil
        }
    }
}

@MainActor
extension Desk {
    func pendingService(_ job: Service) -> Service {
        guard dirty, choice == job.id else { return job }
        var pending = job
        pending.plist = draft
        return pending
    }

    func systemActivationAction(for job: Service, choosing policy: SystemPolicy) -> ServiceAction? {
        guard !temporary, tool == nil, let selected, selected.matchesStatus(of: job),
              let current = selected.systemPolicy, current != policy,
              let action = policy.action, canRun(action, on: selected) else { return nil }
        return action
    }

    func statusHint(for job: Service) -> String? {
        guard job.domain != .templates, !temporary, job.error == nil else { return nil }
        guard job.statusKnown, job.overrideKnown, job.backgroundDisabled != true else { return job.loadRestriction }
        let pending = pendingService(job)
        if pending.label != job.label { return L("Die Anzeige gilt für die bisherige Kennung.", "The status shown applies to the original label.") }
        if pending.disabledInFile != job.disabledInFile {
            if job.overrideDisabled != nil {
                return job.systemEnabled
                    ? L("Die macOS-Systemvorgabe erlaubt das Laden auch nach dem Sichern.", "The macOS override will still allow loading after you save.")
                    : L("Die macOS-Systemvorgabe sperrt das Laden auch nach dem Sichern.", "The macOS override will still block loading after you save.")
            }
            if !pending.disabledInFile { return L("Nach dem Sichern ist das Laden erlaubt.", "Saving will allow the service to load.") }
            return job.loaded
                ? L("Nach dem Sichern ist das Laden gesperrt. Mit „Nur sichern“ bleibt der Dienst vorerst geladen.", "Saving will block future loads. “Save Only” keeps the service loaded for now.")
                : L("Nach dem Sichern ist das Laden gesperrt.", "Saving will block future loads.")
        }
        if job.activationConflict {
            if job.systemEnabled { return L("Die Dienstdatei sperrt das Laden, aber macOS erlaubt es.", "The service file blocks loading, but macOS allows it.") }
            return L("Die Dienstdatei erlaubt das Laden, aber macOS sperrt es.", "The service file allows loading, but macOS blocks it.") +
                (job.loaded ? L(" Der Dienst bleibt bis zum Entladen verfügbar.", " The service remains available until you unload it.") : "")
        }
        if job.loaded && !job.enabled {
            return L("Der Dienst ist noch geladen. Mit „Entladen“ verhinderst du weitere Starts.", "The service is still loaded. Choose “Unload” to prevent it from starting again.")
        }
        return nil
    }

    func restriction(for action: ServiceAction, on job: Service) -> String? {
        if busy { return L("Bitte warte, bis die laufende Aktion abgeschlossen ist.", "Wait for the current action to finish.") }
        if choice == job.id {
            if temporary { return L("Sichere zuerst den neuen Dienst.", "Save the new service first.") }
            if dirty {
                switch action {
                case .start, .restart:
                    let pending = pendingService(job)
                    return pending.saveRestriction ?? pending.restriction(for: action)
                case .stop: break
                case .unload where job.homebrew == nil: break
                default: return L("Sichere zuerst die Änderungen oder verwirf sie.", "Save or discard your changes first.")
                }
            }
        }
        return job.restriction(for: action)
    }

    func canRun(_ action: ServiceAction, on job: Service? = nil) -> Bool {
        guard let target = job ?? selected else { return false }
        return restriction(for: action, on: target) == nil
    }

    func canTogglePause(for job: Service) -> Bool {
        guard tool == nil, let selected, selected.matchesStatus(of: job) else { return false }
        return canRun(job.pauseAction, on: selected)
    }

    func currentService(_ reference: Service) -> Service? {
        let current = reference.id == choice ? selected : jobs.first { $0.id == reference.id }
        return current?.label == reference.label ? current : nil
    }

    func groupTargets(_ action: ServiceAction, in group: [Service]) -> [Service] {
        group.compactMap(currentService).filter {
            // Starting a dirty job requires a separate save decision.
            !($0.id == choice && dirty && action == .start) && canRun(action, on: $0)
        }
    }
}
