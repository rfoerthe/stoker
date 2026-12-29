import AppKit
import SwiftUI
import XCTest
@testable import Stoker

final class EditorPreviewTests: XCTestCase {
    @MainActor private func sample() -> Desk {
        let desk = Desk()
        let fields: Fields = [
            "Label": "local.example.sync",
            "ProgramArguments": ["/usr/bin/true", "--output", "/Users/Shared/Documents/Archive"],
            "KeepAlive": true, "RunAtLoad": true, "StartInterval": 600,
            "LimitLoadToSessionType": ["Aqua", "Background"],
            "MachServices": ["local.thing": true],
            "Sockets": ["local.socket": ["SockFamily": "Unix", "SockPathName": "/tmp/local.example.socket"]]
        ]
        let job = Service(url: URL(fileURLWithPath: "/example/local.example.sync.plist"), domain: .user, plist: fields)
        desk.selected = job
        desk.draft = fields
        desk.jobs = [job]
        desk.applyFilter()
        desk.ready = true
        return desk
    }

    @MainActor func testTemplatesOnlyShowEditorAndAssistantEvenInMixedLists() throws {
        let desk = sample()
        let service = try XCTUnwrap(desk.selected)
        let template = Service(url: URL(fileURLWithPath: "/sample/example.plist"),
                               domain: .templates, plist: ["Label": "local.example"])
        desk.jobs.append(template)
        for tab in [Tab.status, .logs] {
            desk.tab = tab
            XCTAssertEqual(desk.tab, tab)
            desk.selected = template
            XCTAssertEqual(desk.availableTabs, [.form, .chat])
            XCTAssertEqual(desk.tab, .form)
            desk.tab = .logs
            desk.tab = .status
            XCTAssertEqual(desk.tab, .form)
            desk.selected = service
            XCTAssertEqual(desk.availableTabs, Tab.allCases)
            XCTAssertEqual(desk.tab, tab)
        }
        desk.tab = .chat
        desk.selected = template
        XCTAssertEqual(desk.tab, .chat)
        desk.tab = .form
        XCTAssertEqual(desk.tab, .form)
    }

    @MainActor func testEditorTabsAndPreviewFollowDraft() throws {
        let desk = sample()
        XCTAssertEqual(Tab.allCases.map(\.rawValue), ["Editor", "Status", "Protokolle", "Assistent"])
        XCTAssertEqual(Tab.allCases.map(\.title), ["Editor", "Status", L("Protokolle", "Logs"), L("Assistent", "Assistant")])
        desk.showsXML = false
        desk.history.beginUndoGrouping()
        desk.editable.wrappedValue["Label"] = "changed & new"
        desk.history.endUndoGrouping()
        desk.showsXML = true
        XCTAssertTrue(desk.xmlText.contains("changed &amp; new"))
        XCTAssertTrue(desk.dirty)
        XCTAssertEqual(desk.selected?.label, "local.example.sync")
        desk.history.undo()
        XCTAssertFalse(desk.dirty)
        XCTAssertEqual(desk.xmlText, Disk.string(try XCTUnwrap(desk.selected).plist))
        desk.selected?.error = "Nicht lesbar"
        desk.previousData = Data("<malformed>".utf8)
        XCTAssertEqual(desk.xmlText, "<malformed>")
    }

    @MainActor func testDiscardRestoresSameServiceAndRejectsLateEdits() throws {
        let desk = sample()
        let saved = try XCTUnwrap(desk.selected)
        let recent = preferences.object(forKey: "recentSelection")
        defer { preferences.set(recent, forKey: "recentSelection") }
        XCTAssertFalse(desk.canRevert)
        let field = desk.editable
        let originalEditor = desk.editorID
        desk.history.beginUndoGrouping()
        field.wrappedValue["KeepAlive"] = false
        field.wrappedValue["Label"] = "changed"
        desk.history.endUndoGrouping()
        XCTAssertTrue(desk.canRevert)
        XCTAssertFalse(desk.discardDraft { false })
        XCTAssertEqual(desk.editorID, originalEditor)
        XCTAssertTrue(desk.dirty && desk.history.canUndo)
        XCTAssertEqual(desk.draft["Label"] as? String, "changed")
        desk.executing = true
        XCTAssertFalse(desk.discardDraft { XCTFail("The service is busy"); return true })
        desk.executing = false
        let discarded = desk.draft
        XCTAssertTrue(desk.discardDraft { true })
        field.wrappedValue = discarded
        XCTAssertEqual(desk.choice, saved.id)
        XCTAssertEqual(desk.tab, .form)
        XCTAssertEqual(desk.xmlText, Disk.string(saved.plist))
        XCTAssertFalse(desk.dirty || desk.canRevert || desk.history.canUndo || desk.history.canRedo)
    }

    @MainActor func testDiscardNewDraftOnlyRemovesTemporaryEntry() throws {
        let desk = sample()
        let saved = try XCTUnwrap(desk.selected)
        let recent = preferences.object(forKey: "recentSelection")
        defer { preferences.set(recent, forKey: "recentSelection") }
        let new = Service(url: URL(fileURLWithPath: "/example/new.plist"), domain: .user, plist: ["Label": "new"])
        desk.jobs.insert(new, at: 0)
        desk.applyFilter()
        desk.selected = new
        desk.draft = new.plist
        desk.temporary = true
        desk.dirty = true
        XCTAssertTrue(desk.discardDraft { true })
        XCTAssertEqual(desk.visible.map(\.id), [saved.id])
        XCTAssertEqual(desk.choice, saved.id)
        XCTAssertFalse(desk.temporary || desk.dirty)
    }

    @MainActor func testPreviewLayoutAndVisibility() async throws {
        _ = NSApplication.shared
        let recent = preferences.object(forKey: "recentSelection")
        defer { preferences.set(recent, forKey: "recentSelection") }
        for width in [538, 750, 1418] {
            let frame = NSRect(x: 0, y: 0, width: width, height: 760)
            let desk = sample()
            let window = NSWindow(contentRect: frame, styleMask: .borderless, backing: .buffered, defer: false)
            let host = NSHostingView(rootView: DetailView(desk: desk, job: try XCTUnwrap(desk.selected)))
            host.sizingOptions = []
            window.contentView = host
            host.frame = frame

            func descendants(of view: NSView) -> [NSView] {
                view.subviews.flatMap { [$0] + descendants(of: $0) }
            }
            func layout() async throws -> [NSView] {
                host.layoutSubtreeIfNeeded()
                host.display()
                try await Task.sleep(nanoseconds: 80_000_000)
                host.layoutSubtreeIfNeeded()
                host.display()
                return descendants(of: host)
            }
            func xml(in views: [NSView]) -> NSTextView? {
                views.compactMap { $0 as? NSTextView }.first { $0.accessibilityLabel() == L("XML-Vorschau", "XML Preview") }
            }

            let initial = try await layout()
            let preview = try XCTUnwrap(xml(in: initial))
            XCTAssertFalse(preview.isEditable)
            XCTAssertTrue(preview.isSelectable)
            XCTAssertEqual(preview.string, desk.xmlText)
            let pane = try XCTUnwrap(preview.enclosingScrollView)
            let xmlFrame = pane.convert(pane.bounds, to: host)
            let label = try XCTUnwrap(initial.compactMap { $0 as? NSTextField }.first { $0.stringValue == "local.example.sync" })
            let fieldFrame = label.convert(label.bounds, to: host)
            XCTAssertGreaterThanOrEqual(fieldFrame.minX, 0)
            XCTAssertLessThan(fieldFrame.maxX, xmlFrame.minX)
            XCTAssertEqual(xmlFrame.maxX, frame.width, accuracy: 1)
            desk.editable.wrappedValue["KeepAlive"] = false
            let changed = try await layout()
            XCTAssertEqual(try XCTUnwrap(xml(in: changed)).string, desk.xmlText)
            XCTAssertTrue(desk.xmlText.contains("<false/>"))
            XCTAssertTrue(desk.discardDraft { true })
            let reverted = try await layout()
            XCTAssertEqual(try XCTUnwrap(xml(in: reverted)).string, Disk.string(try XCTUnwrap(desk.selected).plist))
            XCTAssertFalse(desk.dirty)
            desk.editable.wrappedValue["KeepAlive"] = false
            XCTAssertTrue(desk.dirty)

            desk.showsXML = false
            let hidden = try await layout()
            XCTAssertNil(xml(in: hidden))
            let wideLabel = try XCTUnwrap(hidden.compactMap { $0 as? NSTextField }.first { $0.stringValue == "local.example.sync" })
            XCTAssertGreaterThan(wideLabel.bounds.width, fieldFrame.width)
            desk.showsXML = true
            let restored = try await layout()
            XCTAssertEqual(try XCTUnwrap(xml(in: restored)).string, desk.xmlText)
            desk.tab = .status
            let status = try await layout()
            XCTAssertNil(xml(in: status))
            XCTAssertFalse(status.contains { $0 is NSSplitView })
            XCTAssertTrue(desk.dirty)
        }
    }
}
