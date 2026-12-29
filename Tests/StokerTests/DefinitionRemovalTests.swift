import XCTest
@testable import Stoker

final class DefinitionRemovalTests: XCTestCase {
    // All file operations, including the stand-in for the Finder trash, stay under target.
    private func fixture(_ content: Data) throws -> Service {
        let fm = FileManager.default
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("target/debug/tests").appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        addTeardownBlock { try fm.removeItem(at: root) }
        let url = root.appendingPathComponent("local.empty.plist")
        try content.write(to: url)
        return Service(url: url, domain: .user, plist: [:])
    }

    @MainActor func testEmptyDefinitionConfirmationAndTrash() throws {
        let data = try Disk.xml([:])
        let job = try fixture(data)
        let desk = Desk()
        desk.jobs = [job]
        desk.applyFilter()
        desk.selected = job
        desk.previousData = data
        desk.dirty = true
        XCTAssertFalse(Services.canManage(job))
        XCTAssertTrue(desk.canRemoveDefinition(job))

        let bin = job.url.deletingLastPathComponent().appendingPathComponent("Trash")
        let move: (URL) throws -> Void = { try FileManager.default.moveItem(at: $0, to: bin) }
        let cancelled = try desk.removeDefinition(job, permanently: false, moveToTrash: move) { request in
            XCTAssertTrue(request.detail.contains(job.url.path))
            XCTAssertTrue(request.discardsChanges)
            XCTAssertFalse(request.permanent)
            return false
        }
        XCTAssertFalse(cancelled)
        XCTAssertEqual(try Data(contentsOf: job.url), data)
        XCTAssertEqual(desk.choice, job.id)
        XCTAssertTrue(desk.dirty)

        try desk.removeDefinition(job, permanently: false, moveToTrash: move) { _ in true }
        XCTAssertEqual(try Data(contentsOf: bin), data)
        XCTAssertFalse(FileManager.default.fileExists(atPath: job.url.path))
        XCTAssertNil(desk.selected)
        XCTAssertTrue(desk.jobs.isEmpty)
        XCTAssertTrue(desk.visible.isEmpty)
    }

    @MainActor func testContextMenuTargetsOnlyClickedFileAndPreservesOtherDraft() throws {
        let first = try fixture(Disk.xml(["Label": "local.other"]))
        var target = try fixture(Data())
        target.error = "Ungültige Dienstdatei"
        let desk = Desk()
        desk.jobs = [first, target]
        desk.selected = first
        desk.draft = ["Label": "local.draft"]
        desk.dirty = true
        desk.temporary = true
        XCTAssertFalse(desk.canRemoveDefinition(first))
        XCTAssertTrue(desk.canRemoveDefinition(target))
        try desk.removeDefinition(target, permanently: true, moveToTrash: { _ in XCTFail() }) { request in
            XCTAssertEqual(request.url, target.url)
            XCTAssertFalse(request.discardsChanges)
            XCTAssertTrue(request.permanent)
            return true
        }
        XCTAssertTrue(FileManager.default.fileExists(atPath: first.url.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: target.url.path))
        XCTAssertEqual(desk.choice, first.id)
        XCTAssertEqual(desk.draft["Label"] as? String, "local.draft")
        XCTAssertTrue(desk.dirty)
        XCTAssertEqual(desk.visible.map(\.id), [first.id])
    }

    @MainActor func testProtectedLoadedAndChangedFilesArePreserved() throws {
        let data = try Disk.xml([:])
        var job = try fixture(data)
        let desk = Desk()
        let refuse: (DefinitionRemoval) -> Bool = { _ in XCTFail("No confirmation expected"); return false }
        let noMove: (URL) throws -> Void = { _ in XCTFail("The file must stay in place") }
        job.domain = .systemAgent
        XCTAssertThrowsError(try desk.removeDefinition(job, permanently: false, moveToTrash: noMove, confirm: refuse))
        job.domain = .user
        job.loaded = true
        XCTAssertThrowsError(try desk.removeDefinition(job, permanently: false, moveToTrash: noMove, confirm: refuse))
        job.loaded = false
        desk.jobs = [job]
        let replacement = try Disk.xml(["Label": "local.changed"])
        XCTAssertThrowsError(try desk.removeDefinition(job, permanently: false, moveToTrash: noMove) { _ in
            do { try replacement.write(to: job.url, options: .atomic) }
            catch { XCTFail(error.localizedDescription) }
            return true
        })
        XCTAssertEqual(try Data(contentsOf: job.url), replacement)
        XCTAssertEqual(desk.jobs.count, 1)
    }
}
