import SwiftUI
import XCTest
@testable import Stoker

final class SignalTests: XCTestCase {
    private func service(_ pid: Int? = 47240) -> Service {
        Service(url: URL(fileURLWithPath: "/sample/helper.plist"), domain: .user,
                plist: ["Label": "local.example.helper"], loaded: true, pid: pid)
    }

    @MainActor func testMenuValidatesCurrentProcessAndOpensOnce() throws {
        _ = NSApplication.shared
        let desk = Desk()
        let menu = NSMenu(title: "Dienst")
        let command = menu.addSignalCommand(for: desk)
        func check(_ enabled: Bool, line: UInt = #line) {
            menu.update()
            XCTAssertEqual(desk.canOpenSignalDialog, enabled, line: line)
            XCTAssertEqual(command.isEnabled, enabled, line: line)
        }

        check(false)
        for pid: Int? in [nil, 0, -1] {
            desk.selected = service(pid)
            check(false)
            desk.openSignalDialog()
            XCTAssertNil(desk.tool)
        }
        desk.selected = service()
        check(true)
        desk.selected?.loaded = false
        check(false)
        desk.selected?.loaded = true
        desk.selected?.statusKnown = false
        check(false)
        desk.selected?.statusKnown = true
        desk.selected?.domain = .systemDaemon
        check(false)
        desk.selected = service()
        desk.temporary = true
        check(false)
        desk.temporary = false
        desk.executing = true
        check(false)
        desk.executing = false
        desk.selected?.paused = true
        check(true)
        menu.performActionForItem(at: menu.index(of: command))
        XCTAssertEqual(desk.tool, .signal)
        XCTAssertEqual(desk.signalRecipient?.pid, 47240)
        check(false)
        desk.tool = nil
        XCTAssertNil(desk.signalRecipient)
        desk.selected?.pid = nil
        check(false)
    }

    @MainActor func testDialogKeepsTheOriginalRecipient() throws {
        _ = NSApplication.shared
        let desk = Desk()
        desk.selected = service()
        desk.openSignalDialog()
        let target = try XCTUnwrap(desk.signalRecipient)
        XCTAssertTrue(desk.canSendSignal(to: target))
        let view = NSHostingView(rootView: ToolSheet(desk: desk, tool: .signal))
        XCTAssertLessThanOrEqual(view.fittingSize.height, 580)
        XCTAssertLessThanOrEqual(view.fittingSize.width, 600)

        desk.selected?.pid = 47241
        XCTAssertFalse(desk.canSendSignal(to: target))
        desk.openSignalDialog()
        XCTAssertEqual(desk.signalRecipient?.pid, target.pid)
        desk.selected = service()
        desk.selected?.runtimeTarget = "user/501"
        XCTAssertFalse(desk.canSendSignal(to: target))
        desk.selected = service()
        desk.selected?.plist["Label"] = "local.other"
        XCTAssertFalse(desk.canSendSignal(to: target))
        desk.selected = service(nil)
        XCTAssertFalse(desk.canSendSignal(to: target))
    }

    func testSignalNumbersAndSearch() {
        let all = ProcessSignal.matching("")
        XCTAssertEqual(all.map(\.id).sorted(), Array(Int32(1)...31))
        for signal in all {
            XCTAssertEqual(ProcessSignal.matching(String(signal.id)).map(\.name), [signal.name])
            XCTAssertTrue(ProcessSignal.matching(signal.title.lowercased()).contains { $0.id == signal.id })
            XCTAssertFalse(signal.summary.isEmpty)
        }
        XCTAssertEqual(ProcessSignal.matching(" 15 ").map(\.title), ["SIGTERM"])
        XCTAssertEqual(ProcessSignal.matching("Term").map(\.id), [SIGTERM])
        XCTAssertEqual(ProcessSignal.matching(L("Sofort beenden", "Terminate immediately")).map(\.id), [SIGKILL])
        XCTAssertTrue(ProcessSignal.matching("32").isEmpty)
        XCTAssertTrue(ProcessSignal.matching(L("unbekannt", "unknown")).isEmpty)
    }

    func testOnlyMatchingLivePIDPassesCommandCheck() throws {
        var job = service()
        job.plist["Label"] = "local.test's helper"
        let signal = try XCTUnwrap(ProcessSignal.matching("15").first)
        let script = try Services.signalScript(signal, on: job)
            .replacingOccurrences(of: "/bin/launchctl", with: "mock_service")
        guard script.contains("mock_service kill"), !script.contains("launchctl"),
              !script.replacingOccurrences(of: "mock_service kill", with: "").contains("kill")
        else { throw Problem("Only simulated signals are allowed.") }
        let stub = #"""
        mock_service() {
            case "$1" in
                print)
                    [ "$2" = "$EXPECTED" ] || return 99
                    printf 'test = {\n\tproperties = {\n\t\tpid = 47240\n\t}\n'
                    if [ -n "$CURRENT" ]; then printf '\tpid = %s\n' "$CURRENT"; fi
                    printf '}\n'
                    ;;
                kill)
                    [ "$#" = 3 ] && [ "$2" = 15 ] && [ "$3" = "$EXPECTED" ] || return 98
                    printf 'SENT\n'
                    ;;
                *) return 97 ;;
            esac
        }
        """#
        for pid in ["47240", "47241", "", "0"] {
            let process = Process(), pipe = Pipe()
            process.executableURL = URL(fileURLWithPath: "/bin/sh")
            process.arguments = ["-c", stub + "\n" + script]
            process.environment = ["EXPECTED": "gui/\(getuid())/\(job.label)", "CURRENT": pid, "PATH": "/nonexistent"]
            process.standardOutput = pipe
            process.standardError = pipe
            try process.run()
            let output = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            process.waitUntilExit()
            XCTAssertEqual(process.terminationStatus == 0, pid == "47240", output)
            XCTAssertEqual(output.contains("SENT"), pid == "47240", output)
        }

        XCTAssertThrowsError(try Services.signalScript(signal, on: service(nil)))
        job.domain = .systemAgent
        XCTAssertThrowsError(try Services.signalScript(signal, on: job))
    }
}
