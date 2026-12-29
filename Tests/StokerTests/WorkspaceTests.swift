import XCTest
import SwiftUI
@testable import Stoker

final class WorkspaceTests: XCTestCase {
    private func testJob(_ id:String="sample") -> Service {
        Service(url:URL(fileURLWithPath:"/example/\(id).plist"),domain:.user,plist:["Label":id,"Program":"/usr/bin/true","StartInterval":15])
    }

    @MainActor func testDraftIsolationAndFiltering() async throws {
        let d = Desk()
        let job = testJob()
        d.selected = job; d.draft = job.plist; d.jobs = [job,testJob("local.test")]
        d.query = "TEST"
        XCTAssertEqual(d.visible.map(\.label),["local.test"])
        d.query = ""
        d.filters.scope = "Programm"
        d.query = "/usr/bin"
        XCTAssertEqual(d.count,2)
        d.history.beginUndoGrouping()
        d.editable.wrappedValue["StartInterval"] = 20
        d.history.endUndoGrouping()
        XCTAssertTrue(d.dirty)
        XCTAssertEqual(d.jobs.first?.plist["StartInterval"] as? Int,15)
        XCTAssertEqual(d.draft["StartInterval"] as? Int,20)
        d.history.undo()
        XCTAssertEqual(d.draft["StartInterval"] as? Int,15)
        XCTAssertFalse(d.dirty)
        d.history.redo()
        XCTAssertEqual(d.draft["StartInterval"] as? Int,20)
        d.selected?.domain = .systemAgent
        d.editable.wrappedValue["StartInterval"] = 99
        XCTAssertEqual(d.draft["StartInterval"] as? Int,20)
    }

    @MainActor func testRenameOpensForTheClickedRowAndCannotMoveToAnotherService() throws {
        let previous = preferences.object(forKey: "recentSelection")
        defer { preferences.set(previous, forKey: "recentSelection") }
        let desk = Desk()
        let first = testJob("local.first")
        let clicked = testJob("local.second")
        desk.jobs = [first, clicked]
        desk.selected = first
        desk.draft = first.plist
        desk.openRenameDialog(for: clicked)
        XCTAssertEqual(desk.choice, clicked.id)
        XCTAssertEqual(desk.renameTarget?.id, clicked.id)
        XCTAssertEqual(desk.tool, .rename)
        XCTAssertNil(desk.renameRestriction)
        desk.selected?.loaded = true
        XCTAssertNotNil(desk.renameRestriction)
        desk.selected = first
        XCTAssertNotNil(desk.renameRestriction)
        XCTAssertThrowsError(try desk.rename("local.first"))
        desk.tool = nil
        XCTAssertNil(desk.renameTarget)
    }

    @MainActor func testRenameRejectsMissingProtectedBusyAndUnsavedRows() {
        let desk = Desk()
        let selected = testJob("local.existing")
        desk.selected = selected
        desk.jobs = [selected]
        desk.openRenameDialog(for: testJob("local.missing"))
        XCTAssertNil(desk.tool)
        for domain: Domain in [.systemAgent, .systemDaemon, .brew, .server] {
            var other = testJob("local.protected")
            other.domain = domain
            desk.jobs = [selected, other]
            XCTAssertFalse(desk.canOpenRenameDialog(for: other))
            desk.openRenameDialog(for: other)
            XCTAssertEqual(desk.choice, selected.id)
            XCTAssertNil(desk.tool)
        }
        desk.executing = true
        XCTAssertFalse(desk.canOpenRenameDialog())
        desk.executing = false
        desk.temporary = true
        XCTAssertFalse(desk.canOpenRenameDialog())
        desk.temporary = false
        desk.dirty = true
        desk.openRenameDialog()
        XCTAssertNil(desk.tool)
        XCTAssertTrue(desk.dirty)
    }

    @MainActor func testCreateBlankTemplateKeepsDraftInFilteredTemplateList() throws {
        let desk = Desk()
        var existing = testJob("local.existing")
        existing.domain = .templates
        desk.jobs = [existing, testJob()]
        desk.domains = [.templates]
        desk.selected = existing
        desk.draft = existing.plist
        desk.query = "kein Treffer"
        desk.filters.runtime = "Geladen"
        XCTAssertTrue(desk.visible.isEmpty)

        desk.create(template: true)
        XCTAssertEqual(desk.tool, .new)
        XCTAssertEqual(desk.defaultDomain, .templates)
        XCTAssertNil(desk.seed)
        let previous = preferences.object(forKey: "recentSelection")
        defer { preferences.set(previous, forKey: "recentSelection") }
        let name = "test." + UUID().uuidString
        try desk.make(name: name, domain: desk.defaultDomain, folder: nil)

        XCTAssertNil(desk.tool)
        XCTAssertTrue(desk.showingTemplates)
        XCTAssertEqual(desk.visible.map(\.label), [name, existing.label])
        XCTAssertEqual(desk.selected?.domain, .templates)
        XCTAssertEqual(desk.tab, .form)
        XCTAssertTrue(desk.temporary && desk.dirty)
        XCTAssertNil(desk.draft["StartInterval"])
        XCTAssertFalse(FileManager.default.fileExists(atPath: try XCTUnwrap(desk.selected).url.path))
    }

    @MainActor func testViewLayouts() async {
        _ = NSApplication.shared
        let d = Desk()
        let job = testJob()
        d.selected = job;d.draft = job.plist;d.jobs = [job];d.applyFilter();d.ready = true
        for tab in Tab.allCases {
            d.tab = tab
            let host = NSHostingView(rootView:Workspace(desk:d))
            host.sizingOptions = []
            host.frame = NSRect(x:0,y:0,width:1050,height:650)
            host.layoutSubtreeIfNeeded()
            XCTAssertGreaterThan(host.bounds.width,1000)
        }
        for tool in [Tool.new,.rename,.notes,.cron,.changes,.schedule,.help,.signal,.importFiles] {
            let view = NSHostingView(rootView:ToolSheet(desk:d,tool:tool))
            let size = view.fittingSize
            XCTAssertLessThanOrEqual(size.width,1050,tool.rawValue)
            XCTAssertGreaterThan(size.height,30,tool.rawValue)
        }
    }

    func testReadOnlyInventory() throws {
        let items = Services.scan(customAgents:[],customDaemons:[])
        XCTAssertEqual(Set(items.map(\.id)).count,items.count)
        guard let job = items.first(where:{$0.pid != nil && $0.domain == .user}) ?? items.first(where:{$0.pid != nil && $0.domain == .systemAgent}) else {throw XCTSkip("Keine aktiven Agenten")}
        let status = try Services.inspect(job)
        XCTAssertTrue(status.contains("pid = \(job.pid!)"))
        XCTAssertTrue(job.loaded)
    }
}

