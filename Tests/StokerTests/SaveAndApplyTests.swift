import Foundation
import AppKit
import XCTest
@testable import Stoker

final class SaveAndApplyTests: XCTestCase {
    // All callbacks below are local substitutes for the authorization dialog.
    // The global URLs are input values only. They are never opened for writing.
    private func sample(_ domain: Domain = .globalDaemon, loaded: Bool = true) -> Service {
        let url = domain.directory!.appendingPathComponent("local.example's service.plist")
        return Service(url: url, domain: domain, plist: [
            "Label": "local.example's service", "Program": "/usr/bin/true",
            "RunAtLoad": true, "KeepAlive": false
        ], loaded: loaded)
    }

    private func unexpected(_ script: String) throws -> String {
        XCTFail("Unexpected call")
        throw Problem("Unexpected call")
    }

    @MainActor func testSaveChoicesPrecedeAuthorization() {
        _ = NSApplication.shared
        let dialog = SavePrompt(job: sample(), start: false).dialog()
        XCTAssertEqual(dialog.buttons.map(\.title), [L("Sichern und neu laden", "Save and Reload"), L("Nur sichern", "Save Only"), L("Abbrechen", "Cancel")])
        XCTAssertTrue(dialog.informativeText.contains(L("Beim Laden starten", "Run at Load")))
        XCTAssertTrue(dialog.informativeText.contains(L("Aktiv halten", "Keep Alive")))
        XCTAssertEqual(SavePrompt(job: sample(loaded: false), start: false).applyTitle, L("Sichern und laden", "Save and Load"))
        XCTAssertEqual(SavePrompt(job: sample(), start: true).applyTitle, L("Sichern und starten", "Save and Start"))
    }

    func testSaveOnlyAndAdminCancellation() throws {
        let job = sample()
        var requests = 0
        let result = try Services.save(job, previous: nil, mode: .only, admin: { script in
            requests += 1
            XCTAssertTrue(script.contains("plutil -lint"))
            XCTAssertFalse(script.contains("launchctl"))
            return ""
        }, user: unexpected)
        XCTAssertEqual(result, .saved)
        XCTAssertEqual(requests, 1)
        XCTAssertThrowsError(try Services.save(job, previous: nil, mode: .apply, admin: { _ in
            throw CancellationError()
        }, user: unexpected)) { XCTAssertTrue($0 is CancellationError) }
    }

    func testGlobalAgentLoadsOnlyInUserContext() throws {
        var requests = [String]()
        let result = try Services.save(sample(.globalAgent, loaded: false), previous: nil, mode: .apply,
            admin: { script in
                requests.append("write")
                XCTAssertFalse(script.contains("launchctl"))
                return ""
            }, user: { script in
                requests.append("load")
                XCTAssertTrue(script.contains("gui/\(getuid())"))
                XCTAssertFalse(script.contains("bootout"))
                return ""
            })
        XCTAssertEqual(result, .saved)
        XCTAssertEqual(requests, ["write", "load"])
    }

    func testUserAgentRequiresNoAuthorization() throws {
        let fm = FileManager.default
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("target/debug/tests").appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }
        var job = sample(.user)
        job.url = root.appendingPathComponent("local.sample.plist")
        let oldData = try Disk.xml(["Label":job.label, "KeepAlive":true])
        try oldData.write(to: job.url)
        let result = try Services.save(job, previous: oldData, mode: .apply, admin: unexpected, user: { script in
            XCTAssertTrue(script.contains("bootout"))
            XCTAssertTrue(script.contains("bootstrap"))
            XCTAssertEqual(try Data(contentsOf: job.url), try Disk.xml(job.plist))
            return ""
        })
        XCTAssertEqual(result, .saved)
        XCTAssertThrowsError(try Services.save(job, previous: oldData, mode: .apply, admin: unexpected, user: unexpected))
    }

    // Exercise the generated transaction as an ordinary process in a test folder.
    // Replace both protected paths and all service calls before starting the shell.
    private func exercise(_ mode: SaveMode, failure: String = "") throws -> (SaveOutcome, [String]) {
        let fm = FileManager.default
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("target/debug/tests").appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }
        var job = sample()
        if mode == .unload { job.plist["Disabled"] = true }
        let published = root.appendingPathComponent(job.url.lastPathComponent)
        let calls = root.appendingPathComponent("calls")
        let stub = #"""
        mock_service() {
            echo "$1" >> calls
            case "$1" in
                bootout) [ -f "local.example's service.plist" ] || return 78 ;;
                print) return 113 ;;
                bootstrap) [ "$2" = system ] && [ -f "$3" ] || return 78 ;;
                kickstart) [ "$2" = "system/local.example's service" ] || return 78 ;;
                *) return 99 ;;
            esac
            if [ "$1" = "$FAILURE" ]; then return 78; fi
            return 0
        }
        """#
        var approvals = 0
        let result = try Services.save(job, previous: nil, mode: mode, admin: { script in
            approvals += 1
            var offline = script
                .replacingOccurrences(of: "/Library/LaunchDaemons", with: ".")
                .replacingOccurrences(of: "/usr/sbin/chown root:wheel", with: "/usr/bin/true")
                .replacingOccurrences(of: "/bin/launchctl", with: "mock_service")
                .replacingOccurrences(of: "/usr/bin/timeout", with: "./unavailable")
            if failure == "write" {
                offline = offline.replacingOccurrences(of: "/usr/bin/plutil", with: "/usr/bin/false")
            }
            guard !["/Library/", "chown", "launchctl", "osascript", "sudo"].contains(where: offline.contains) else {
                throw Problem("Not all commands were replaced.")
            }
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/bin/sh")
            p.currentDirectoryURL = root
            p.arguments = ["-c", stub + "\n" + offline]
            p.environment = ["FAILURE": failure, "PATH": root.path]
            let pipe = Pipe()
            p.standardOutput = pipe
            p.standardError = pipe
            try p.run()
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            p.waitUntilExit()
            guard p.terminationStatus == 0 else {
                XCTAssertFalse(fm.fileExists(atPath: calls.path))
                XCTAssertFalse(fm.fileExists(atPath: published.path))
                throw Problem("Simulated write error")
            }
            return String(decoding: data, as: UTF8.self)
        }, user: unexpected)
        XCTAssertEqual(approvals, 1)
        XCTAssertEqual(try Data(contentsOf: published), try Disk.xml(job.plist))
        return (result, try String(contentsOf: calls, encoding: .utf8).split(separator:"\n").map(String.init))
    }

    func testOneApprovalForCombinedSaveReloadAndStart() throws {
        let (result, calls) = try exercise(.apply)
        XCTAssertEqual(result, .saved)
        XCTAssertEqual(calls, ["bootout", "print", "bootstrap"])
        let (started, startCalls) = try exercise(.start)
        XCTAssertEqual(started, .saved)
        XCTAssertEqual(startCalls, calls + ["kickstart"])
    }

    func testSaveAndUnloadNeverReloadsDisabledJob() throws {
        let (result, calls) = try exercise(.unload)
        XCTAssertEqual(result, .saved)
        XCTAssertEqual(calls, ["bootout", "print"])
        XCTAssertThrowsError(try exercise(.unload, failure: "write"))
        let (failed, failedCalls) = try exercise(.unload, failure: "bootout")
        guard case .savedButNotApplied = failed else { return XCTFail("Expected an unload error") }
        XCTAssertEqual(failedCalls, ["bootout"])
    }

    @MainActor func testDisabledDraftOffersOnlySafeChoices() throws {
        _ = NSApplication.shared
        var job = sample()
        job.plist["Disabled"] = true
        job.plist["KeepAlive"] = true
        let prompt = SavePrompt(job: job, start: false)
        XCTAssertEqual(prompt.choices, [.only, .unload])
        XCTAssertEqual(prompt.dialog().buttons.map(\.title), [L("Nur sichern", "Save Only"), L("Sichern und entladen", "Save and Unload"), L("Abbrechen", "Cancel")])
        XCTAssertFalse(prompt.detail.contains(L("startet beim Laden", "starts when loaded")))
        XCTAssertEqual(SavePrompt(job: job, start: true).choices, [.only])
        XCTAssertThrowsError(try Services.activationScript(for: job))
        for mode: SaveMode in [.apply, .start] {
            XCTAssertThrowsError(try Services.save(job, previous: nil, mode: mode, admin: unexpected, user: unexpected))
        }
        job.loaded = false
        XCTAssertEqual(SavePrompt(job: job, start: false).dialog().buttons.map(\.title), [L("Nur sichern", "Save Only"), L("Abbrechen", "Cancel")])
        XCTAssertThrowsError(try Services.save(job, previous: nil, mode: .unload, admin: unexpected, user: unexpected))
        job.plist["Disabled"] = false
        job.overrideDisabled = true
        XCTAssertEqual(SavePrompt(job: job, start: false).choices, [.only])
        XCTAssertThrowsError(try Services.save(job, previous: nil, mode: .apply, admin: unexpected, user: unexpected))
    }

    func testFailedSaveDoesNotUnloadAndFailedLoadKeepsSavedFile() throws {
        XCTAssertThrowsError(try exercise(.apply, failure: "write")) {
            XCTAssertEqual($0.localizedDescription, "Simulated write error")
        }
        let (result, calls) = try exercise(.start, failure: "bootstrap")
        XCTAssertEqual(calls, ["bootout", "print", "bootstrap"])
        guard case .savedButNotApplied(let message) = result else {return XCTFail("Expected a load error")}
        XCTAssertTrue(message.contains("78"))
    }
}
