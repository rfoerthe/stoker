import AppKit
import SwiftUI
import XCTest
@testable import Stoker

final class LoginItemsTests: XCTestCase {
    /// Stands in for System Events, so that no test touches the real login items.
    private final class FakeEvents: @unchecked Sendable {
        var entries: [(name: String, path: String?)]
        var changes: [(script: String, arguments: [String])] = []
        var ignoresChanges = false
        var delay = 0
        private var pending: [(name: String, path: String?)]?

        init(_ entries: [(name: String, path: String?)]) { self.entries = entries }

        func run(_ script: String, _ arguments: [String]) throws -> String {
            if script == LoginItems.readScript {
                if let next = pending {
                    if delay == 0 { entries = next; pending = nil } else { delay -= 1 }
                }
                return entries.map(\.name).joined(separator: "\u{1f}") + "\u{1e}"
                    + entries.map { $0.path ?? "missing value" }.joined(separator: "\u{1f}") + "\n"
            }
            changes.append((script, arguments))
            if ignoresChanges { return "\n" }
            switch script {
            case LoginItems.addScript:
                pending = entries + arguments.map { (URL(fileURLWithPath: $0).deletingPathExtension().lastPathComponent, $0) }
            case LoginItems.removePathScript: pending = entries.filter { $0.path != arguments[0] }
            case LoginItems.removeNameScript: pending = entries.filter { $0.name != arguments[0] }
            default: XCTFail("Unexpected script")
            }
            return "\n"
        }
    }

    private let sample: [(name: String, path: String?)] = [
        ("Finder", "/System/Library/CoreServices/Finder.app"), ("Library", "/Library"),
        ("hosts", "/etc/hosts"), ("Old", "/sample/Old.app"), ("Lost", nil)
    ]

    func testParsingRecognizesKindsAndMissingFiles() throws {
        let items = try LoginItems.read(run: FakeEvents(sample).run)
        XCTAssertEqual(items.map(\.name), ["Finder", "Library", "hosts", "Old", "Lost"])
        XCTAssertEqual(items.map(\.kind), [.app, .folder, .document, .missing, .missing])
        XCTAssertEqual(items[3].path, "/sample/Old.app")
        XCTAssertNil(items[4].path)
        XCTAssertEqual(try LoginItems.parse("\u{1e}\n"), [])
        XCTAssertThrowsError(try LoginItems.parse(""))
        XCTAssertThrowsError(try LoginItems.parse("a\u{1f}b\u{1e}/a\n"))
    }

    func testAddingSkipsKnownFilesAndWaitsForConfirmation() throws {
        let events = FakeEvents(sample)
        events.delay = 2
        var pauses = 0
        let special = "/sample/It's \"new\"; $(x).app"
        let items = try LoginItems.add([URL(fileURLWithPath: "/Library"), URL(fileURLWithPath: special)],
                                       run: events.run, pause: { pauses += 1 })
        XCTAssertEqual(items.last?.path, special)
        XCTAssertEqual(pauses, 2)
        XCTAssertEqual(events.changes.count, 1, "The change must not be repeated while waiting")
        XCTAssertEqual(events.changes[0].arguments, [special])
        XCTAssertFalse(events.changes[0].script.contains("sample"))
        XCTAssertThrowsError(try LoginItems.add([URL(fileURLWithPath: "/Library")], run: events.run, pause: {}))
        XCTAssertEqual(events.changes.count, 1)
    }

    func testAddingRecognizesTheSameFileUnderAnotherPath() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("target/debug/tests").appendingPathComponent(UUID().uuidString)
        let fm = FileManager.default
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }
        let original = root.appendingPathComponent("a.txt"), other = root.appendingPathComponent("b.txt")
        try Data().write(to: original)
        try fm.linkItem(at: original, to: other)
        let events = FakeEvents([("a", original.path)])
        XCTAssertThrowsError(try LoginItems.add([other], run: events.run, pause: {}))
        XCTAssertTrue(events.changes.isEmpty)
    }

    func testRemovingUsesThePathAndRequiresAUniqueNameWithoutOne() throws {
        let events = FakeEvents(sample + [("Finder", "/sample/Finder.app")])
        let items = try LoginItems.read(run: events.run)
        let rest = try LoginItems.remove(items[5], run: events.run, pause: {})
        XCTAssertEqual(rest.map(\.path), sample.map(\.path))
        XCTAssertEqual(events.changes[0].script, LoginItems.removePathScript)
        XCTAssertEqual(events.changes[0].arguments, ["/sample/Finder.app"])

        XCTAssertFalse(try LoginItems.remove(items[4], run: events.run, pause: {}).contains { $0.name == "Lost" })
        XCTAssertEqual(events.changes[1].script, LoginItems.removeNameScript)
        // Already gone: nothing to do.
        _ = try LoginItems.remove(items[4], run: events.run, pause: {})
        XCTAssertEqual(events.changes.count, 2)

        let ambiguous = FakeEvents([("Lost", nil), ("lost", "/sample/lost.app")])
        XCTAssertThrowsError(try LoginItems.remove(LoginItem(name: "Lost", path: nil), run: ambiguous.run, pause: {}))
        XCTAssertTrue(ambiguous.changes.isEmpty)
    }

    func testUnconfirmedChangeIsAnError() throws {
        let events = FakeEvents(sample)
        events.ignoresChanges = true
        XCTAssertThrowsError(try LoginItems.remove(LoginItem(name: "Library", path: "/Library"), run: events.run, pause: {}))
        XCTAssertEqual(events.changes.count, 1)
    }

    func testScriptsCompile() throws {
        for script in [LoginItems.readScript, LoginItems.addScript, LoginItems.removePathScript, LoginItems.removeNameScript] {
            var error: NSDictionary?
            XCTAssertTrue(try XCTUnwrap(NSAppleScript(source: script)).compileAndReturnError(&error), "\(error ?? [:])")
        }
    }

    @MainActor private func settle(_ list: LoginItemList) async throws {
        for _ in 0..<100 where list.working { try await Task.sleep(nanoseconds: 20_000_000) }
        XCTAssertFalse(list.working)
    }

    @MainActor func testListReportsMissingPermissionAndRecovers() async throws {
        let events = FakeEvents(sample)
        var allowed = false
        let list = LoginItemList { script, arguments in
            guard allowed else { throw Problem("execution error: Not authorized to send Apple events to System Events. (-1743)") }
            return try events.run(script, arguments)
        }
        list.refresh()
        try await settle(list)
        XCTAssertTrue(list.denied)
        XCTAssertNil(list.failure)
        allowed = true
        list.refresh()
        try await settle(list)
        XCTAssertFalse(list.denied)
        XCTAssertEqual(list.items.count, 5)
        list.add([URL(fileURLWithPath: "/Library")])
        try await settle(list)
        XCTAssertNotNil(list.failure)
        XCTAssertEqual(list.items.count, 5)
    }

    @MainActor func testPanelShowsEveryEntry() async throws {
        _ = NSApplication.shared
        let list = LoginItemList(run: FakeEvents(sample).run)
        let host = NSHostingView(rootView: LoginItemsPanel(list: list))
        let frame = NSRect(origin: .zero, size: host.fittingSize)
        XCTAssertLessThan(frame.height, 610)
        let window = NSWindow(contentRect: frame, styleMask: .borderless, backing: .buffered, defer: false)
        host.sizingOptions = []
        window.contentView = host
        host.frame = frame
        list.refresh()
        try await settle(list)
        for _ in 0..<3 {
            host.layoutSubtreeIfNeeded()
            host.display()
            try await Task.sleep(nanoseconds: 80_000_000)
        }
        func views(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(views) }
        let table = try XCTUnwrap(views(host).compactMap { $0 as? NSTableView }.first)
        XCTAssertEqual(table.numberOfRows, 5)
    }
}
