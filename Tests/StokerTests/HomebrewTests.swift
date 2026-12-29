import AppKit
import SwiftUI
import XCTest
@testable import Stoker

final class HomebrewTests: XCTestCase {
    private let package: Fields = ["Label": "sh.brew.example", "Program": "/usr/bin/true", "KeepAlive": true]

    private func fixture() throws -> HomebrewService {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("target/debug/tests").appendingPathComponent(UUID().uuidString)
        let prefix = root.appendingPathComponent("homebrew")
        let path = prefix.appendingPathComponent("opt/example@3/sh.brew.example.plist")
        try FileManager.default.createDirectory(at: path.deletingLastPathComponent(), withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        try Disk.xml(package).write(to: path)
        return try XCTUnwrap(HomebrewService(source: path, prefix: prefix, label: "sh.brew.example",
                                           storage: root.appendingPathComponent("Application Support")))
    }

    private func noCommand(_ path: String, _ arguments: [String]) throws -> String {
        XCTFail("Saving must not start a service.")
        throw Problem("Unexpected call")
    }

    func testSaveOnlyKeepsPackageAndInstalledAgentUntouched() throws {
        let brew = try fixture()
        let packageData = try Data(contentsOf: brew.source)
        var customized = package
        customized["Disabled"] = true
        let agentURL = brew.source.deletingLastPathComponent().appendingPathComponent("installed.plist")
        let previous = try Disk.xml(customized)
        try previous.write(to: agentURL)
        let agent = Service(url: agentURL, domain: .user, plist: customized)
        var job = brew.definition(package: package, agent: agent)
        XCTAssertNotEqual(agent.id, job.id)
        XCTAssertEqual(job.id, brew.source.path)
        XCTAssertEqual(job.url, agentURL)
        XCTAssertFalse(job.readOnly)
        XCTAssertTrue(Services.canManage(job))
        XCTAssertFalse(job.canRenameOrDelete)
        job.plist["KeepAlive"] = false
        XCTAssertEqual(try Services.save(job, previous: previous, mode: .only, runCommand: noCommand), .saved)
        XCTAssertEqual(try Data(contentsOf: brew.source), packageData)
        XCTAssertEqual(try Data(contentsOf: agentURL), previous)
        let restored = brew.definition(package: package, agent: agent)
        XCTAssertEqual(restored.url, brew.configuration)
        XCTAssertEqual(restored.id, job.id)
        XCTAssertEqual(restored.plist["Disabled"] as? Bool, true)
        XCTAssertEqual(restored.plist["KeepAlive"] as? Bool, false)
        XCTAssertThrowsError(try Services.save(job, previous: previous, mode: .only, runCommand: noCommand))
    }

    func testLoadReloadAndStartPassPersonalFileAsOneArgument() throws {
        let brew = try fixture()
        var calls = [[String]]()
        func record(_ path: String, _ args: [String]) throws -> String {
            XCTAssertTrue(FileManager.default.fileExists(atPath: brew.configuration.path))
            calls.append([path] + args)
            return ""
        }
        let file = "--file=" + brew.configuration.path
        var job = brew.definition(package: package, agent: nil)
        job.plist["RunAtLoad"] = false
        let previous = try Data(contentsOf: job.url)
        XCTAssertEqual(try Services.save(job, previous: previous, mode: .apply, runCommand: record), .saved)
        XCTAssertEqual(calls, [[brew.executable.path, "services", "start", "example@3", file]])
        job = brew.definition(package: package, agent: nil)
        job.loaded = true
        job.plist["KeepAlive"] = false
        let updated = try Data(contentsOf: job.url)
        XCTAssertEqual(try Services.save(job, previous: updated, mode: .start, runCommand: record), .saved)
        XCTAssertEqual(calls[1], [brew.executable.path, "services", "restart", "example@3", file])
        XCTAssertEqual(calls.last, ["/bin/launchctl", "kickstart", "gui/\(getuid())/sh.brew.example"])
        try brew.perform(.unload, using: job.url, run: record)
        XCTAssertEqual(calls.last, [brew.executable.path, "services", "stop", "example@3"])
        try brew.perform(.load, using: job.url, run: record)
        XCTAssertEqual(calls.last, calls.first)
        XCTAssertEqual(brew.definition(package: package, agent: nil).plist["KeepAlive"] as? Bool, false)
        XCTAssertEqual(try Data(contentsOf: brew.source), previous)
    }

    func testDisablingHomebrewNeverStartsIt() throws {
        let brew = try fixture()
        var job = brew.definition(package: package, agent: nil)
        let previous = try Data(contentsOf: job.url)
        job.loaded = true
        job.plist["Disabled"] = true
        XCTAssertThrowsError(try Services.save(job, previous: previous, mode: .apply, runCommand: noCommand))
        XCTAssertFalse(FileManager.default.fileExists(atPath: brew.configuration.path))
        var calls = [[String]]()
        let result = try Services.save(job, previous: previous, mode: .unload, runCommand: { _, arguments in
            calls.append(arguments)
            return ""
        })
        XCTAssertEqual(result, .saved)
        XCTAssertEqual(calls, [["services", "stop", brew.formula]])
        XCTAssertEqual(try Data(contentsOf: brew.source), previous)
        XCTAssertTrue(brew.definition(package: package, agent: nil).disabledInFile)
    }

    func testInvalidLabelConflictAndApplyFailure() throws {
        let brew = try fixture()
        var job = brew.definition(package: package, agent: nil)
        let previous = try Data(contentsOf: job.url)
        job.plist["Label"] = "different.service"
        XCTAssertThrowsError(try Services.save(job, previous: previous, mode: .apply, runCommand: noCommand))
        XCTAssertFalse(FileManager.default.fileExists(atPath: brew.configuration.path))
        job.plist["Label"] = brew.label
        job.plist["StartInterval"] = 900
        let outcome = try Services.save(job, previous: previous, mode: .apply, runCommand: { _, _ in
            throw Problem("Load failed")
        })
        XCTAssertEqual(outcome, .savedButNotApplied("Load failed"))
        let restored = brew.definition(package: package, agent: nil)
        XCTAssertEqual(restored.plist["StartInterval"] as? Int, 900)
        let saved = try Data(contentsOf: restored.url)
        let foreign = try Disk.xml(["Label": "foreign.service"])
        try foreign.write(to: restored.url)
        XCTAssertThrowsError(try Services.save(restored, previous: saved, mode: .apply, runCommand: noCommand))
        XCTAssertThrowsError(try brew.perform(.reload, using: restored.url, run: noCommand))
        XCTAssertEqual(try Data(contentsOf: restored.url), foreign)
        XCTAssertTrue(brew.definition(package: package, agent: nil).readOnly)
    }

    func testRedirectedConfigurationDoesNotWriteToThePackage() throws {
        let brew = try fixture()
        let oldData = try Data(contentsOf: brew.source)
        let directory = brew.configuration.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: directory.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: directory, withDestinationURL: brew.source.deletingLastPathComponent())
        let job = brew.definition(package: package, agent: nil)
        XCTAssertTrue(job.readOnly)
        XCTAssertThrowsError(try Services.save(job, previous: oldData, mode: .only, runCommand: noCommand))
        XCTAssertEqual(try Data(contentsOf: brew.source), oldData)
    }

    @MainActor func testEditorSupportsChangesAndUndoButKeepsPackageIdentity() throws {
        let brew = try fixture()
        let job = brew.definition(package: package, agent: nil)
        let desk = Desk()
        desk.selected = job
        desk.draft = job.plist
        XCTAssertFalse(desk.isReadOnly)
        XCTAssertFalse(desk.canRemoveDefinition(job))
        desk.history.beginUndoGrouping()
        desk.editable.wrappedValue["KeepAlive"] = false
        desk.history.endUndoGrouping()
        XCTAssertTrue(desk.dirty)
        desk.history.undo()
        XCTAssertFalse(desk.dirty)
        XCTAssertEqual(desk.draft["KeepAlive"] as? Bool, true)
        XCTAssertTrue(SavePrompt(job: job, start: false).detail.contains(L("Paketdatei", "package file")))
        XCTAssertTrue(Service(url: brew.source, domain: .systemDaemon, plist: package).readOnly)
        XCTAssertThrowsError(try Disk.write(Data(), url: brew.source, domain: .brew, replacing: true))
    }
}
