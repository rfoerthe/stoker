import Foundation

/// A global agent or daemon may live inside its owner's app bundle. The
/// location of the definition, rather than its launch status, determines access.
enum DefinitionProtection: Equatable {
    case application(String)
    case system
    case server
    case unassignedHomebrew
    case invalidHomebrew

    static func at(_ url: URL) -> Self? {
        let file = url.standardizedFileURL
        let resolved = file.resolvingSymlinksInPath()
        for path in [file.path, resolved.path] {
            if path.hasPrefix("/System/") { return .system }
            if let range = path.range(of: ".app/Contents/Library/", options: [.backwards, .caseInsensitive]) {
                let name = (String(path[..<range.lowerBound]) as NSString).lastPathComponent
                return .application(name)
            }
        }
        return nil
    }

    var title: String {
        switch self {
        case .application(let name): return L("Schreibgeschützt · Teil der App „\(name)“", "Read-only · Part of “\(name)”")
        case .system: return L("Schreibgeschützt · macOS-Systemdienst", "Read-only · macOS System Service")
        case .server: return L("Schreibgeschützt · Teil der Server-App", "Read-only · Part of the Server app")
        case .unassignedHomebrew, .invalidHomebrew: return L("Schreibgeschützt · Homebrew", "Read-only · Homebrew")
        }
    }

    var reason: String {
        switch self {
        case .application, .server:
            return L("Änderungen im App-Paket könnten die Signatur der App ungültig machen. Prüfe für den Originaldienst die Einstellungen der App.", "Changes inside the app bundle could invalidate its signature. Check the app’s settings to configure the original service.")
        case .system:
            return L("Diese Dienstdatei gehört zu macOS. Stoker schützt das Original auch bei einer Administratorfreigabe.", "This service file belongs to macOS. Stoker protects the original even with administrator approval.")
        case .unassignedHomebrew:
            return L("Stoker kann diese Datei keinem Homebrew-Dienst eindeutig zuordnen.", "Stoker can’t determine which Homebrew service owns this file.")
        case .invalidHomebrew:
            return L("Stoker kann die persönliche Homebrew-Definition nicht lesen oder überprüfen.", "Stoker can’t read or verify your personal Homebrew definition.")
        }
    }

    func guidance(canCopy: Bool) -> String {
        canCopy
            ? L("Mit „Kopie anlegen“ kannst du eine unabhängige Vorlage bearbeiten.", "Choose “Create Copy” to edit a separate template.")
            : L("Prüfe die Datei im Finder und aktualisiere danach die Liste.", "Check the file in Finder, then refresh the list.")
    }
}
