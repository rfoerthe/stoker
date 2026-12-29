import AppKit
import SwiftUI
import XCTest
@testable import Stoker

final class PropertyNavigationTests: XCTestCase {
    private func fields(count: Int) -> Fields {
        let processes = Dictionary(uniqueKeysWithValues: (0..<count).map { index in
            ("local.example.\(index)", ["Enabled": true, "Limit": index, "Options": ["A", "B"]] as Fields)
        })
        return ["Version4": ["Daemon": ["Override": processes]]]
    }

    private let overrides = PropertyLocation(path: [.key("Version4"), .key("Daemon"), .key("Override")])

    func testBudgetCountsTheWholeHierarchy() {
        let small: Fields = ["ProgramArguments": ["/usr/bin/true"], "RunAtLoad": true,
                             "KeepAlive": ["PathState": ["/": true]]]
        let known = Set(small.keys)
        XCTAssertEqual(PropertyLayout(small, knownKeys: known), .form)
        XCTAssertEqual(PropertyLayout(fields(count: 1600), knownKeys: known), .browser)
        let combined = small.merging(fields(count: 1600)) { first, _ in first }
        XCTAssertEqual(PropertyLayout(combined, knownKeys: known), .separateExtras)
        XCTAssertFalse(PropertyLayout.needsNavigation(fields(count: 2)))
        XCTAssertTrue(PropertyLayout.needsNavigation(fields(count: 40)))
        XCTAssertTrue(PropertyLayout.needsNavigation(["ProgramArguments": Array(repeating: "arg", count: 8000)]))
        XCTAssertTrue(PropertyLayout.needsNavigation(Dictionary(uniqueKeysWithValues: (0..<1000).map { ("\($0)", $0) })))
        var nested: Any = "value"
        for _ in 0..<90 { nested = [nested] }
        XCTAssertTrue(PropertyLayout.needsNavigation(["Unknown": nested]))
    }

    func testNestedEditPreservesSiblingsAndRejectsRemovedPaths() throws {
        let original = fields(count: 1600)
        var leaf = overrides
        leaf.path += [.key("local.example.1599"), .key("Options"), .index(1)]
        XCTAssertEqual(leaf.value(in: original) as? String, "B")
        let updated = try XCTUnwrap(leaf.replacing(in: original, with: "C"))
        XCTAssertEqual(leaf.value(in: updated) as? String, "C")
        XCTAssertEqual((overrides.value(in: updated) as? Fields)?.count, 1600)
        XCTAssertEqual(leaf.value(in: original) as? String, "B")
        XCTAssertNil(leaf.replacing(in: fields(count: 1), with: "X"))
        leaf.path.append(.index(4))
        XCTAssertNil(leaf.value(in: original))
        XCTAssertNil(leaf.replacing(in: updated, with: "X"))
    }

    @MainActor private func layout<V: View>(_ rootView: V, width: CGFloat,
                                            verify: (NSHostingView<V>, [NSView]) async throws -> Void) async throws {
        _ = NSApplication.shared
        let frame = NSRect(x: 0, y: 0, width: width, height: 740)
        let window = NSWindow(contentRect: frame, styleMask: .borderless, backing: .buffered, defer: false)
        let host = NSHostingView(rootView: rootView)
        host.sizingOptions = []
        window.contentView = host
        host.frame = frame
        host.layoutSubtreeIfNeeded()
        host.display()
        try await Task.sleep(nanoseconds: 80_000_000)
        host.layoutSubtreeIfNeeded()
        host.display()
        func collect(_ view: NSView) -> [NSView] {
            view.subviews.flatMap { [$0] + collect($0) }
        }
        try await verify(host, collect(host))
    }

    @MainActor func testLargeEditorLaysOutOnlyVisibleRows() async throws {
        let sample = fields(count: 1600)
        for readOnly in [true, false] {
            let view = PropertyBrowser(plist: .constant(sample), readOnly: readOnly, addKey: {}, location: overrides)
            try await layout(view, width: readOnly ? 400 : 620) { host, views in
                let scroll = try XCTUnwrap(views.compactMap { $0 as? NSScrollView }.first)
                XCTAssertGreaterThan(scroll.documentView?.frame.height ?? 0, 30_000)
                XCTAssertLessThan(views.filter { $0 is NSTextField }.count, 80)
                if !readOnly { XCTAssertGreaterThan(views.filter { $0 is NSTextField }.count, 1) }
                let document = try XCTUnwrap(scroll.documentView)
                document.scroll(NSPoint(x: 0, y: document.bounds.height - scroll.contentSize.height))
                try await Task.sleep(nanoseconds: 80_000_000)
                host.layoutSubtreeIfNeeded()
                XCTAssertGreaterThan(scroll.contentView.bounds.minY, 20_000)
            }
        }
    }

    @MainActor func testLargeAdditionalMetadataDoesNotReplaceTheJobForm() async throws {
        var sample = fields(count: 1600)
        sample["Label"] = "local.example"
        sample["Program"] = "/usr/bin/true"
        sample["LimitLoadToSessionType"] = ["Aqua", "Background"]
        let editor = StandardEditor(plist: .constant(sample), onSchedule: {}, daemon: false)
        try await layout(editor, width: 580) { _, views in
            let inputs = views.compactMap { $0 as? NSTextField }
            XCTAssertTrue(inputs.contains { $0.stringValue == "local.example" })
            XCTAssertTrue(inputs.contains { $0.stringValue == "/usr/bin/true" })
            XCTAssertLessThan(inputs.count, 40)
        }
    }

    @MainActor func testRestoredLargeSystemFile() async throws {
        let url = URL(fileURLWithPath: "/System/Library/LaunchDaemons/com.apple.jetsamproperties.Mac.plist")
        let fields: Fields
        if let data = try? Data(contentsOf: url),
           let system = try PropertyListSerialization.propertyList(from: data, format: nil) as? Fields,
           PropertyLayout.needsNavigation(system) {
            fields = system
        } else {
            fields = self.fields(count: 1600)
        }
        let job = Service(url: url, domain: .systemDaemon, plist: fields)
        let desk = Desk()
        desk.selected = job
        desk.draft = fields
        desk.jobs = [job]
        desk.ready = true
        desk.applyFilter()
        XCTAssertTrue(job.readOnly)
        XCTAssertTrue(PropertyLayout.needsNavigation(desk.draft))
        try await layout(DetailView(desk: desk, job: job), width: 1100) { host, views in
            XCTAssertGreaterThanOrEqual(views.filter { $0 is NSScrollView }.count, 2)
            let preview = try XCTUnwrap(views.compactMap { $0 as? NSTextView }.first { $0.accessibilityLabel() == L("XML-Vorschau", "XML Preview") })
            XCTAssertEqual(preview.string, desk.xmlText)
            XCTAssertFalse(preview.isEditable)
            XCTAssertLessThan(views.filter { $0 is NSTextField }.count, 20)
            let normal = Service(url: URL(fileURLWithPath: "/sample/local.example.plist"), domain: .user,
                                 plist: ["Label": "local.example", "Program": "/usr/bin/true"])
            for selection in [normal, job, normal, job] {
                desk.selected = selection
                desk.draft = selection.plist
                desk.showsXML.toggle()
                host.rootView = DetailView(desk: desk, job: selection)
                host.layoutSubtreeIfNeeded()
                try await Task.sleep(nanoseconds: 70_000_000)
                host.display()
            }
            XCTAssertEqual(desk.xmlText, Disk.string(fields))
        }
        XCTAssertFalse(desk.dirty)
    }
}
