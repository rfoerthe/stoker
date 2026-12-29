import Foundation
import XCTest
@testable import Stoker

final class ReloadScriptTests: XCTestCase {
    // Exercise the generated shell flow without invoking launchd or asking for privileges.
    private func simulate(_ scenario: String, nativeWait: Bool = false, unloadOnly: Bool = false) throws -> (status: Int32, calls: [String]) {
        let fm = FileManager.default
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("target/debug/tests").appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }
        func stub(_ name: String, _ body: String) throws {
            let file = root.appendingPathComponent(name)
            try ("#!/bin/sh\n" + body + "\n").write(to: file, atomically: true, encoding: .utf8)
            try fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: file.path)
        }

        try stub("service", #"""
        echo "$*" >> calls
        case "$1" in
            help) echo 'Usage: bootout [--wait] <service-target>' ;;
            print)
                if [ "$SCENARIO" = unavailable ]; then exit 1; fi
                if [ -f gone ] && [ ! -f loaded ]; then exit 113; fi
                echo 'state = running' ;;
            bootout)
                if [ "$SCENARIO" = refused ]; then exit 78; fi
                case " $* " in *" --wait "*) : > gone ;; esac ;;
            bootstrap)
                if [ ! -f gone ]; then echo early >> calls; exit 96; fi
                if [ "$SCENARIO" = persistent ] || { [ "$SCENARIO" = transient ] && [ ! -f tried ]; }; then
                    : > tried
                    echo 'Bootstrap failed: 5: Input/output error' >&2
                    exit 5
                fi
                : > loaded ;;
            *) exit 99 ;;
        esac
        """#)
        // Advance a logical clock instead of waiting five real seconds per test.
        try stub("pause", #"""
        elapsed=0
        if [ -f elapsed ]; then read -r elapsed < elapsed; fi
        /usr/bin/awk -v t="$elapsed" -v d="$1" 'BEGIN { print t+d; if (t+d >= 5) print "yes" > "gone" }' > elapsed
        """#)
        if nativeWait {
            try stub("deadline", #"""
            echo deadline >> calls
            if [ "$SCENARIO" = timeout ]; then exit 124; fi
            while [ "$#" -gt 0 ] && [ "$1" != ./service ]; do shift; done
            [ "$#" -gt 0 ] || exit 99
            shift
            exec ./service "$@"
            """#)
        }

        let job = Service(url: root.appendingPathComponent("local.example.plist"), domain: .user,
                          plist: ["Label": "local.example", "Program": "/usr/bin/true", "KeepAlive": false],
                          loaded: true)
        try Disk.xml(job.plist).write(to: job.url)
        let generated = try unloadOnly ? Services.unloadScript(for: job) : Services.activationScript(for: job)
        let script = generated
            .replacingOccurrences(of: "/bin/launchctl", with: "./service")
            .replacingOccurrences(of: "/usr/bin/timeout", with: "./deadline")
            .replacingOccurrences(of: "/bin/sleep", with: "./pause")
        guard !["launchctl", "osascript", "sudo"].contains(where: script.contains) else {
            throw Problem("This test only runs with simulated service commands.")
        }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = ["-c", script]
        process.currentDirectoryURL = root
        process.environment = ["SCENARIO": scenario, "PATH": root.path]
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
        // A regression in a polling bound must not hang the test runner.
        DispatchQueue.global().asyncAfter(deadline: .now() + 10) { [weak process] in
            if let process, process.isRunning { process.terminate() }
        }
        process.waitUntilExit()
        XCTAssertEqual(process.terminationReason, .exit)
        if unloadOnly && process.terminationStatus == 0 {
            XCTAssertTrue(fm.fileExists(atPath: root.appendingPathComponent("gone").path))
        }
        let calls = try String(contentsOf: root.appendingPathComponent("calls"), encoding: .utf8)
            .components(separatedBy: .newlines)
        return (process.terminationStatus, calls)
    }

    func testNativeWaitUsesTimeout() throws {
        let result = try simulate("normal", nativeWait: true)
        XCTAssertEqual(result.status, 0)
        XCTAssertTrue(result.calls.contains("deadline"))
        XCTAssertTrue(result.calls.contains { $0.hasPrefix("bootout ") && $0.contains("--wait") })
        XCTAssertEqual(result.calls.filter { $0.hasPrefix("bootstrap ") }.count, 1)
    }

    func testDirectUnloadWaitsForRemovalWithoutReloading() throws {
        for nativeWait in [false, true] {
            let result = try simulate("normal", nativeWait: nativeWait, unloadOnly: true)
            XCTAssertEqual(result.status, 0)
            let commands = result.calls.filter { $0.hasPrefix("bootout ") }
            XCTAssertEqual(commands.count, 1)
            XCTAssertEqual(commands.first?.contains("--wait"), nativeWait)
            XCTAssertTrue(commands.first?.hasSuffix("gui/\(getuid())/local.example") == true)
            if !nativeWait {
                XCTAssertGreaterThan(result.calls.filter { $0.hasPrefix("print ") }.count, 1)
            }
            XCTAssertFalse(result.calls.contains { $0.hasPrefix("bootstrap ") || $0.hasPrefix("kickstart ") })
        }
    }

    func testDirectUnloadPropagatesTimeoutAndStatusFailure() throws {
        let timeout = try simulate("timeout", nativeWait: true, unloadOnly: true)
        let unknown = try simulate("unavailable", unloadOnly: true)
        XCTAssertNotEqual(timeout.status, 0)
        XCTAssertNotEqual(unknown.status, 0)
    }

    func testPollsForSlowRemovalWhenTimeoutIsUnavailable() throws {
        let result = try simulate("normal")
        XCTAssertEqual(result.status, 0)
        XCTAssertGreaterThan(result.calls.filter { $0.hasPrefix("print ") }.count, 1)
        XCTAssertFalse(result.calls.contains("early"))
        XCTAssertEqual(result.calls.filter { $0.hasPrefix("bootstrap ") }.count, 1)
    }

    func testFailedBootoutNeverReplacesRunningService() throws {
        let result = try simulate("refused")
        XCTAssertNotEqual(result.status, 0)
        XCTAssertFalse(result.calls.contains { $0.hasPrefix("bootstrap ") })
    }

    func testTimeoutOrUnknownStatusNeverProceedsToBootstrap() throws {
        for result in [try simulate("timeout", nativeWait: true), try simulate("unavailable")] {
            XCTAssertNotEqual(result.status, 0)
            XCTAssertFalse(result.calls.contains { $0.hasPrefix("bootstrap ") })
        }
    }

    func testBootstrapRetriesAreBounded() throws {
        let transient = try simulate("transient", nativeWait: true)
        XCTAssertEqual(transient.status, 0)
        XCTAssertEqual(transient.calls.filter { $0.hasPrefix("bootstrap ") }.count, 2)
        let persistent = try simulate("persistent", nativeWait: true)
        XCTAssertNotEqual(persistent.status, 0)
        XCTAssertEqual(persistent.calls.filter { $0.hasPrefix("bootstrap ") }.count, 6)
    }
}
