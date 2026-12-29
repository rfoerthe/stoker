import Foundation
import Darwin

struct ProcessSignal: Identifiable {
    let id: Int32
    let name: String
    private let descriptionText: () -> String
    var summary: String { descriptionText() }

    private init(_ number: Int32, _ name: String, _ summary: @autoclosure @escaping () -> String) {
        id = number
        self.name = name
        descriptionText = summary
    }

    var title: String { "SIG" + name }

    var explanation: String {
        switch id {
        case SIGTERM: return L("Der Prozess kann vor dem Beenden Daten sichern oder das Signal ignorieren.", "The process can save data before exiting or ignore the signal.")
        case SIGKILL: return L("Der Prozess endet sofort. Ungesicherte Daten gehen dabei verloren.", "The process ends immediately. Unsaved data will be lost.")
        case SIGSTOP: return L("Der Prozess bleibt im Speicher. Mit SIGCONT kannst du ihn fortsetzen.", "The process stays in memory. Send SIGCONT to resume it.")
        case SIGCONT: return L("Der Prozess kann nach einer Pause weiterarbeiten.", "The process can continue after a pause.")
        case SIGHUP: return L("Manche Dienste lesen ihre Einstellungen neu ein, andere beenden sich.", "Some services reload their settings. Others exit.")
        case SIGINT: return L("Wirkt wie Ctrl-C im Terminal. Der Prozess kann darauf reagieren und sich beenden.", "Works like Control-C in Terminal. The process can handle the signal and exit.")
        case SIGUSR1, SIGUSR2: return L("Der Dienst legt die Wirkung selbst fest. Ohne eigene Behandlung endet der Prozess.", "The service defines how to handle this signal. The default action ends the process.")
        default: return L("Die Reaktion hängt vom Dienst ab. Das Signal kann den Prozess beenden.", "The response depends on the service. This signal can end the process.")
        }
    }

    static let pause = Self(SIGSTOP, "STOP", L("Pausieren", "Pause"))
    static let resume = Self(SIGCONT, "CONT", L("Fortsetzen", "Resume"))

    static let common: [Self] = [
        .init(SIGTERM, "TERM", L("Beenden anfordern", "Request termination")),
        .init(SIGINT, "INT", L("Unterbrechen", "Interrupt")),
        .init(SIGHUP, "HUP", L("Verbindung getrennt", "Hangup")),
        .pause, .resume,
        .init(SIGKILL, "KILL", L("Sofort beenden", "Terminate immediately"))
    ]

    static let other: [Self] = [
        .init(SIGQUIT, "QUIT", L("Beenden mit Speicherabbild", "Quit and dump core")),
        .init(SIGILL, "ILL", L("Ungültiger Maschinenbefehl", "Illegal instruction")),
        .init(SIGTRAP, "TRAP", L("Haltepunkt im Debugger", "Debugger breakpoint")),
        .init(SIGABRT, "ABRT", L("Programmabbruch", "Abort")),
        .init(SIGEMT, "EMT", L("Emulatorbefehl", "Emulator instruction")),
        .init(SIGFPE, "FPE", L("Rechenfehler", "Arithmetic exception")),
        .init(SIGBUS, "BUS", L("Busfehler", "Bus error")),
        .init(SIGSEGV, "SEGV", L("Ungültiger Speicherzugriff", "Invalid memory access")),
        .init(SIGSYS, "SYS", L("Ungültiger Systemaufruf", "Invalid system call")),
        .init(SIGPIPE, "PIPE", L("Schreiben in eine geschlossene Pipe", "Write to a closed pipe")),
        .init(SIGALRM, "ALRM", L("Timer abgelaufen", "Timer expired")),
        .init(SIGURG, "URG", L("Dringende Daten verfügbar", "Urgent data available")),
        .init(SIGTSTP, "TSTP", L("Über das Terminal pausieren", "Pause from terminal")),
        .init(SIGCHLD, "CHLD", L("Status eines Kindprozesses geändert", "Child process status changed")),
        .init(SIGTTIN, "TTIN", L("Terminaleingabe im Hintergrund", "Background terminal input")),
        .init(SIGTTOU, "TTOU", L("Terminalausgabe im Hintergrund", "Background terminal output")),
        .init(SIGIO, "IO", L("Ein- oder Ausgabe möglich", "Input or output available")),
        .init(SIGXCPU, "XCPU", L("CPU-Zeit überschritten", "CPU time limit exceeded")),
        .init(SIGXFSZ, "XFSZ", L("Dateigröße überschritten", "File size limit exceeded")),
        .init(SIGVTALRM, "VTALRM", L("Virtueller Timer abgelaufen", "Virtual timer expired")),
        .init(SIGPROF, "PROF", L("Profiling-Timer abgelaufen", "Profiling timer expired")),
        .init(SIGWINCH, "WINCH", L("Fenstergröße geändert", "Window size changed")),
        .init(SIGINFO, "INFO", L("Status anfordern", "Request status")),
        .init(SIGUSR1, "USR1", L("Benutzerdefiniertes Signal 1", "User-defined signal 1")),
        .init(SIGUSR2, "USR2", L("Benutzerdefiniertes Signal 2", "User-defined signal 2"))
    ]

    static let all = common + other

    static func matching(_ query: String) -> [Self] {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !term.isEmpty else { return all }
        if let number = Int32(term) { return all.filter { $0.id == number } }
        let name = term.uppercased()
        if let exact = all.first(where: { $0.name == name || $0.title == name }) { return [exact] }
        return all.filter { $0.title.localizedStandardContains(term) || $0.summary.localizedStandardContains(term) }
    }
}
