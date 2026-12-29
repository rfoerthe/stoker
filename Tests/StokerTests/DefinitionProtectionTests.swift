import SwiftUI
import XCTest
@testable import Stoker

final class DefinitionProtectionTests: XCTestCase {
    private func embedded(_ domain: Domain) -> Service {
        let folder = domain.daemon ? "LaunchDaemons" : "LaunchAgents"
        let file = URL(fileURLWithPath: "/Applications/Sample App.app/Contents/Library/\(folder)/helper.plist")
        let fields: Fields = ["Label": "local.example.helper", "BundleProgram": "Contents/MacOS/Sample App",
                              "MachServices": ["local.example.helper": true], "KeepAlive": true]
        return Service(url: file, domain: domain, plist: fields)
    }

    func testBundleExplainsProtectionRegardlessOfStatus() throws {
        for domain in [Domain.globalAgent, .globalDaemon] {
            var job = embedded(domain)
            for active in [false, true] {
                job.loaded = active
                job.pid = active ? 123 : nil
                let protection = try XCTUnwrap(job.protection)
                XCTAssertEqual(protection, .application("Sample App"))
                XCTAssertTrue(protection.title.contains("Sample App"))
                XCTAssertTrue(protection.reason.contains(L("Signatur", "signature")))
                XCTAssertTrue(protection.guidance(canCopy: job.canDuplicate).contains(L("Kopie anlegen", "Create Copy")))
                XCTAssertTrue(job.readOnly)
                XCTAssertFalse(job.canRenameOrDelete)
                XCTAssertFalse(Services.canManage(job))
            }
            job.url = try XCTUnwrap(domain.directory).appendingPathComponent("helper.plist")
            XCTAssertNil(job.protection)
            XCTAssertFalse(job.readOnly)
        }
    }

    func testDistinctReasonsForSystemServerAndHomebrew() {
        var job = Service(url: URL(fileURLWithPath: "/example/file.plist"), domain: .systemAgent, plist: [:])
        XCTAssertEqual(job.protection, .system)
        job.domain = .systemDaemon
        XCTAssertEqual(job.protection, .system)
        job.domain = .server
        XCTAssertEqual(job.protection, .server)
        job.domain = .brew
        XCTAssertEqual(job.protection, .unassignedHomebrew)
        job.error = "Ungültige Definition"
        XCTAssertEqual(job.protection, .invalidHomebrew)
        XCTAssertFalse(job.canDuplicate)
        job.domain = .customAgent
        job.url = URL(fileURLWithPath: "/System/Library/LaunchAgents/example.plist")
        XCTAssertEqual(job.protection, .system)
    }

    func testAppProtectionAlsoAppliesThroughLinkedDirectories() throws {
        let fm = FileManager.default
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("target/debug/tests").appendingPathComponent(UUID().uuidString)
        let folder = root.appendingPathComponent("Example.app/Contents/Library/LaunchAgents")
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }
        let original = folder.appendingPathComponent("helper.plist")
        let data = try Disk.xml(["Label": "local.test"])
        try data.write(to: original)
        let link = root.appendingPathComponent("linked")
        try fm.createSymbolicLink(at: link, withDestinationURL: folder)
        let path = link.appendingPathComponent("helper.plist")
        let job = Service(url: path, domain: .customAgent, plist: ["Label": "local.test"])
        XCTAssertEqual(job.protection, .application("Example"))
        XCTAssertThrowsError(try Disk.write(Data(), url: path, domain: .customAgent, replacing: true))
        XCTAssertEqual(try Data(contentsOf: original), data)
    }

    @MainActor func testCopyOpensEditableIndependentDraft() throws {
        let desk = Desk()
        let job = embedded(.globalDaemon)
        desk.jobs = [job]
        desk.domains = [.globalDaemon]
        desk.selected = job
        desk.draft = job.plist
        desk.editable.wrappedValue["KeepAlive"] = false
        XCTAssertFalse(desk.dirty)
        desk.duplicate(job, fields: desk.draft)
        XCTAssertEqual(desk.tool, .new)
        XCTAssertEqual(desk.defaultDomain, .templates)
        XCTAssertNotEqual(desk.defaultName, job.label)
        XCTAssertEqual(desk.choice, job.id)
        let recent = preferences.object(forKey: "recentSelection")
        defer { preferences.set(recent, forKey: "recentSelection") }
        try desk.make(name: desk.defaultName, domain: desk.defaultDomain, folder: nil)
        let copy = try XCTUnwrap(desk.selected)
        XCTAssertFalse(copy.readOnly)
        XCTAssertNotEqual(copy.id, job.id)
        XCTAssertFalse(Services.canManage(copy))
        XCTAssertTrue(desk.temporary)
        XCTAssertFalse(FileManager.default.fileExists(atPath: copy.url.path))
        XCTAssertEqual(copy.plist["BundleProgram"] as? String, "Contents/MacOS/Sample App")
        XCTAssertEqual(copy.plist["MachServices"] as? [String: Bool], ["local.example.helper": true])
        desk.editable.wrappedValue["KeepAlive"] = false
        XCTAssertEqual(desk.draft["KeepAlive"] as? Bool, false)
        XCTAssertEqual(desk.jobs.first { $0.id == job.id }?.plist["KeepAlive"] as? Bool, true)
    }
}
