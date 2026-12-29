import Foundation
import XCTest
@testable import Stoker

final class StopCommandTests: XCTestCase {
    private let label = "local.test's example"

    private func sample(_ domain: Domain = .user) -> Service {
        Service(url: URL(fileURLWithPath: "/sample/example.plist"), domain: domain,
                plist: ["Label": label], loaded: true, pid: 1234)
    }

    private func simulate(_ scenario: String, domain: Domain = .user) throws -> (Int32, [String]) {
        let script = try Services.stopScript(for: sample(domain))
            .replacingOccurrences(of: "/bin/launchctl", with: "mock_service")
        guard script.contains("mock_service"),
              !["launchctl", "sudo", "osascript", "bootout", "kickstart", "kill", "restart"].contains(where: script.contains)
        else { throw Problem("Only simulated stop commands are allowed.") }

        // Keep the call trace separate from captured/redirected command output.
        let stub = #"""
        exec 3>&1
        mock_service() {
            printf 'CALL:%s\n' "$1" >&3
            [ "$#" -eq 2 ] && [ "$2" = "$EXPECTED" ] || return 99
            case "$1" in
                list)
                    if [ "$SCENARIO" = listError ]; then return 78; fi
                    printf '{\n\t"Label" = "%s";\n' "$EXPECTED"
                    case "$SCENARIO" in
                        changed) printf '\t"PID" = 12345;\n' ;;
                        missing) ;;
                        *) printf '\t"PID" = 1234;\n' ;;
                    esac
                    printf '}\n' ;;
                stop) if [ "$SCENARIO" = stopError ]; then return 78; fi ;;
                *) return 99 ;;
            esac
        }
        """#
        let process = Process(), pipe = Pipe()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = ["-c", stub + "\n" + script]
        process.environment = ["SCENARIO": scenario, "EXPECTED": label, "PATH": "/nonexistent"]
        process.standardOutput = pipe
        process.standardError = pipe
        try process.run()
        let output = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        process.waitUntilExit()
        XCTAssertEqual(process.terminationReason, .exit)
        return (process.terminationStatus, output.components(separatedBy: .newlines).filter { $0.hasPrefix("CALL:") })
    }

    func testMatchingPIDStopsOnlyTheNamedJobOnce() throws {
        for domain in [Domain.user, .globalDaemon] {
            let (code, calls) = try simulate("matching", domain: domain)
            XCTAssertEqual(code, 0)
            XCTAssertEqual(calls, ["CALL:list", "CALL:stop"])
        }
    }

    func testChangedOrMissingPIDDoesNotStop() throws {
        for scenario in ["changed", "missing"] {
            XCTAssertEqual(try simulate(scenario).1, ["CALL:list"])
        }
    }

    func testCommandFailuresPropagate() throws {
        let (lookup, first) = try simulate("listError")
        XCTAssertNotEqual(lookup, 0)
        XCTAssertEqual(first, ["CALL:list"])
        let (stop, second) = try simulate("stopError")
        XCTAssertNotEqual(stop, 0)
        XCTAssertEqual(second, ["CALL:list", "CALL:stop"])
    }

    func testProtectedJobsRejectedBeforeExecution() {
        for domain in [Domain.systemAgent, .systemDaemon, .server, .templates] {
            XCTAssertThrowsError(try Services.stopScript(for: sample(domain)))
        }
        var bundled = sample(.globalDaemon)
        bundled.url = URL(fileURLWithPath: "/sample/Example.app/Contents/Library/LaunchDaemons/example.plist")
        XCTAssertThrowsError(try Services.stopScript(for: bundled))
    }
}
