import Darwin
import Foundation

/// Read-only check shared by the editor and the service inventory.
enum ProgramValidation {
    static func check(_ plist: Fields, daemon: Bool) -> Finding? {
        let configured = plist["Program"] as? String
        if configured == nil, let bundle = plist["BundleProgram"] as? String {
            return bundle.isEmpty || bundle.hasPrefix("/")
                ? Finding(L("Der Pfad im App-Paket muss relativ sein.", "The path inside the app bundle must be relative."), true) : nil
        }
        let arguments = plist["ProgramArguments"] as? [String]
        guard let program = configured ?? arguments?.first, !program.isEmpty else {
            return Finding(L("Gib ein Programm oder ein erstes Programmargument an.", "Specify a program or enter the executable as the first argument."), true)
        }
        if program.hasPrefix("~") && (configured != nil || plist["EnableGlobbing"] as? Bool != true) {
            return Finding(L("Verwende einen vollständigen Pfad anstelle von ~.", "Enter the full path instead of using ~."), true)
        }
        guard !program.utf8.contains(0) else { return Finding(L("Ungültiger Programmpfad.", "Invalid program path."), true) }

        let candidates: [String]
        if program.hasPrefix("/") {
            candidates = [program]
        } else if let folder = plist["WorkingDirectory"] as? String, folder.hasPrefix("/") {
            candidates = [URL(fileURLWithPath: folder, isDirectory: true).appendingPathComponent(program).path]
        } else if configured == nil && !program.contains("/") {
            let environment = plist["EnvironmentVariables"] as? [String: String]
            let search = environment?["PATH"] ?? "/usr/bin:/bin:/usr/sbin:/sbin"
            candidates = search.split(separator: ":").map { "\($0)/\(program)" }
        } else {
            return Finding(L("Ergänze einen absoluten Arbeitsordner für den relativen Programmpfad.", "Specify an absolute working directory for this relative program path."), true)
        }

        var failure: Finding?
        for path in candidates {
            guard !path.utf8.contains(0) else { continue }
            var file = stat()
            // Follow symlinks, just like launching a program would.
            guard stat(path, &file) == 0 else {
                if errno == EACCES || errno == EPERM {
                    failure = Finding(L("Stoker kann die Dateirechte dieses Programms nicht prüfen.", "Stoker can’t check the file permissions for this program."))
                }
                continue
            }
            guard (file.st_mode & S_IFMT) == S_IFREG else {
                failure = Finding(L("Der Programmpfad verweist auf keine reguläre Datei.", "The program path doesn’t point to a regular file."), true)
                continue
            }
            // An agent runs as the signed-in user. A daemon can run as another
            // account, so access() in the Stoker process is not decisive.
            let allowed = daemon ? daemonCanExecute(file, plist: plist)
                                 : FileManager.default.isExecutableFile(atPath: path)
            if allowed == true { return nil }
            failure = allowed == nil
                ? Finding(L("Die Ausführungsrechte für das Dienstkonto konnten nicht ermittelt werden.", "Stoker couldn’t determine whether the service account can run this program."))
                : Finding(L("Das Dienstkonto darf dieses Programm nicht ausführen.", "The service account doesn’t have permission to run this program."), true)
        }
        return failure ?? Finding(L("Das Programm wurde nicht gefunden.", "The program couldn’t be found."), true)
    }

    // Estimate the permissions of another account from the file's POSIX mode.
    // Never switch identity, invoke the program or request administrator rights.
    private static func daemonCanExecute(_ file: stat, plist: Fields) -> Bool? {
        let mode = file.st_mode
        guard mode & 0o111 != 0 else { return false }
        guard plist["UserName"] != nil else { return true }
        guard let name = plist["UserName"] as? String, !name.isEmpty, !name.utf8.contains(0) else { return nil }
        if name == "root" { return true }

        // The inventory and editor can resolve accounts concurrently.
        var user = passwd()
        var userResult: UnsafeMutablePointer<passwd>?
        var buffer = [CChar](repeating: 0, count: 16_384)
        guard getpwnam_r(name, &user, &buffer, buffer.count, &userResult) == 0,
              userResult != nil else { return nil }
        if user.pw_uid == 0 { return true }
        if user.pw_uid == file.st_uid { return mode & 0o100 != 0 }

        let groupAllowed = mode & 0o010 != 0
        let otherAllowed = mode & 0o001 != 0
        if groupAllowed == otherAllowed { return groupAllowed }
        var gid = user.pw_gid
        if let groupName = plist["GroupName"] as? String {
            guard !groupName.utf8.contains(0) else { return nil }
            var record = group()
            var groupResult: UnsafeMutablePointer<group>?
            guard getgrnam_r(groupName, &record, &buffer, buffer.count, &groupResult) == 0,
                  groupResult != nil else { return nil }
            gid = record.gr_gid
        }
        if gid == file.st_gid { return groupAllowed }
        if plist["InitGroups"] as? Bool == false { return otherAllowed }

        var count: Int32 = 32
        var groups = [Int32](repeating: 0, count: Int(count))
        if getgrouplist(name, Int32(bitPattern: gid), &groups, &count) < 0 {
            guard count > groups.count else { return nil }
            groups = [Int32](repeating: 0, count: Int(count))
            guard getgrouplist(name, Int32(bitPattern: gid), &groups, &count) >= 0 else { return nil }
        }
        return groups.prefix(Int(count)).contains(Int32(bitPattern: file.st_gid)) ? groupAllowed : otherAllowed
    }
}
