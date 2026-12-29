import AppKit
import XCTest
@testable import Stoker

final class XcodeTests: XCTestCase {
    private func testDirectory() throws -> URL {
        let directory = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("target/debug/tests").appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        return directory
    }

    @MainActor private func sample(_ root: URL) throws -> Desk {
        let desk = Desk()
        let fields: Fields = ["Label": "local.sample", "Program": "/usr/bin/true", "KeepAlive": true]
        let file = root.appendingPathComponent("Beispiel mit Leerzeichen.plist")
        try Disk.xml(fields).write(to: file)
        desk.selected = Service(url: file, domain: .user, plist: fields)
        desk.draft = fields
        desk.xcode = XcodeApplication(url: root.appendingPathComponent("Xcode.app"), icon: NSImage())
        return desk
    }

    @MainActor func testXcodeAvailabilityFollowsMacOS() {
        let application = XcodeApplication.installed()
        let registered = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.dt.Xcode")
        if let registered, let executable = Bundle(url: registered)?.executableURL,
           FileManager.default.isExecutableFile(atPath: executable.path) {
            XCTAssertEqual(application?.url, registered)
            XCTAssertTrue(application?.icon.isValid == true)
        } else {
            XCTAssertNil(application)
        }
    }

    @MainActor func testHomebrewSourceIsProtectedAndPersonalConfigurationCanOpenDirectly() throws {
        let root = try testDirectory()
        let file = root.appendingPathComponent("opt/example/sh.brew.example.plist")
        let brew = try XCTUnwrap(HomebrewService(source: file, prefix: root, label: "sh.brew.example", storage: root))
        let desk = Desk()
        desk.selected = brew.definition(package: ["Label": brew.label], agent: nil)
        XCTAssertTrue(desk.needsXcodeCopy)
        desk.selected?.url = brew.configuration
        XCTAssertFalse(desk.needsXcodeCopy)
    }

    @MainActor func testOpensSavedDefinitionInChosenApplication() async throws {
        let root = try testDirectory()
        let desk = try sample(root)
        let job = try XCTUnwrap(desk.selected)
        let app = try XCTUnwrap(desk.xcode)
        desk.showsXML = false
        XCTAssertFalse(desk.needsXcodeCopy)
        var calls = 0
        try await desk.sendToXcode(app, temporaryDirectory: root) { file, application in
            calls += 1
            XCTAssertEqual(file, job.url)
            XCTAssertEqual(application, app.url)
        }
        XCTAssertEqual(calls, 1)
        XCTAssertFalse(desk.dirty)
    }

    @MainActor func testReadOnlySelectionHidesXcodeAndCannotCreateACopy() async throws {
        let root = try testDirectory()
        let desk = try sample(root)
        let editable = try XCTUnwrap(desk.selected)
        let app = try XCTUnwrap(desk.xcodeForSelection)
        let contents = try FileManager.default.contentsOfDirectory(atPath: root.path)
        for domain in [Domain.systemAgent, .systemDaemon, .server, .globalAgent, .globalDaemon, .brew] {
            var job = editable
            job.domain = domain
            if domain == .globalAgent || domain == .globalDaemon {
                let folder = domain.daemon ? "LaunchDaemons" : "LaunchAgents"
                job.url = root.appendingPathComponent("Example.app/Contents/Library/\(folder)/helper.plist")
            }
            desk.selected = job
            XCTAssertTrue(job.readOnly)
            XCTAssertNil(desk.xcodeForSelection)
            XCTAssertFalse(desk.needsXcodeCopy)
            do {
                try await desk.sendToXcode(app, temporaryDirectory: root) { _, _ in
                    XCTFail("Passed a read-only definition to Xcode")
                }
                XCTFail("Write protection was not checked")
            } catch {
                XCTAssertTrue(error.localizedDescription.contains(L("Schreibgeschützte", "Read-only")))
            }
        }
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: root.path), contents)
        desk.selected = nil
        XCTAssertNil(desk.xcodeForSelection)
        desk.selected = editable
        XCTAssertNotNil(desk.xcodeForSelection)
        desk.xcode = nil
        XCTAssertNil(desk.xcodeForSelection)
    }

    @MainActor func testEditableDraftsOpenIndependentCopies() async throws {
        let root = try testDirectory()
        let desk = try sample(root)
        let original = try XCTUnwrap(desk.selected).url
        let saved = try Data(contentsOf: original)
        let app = try XCTUnwrap(desk.xcode)
        var copies = Set<URL>()
        desk.editable.wrappedValue["Label"] = "Entwurf & Änderungen"
        for isNew in [false, true] {
            desk.temporary = isNew
            if isNew {
                desk.selected?.url = root.appendingPathComponent("new.plist")
            }
            XCTAssertNotNil(desk.xcodeForSelection)
            XCTAssertTrue(desk.needsXcodeCopy)
            let current = desk.xmlText
            let dirty = desk.dirty
            try await desk.sendToXcode(app, temporaryDirectory: root) { file, application in
                XCTAssertNotEqual(file, desk.selected?.url)
                XCTAssertEqual(application, app.url)
                XCTAssertEqual(file.pathExtension, "plist")
                XCTAssertEqual(try String(contentsOf: file, encoding: .utf8), current)
                XCTAssertTrue(copies.insert(file).inserted)
            }
            XCTAssertEqual(desk.dirty, dirty)
            XCTAssertEqual(try Data(contentsOf: original), saved)
        }
        XCTAssertEqual(copies.count, 2)
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.appendingPathComponent("new.plist").path))
    }

    @MainActor func testFailedHandoffOnlyRemovesTheNewCopy() async throws {
        let root = try testDirectory()
        let desk = try sample(root)
        let app = try XCTUnwrap(desk.xcode)
        let original = try XCTUnwrap(desk.selected).url
        desk.dirty = true
        var attempted: URL?
        do {
            try await desk.sendToXcode(app, temporaryDirectory: root) { file, _ in
                attempted = file
                throw Problem("Simulated error")
            }
            XCTFail("Expected an error")
        } catch { XCTAssertEqual(error.localizedDescription, "Simulated error") }
        XCTAssertFalse(FileManager.default.fileExists(atPath: try XCTUnwrap(attempted).deletingLastPathComponent().path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: original.path))
        XCTAssertTrue(desk.dirty)
        desk.dirty = false
        desk.selected?.url = root.appendingPathComponent("missing.plist")
        do {
            try await desk.sendToXcode(app, temporaryDirectory: root) { _, _ in XCTFail("No file available") }
            XCTFail("Expected an error")
        } catch { XCTAssertTrue(error.localizedDescription.contains(L("lesbar", "no longer be read"))) }
    }
}
