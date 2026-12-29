import AppKit
import SwiftUI
import XCTest
@testable import Stoker

final class CronPanelTests: XCTestCase {
    private let input = """
    # Beispiel
    SHELL=/bin/zsh
    LANG=de_DE.UTF-8
    0 9 * * 1-5 alex /usr/bin/true >> /tmp/out
    @daily anna echo 'Hallo'
    60 8 * * * alex /usr/bin/false
    """

    func testFilteringAndSelectionExcludeInvalidEntries() throws {
        let items = CronFile.parse(input, system: true, existing: ["local.crontab.1"])
        XCTAssertEqual(items.count, 3)
        XCTAssertEqual(items[0].title, "local.crontab.2")
        XCTAssertEqual(items[0].user, "alex")
        XCTAssertEqual(items[2].title, L("Zeile 6", "Line 6"))
        XCTAssertNotNil(items[2].issue)
        var selection = CronSelection(items)
        selection.query = " ALEX "
        XCTAssertEqual(selection.visible.count, 2)
        selection.selectVisible()
        selection.setMarked(true, id: items[2].id)
        XCTAssertEqual(selection.marked, [items[0].id])
        selection.query = "Hallo"
        selection.selectVisible()
        selection.query = ""
        selection.checkedOnly = true
        XCTAssertEqual(selection.visible.map(\.id), [items[0].id, items[1].id])
        selection.setMarked(false, id: items[0].id)
        XCTAssertEqual(selection.selected.map(\.id), [items[1].id])
        selection.setMarked(false, id: items[1].id)
        XCTAssertFalse(selection.checkedOnly)
        XCTAssertEqual(selection.visible.count, 3)
    }

    func testImportOptionsBelongToTheirEntryAndIgnoreStaleChanges() throws {
        var selection = CronSelection(CronFile.parse(input, system: true, existing: []))
        selection.selectVisible()
        let first = try XCTUnwrap(selection.selected.first)
        XCTAssertEqual(first.output["StandardOutPath"] as? String, "/tmp/out")
        XCTAssertEqual(CronSchedule.records(in: first.output).count, 5)
        selection.query = "anna"
        let second = try XCTUnwrap(selection.visible.first)
        XCTAssertTrue(second.shellRequired)
        selection.update(second.id) { $0.included.remove("SHELL") }
        selection.update(first.id) { $0.shell = true }
        let jobs = selection.selected.map(\.output)
        XCTAssertEqual(jobs.count, 2)
        XCTAssertEqual(jobs[0]["ProgramArguments"] as? [String], ["/bin/zsh", "-c", first.command])
        XCTAssertNil(jobs[0]["StandardOutPath"])
        XCTAssertEqual(jobs[1]["ProgramArguments"] as? [String], ["/bin/sh", "-c", second.command])
        XCTAssertEqual(jobs[1]["EnvironmentVariables"] as? [String: String], ["LANG":"de_DE.UTF-8"])
        selection = CronSelection(CronFile.parse("@reboot /usr/bin/true", system: false, existing: []))
        selection.update(first.id) { $0.shell = true }
        selection.setMarked(true, id: first.id)
        XCTAssertTrue(selection.selected.isEmpty)
        XCTAssertFalse(try XCTUnwrap(selection.items.first).shell)
    }

    private func exportFolder() throws -> URL {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("target/debug/tests").appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        return root
    }

    func testExportMatchesEachUserPreviewAndPreservesExistingFiles() throws {
        let root = try exportFolder()
        defer { try? FileManager.default.removeItem(at: root) }
        var selection = CronSelection.forExport([
            ["Label":"job.10", "Program":"/usr/bin/true", "UserName":"alex", "RunAtLoad":true],
            ["Label":"job.2", "Program":"/usr/bin/true", "UserName":"alex", "StartCalendarInterval":["Minute": 30]],
            ["Label":"other", "Program":"/usr/bin/false", "UserName":"anna", "RunAtLoad":true],
            ["Label":"invalid", "Program":"/usr/bin/false", "UserName":"anna", "KeepAlive":true]
        ])
        selection.selectVisible()
        XCTAssertEqual(selection.selected.map(\.title), ["job.2", "job.10", "other"])
        let files = CronFile.exports(for: selection.selected)
        XCTAssertEqual(files.map(\.filename), ["crontab_alex", "crontab_anna"])
        XCTAssertEqual(files[0].text, "# job.2\n30 * * * * /usr/bin/true\n\n# job.10\n@reboot /usr/bin/true\n")
        XCTAssertEqual(files[1].text, "# other\n@reboot /usr/bin/false\n")
        let single = root.appendingPathComponent("my-crontab")
        try CronFile.write([files[0]], to: single)
        XCTAssertEqual(try String(contentsOf: single, encoding: .utf8), files[0].text)
        try CronFile.write(files, to: root)
        for file in files {
            XCTAssertEqual(try String(contentsOf: root.appendingPathComponent(file.filename), encoding: .utf8), file.text)
        }
        XCTAssertThrowsError(try CronFile.write(files, to: root))
        selection.clearSelection()
        XCTAssertTrue(CronFile.exports(for: selection.selected).isEmpty)
    }

    func testAmbiguousFilenamesAreRejectedBeforeWriting() throws {
        let root = try exportFolder()
        defer { try? FileManager.default.removeItem(at: root) }
        let items = ["a+b", "a_b"].map { user in
            CronFile.exportItem(["Label":"cron", "Program":"/usr/bin/true", "UserName":user, "RunAtLoad":true])
        }
        XCTAssertThrowsError(try CronFile.write(CronFile.exports(for: items), to: root))
        XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: root.path).isEmpty)
    }

    @MainActor func testSwitchingModesKeepsInputAndFiltersSeparate() async throws {
        _ = NSApplication.shared
        let jobs: [Fields] = [["Label":"job", "Program":"/usr/bin/true", "RunAtLoad":true]]
        let host = NSHostingView(rootView: CronPanel(jobs: jobs) { _ in XCTFail("Unexpected import") })
        let frame = NSRect(origin: .zero, size: host.fittingSize)
        XCTAssertLessThan(frame.width, 1040)
        XCTAssertLessThan(frame.height, 610)
        let window = NSWindow(contentRect: frame, styleMask: .borderless, backing: .buffered, defer: false)
        host.sizingOptions = []
        window.contentView = host
        host.frame = frame
        func layout() async throws {
            host.layoutSubtreeIfNeeded()
            host.display()
            try await Task.sleep(nanoseconds: 80_000_000)
            host.layoutSubtreeIfNeeded()
        }
        func controls(_ view: NSView) -> [NSView] {
            [view] + view.subviews.flatMap(controls)
        }
        func editor() throws -> NSTextView {
            try XCTUnwrap(controls(host).compactMap { $0 as? NSTextView }.first { $0.isEditable && !$0.isFieldEditor })
        }
        func search() throws -> NSSearchField {
            try XCTUnwrap(controls(host).compactMap { $0 as? NSSearchField }.first)
        }
        try await layout()
        let mode = try XCTUnwrap(controls(host).compactMap { $0 as? NSSegmentedControl }.first)
        XCTAssertEqual(mode.label(forSegment: 0), L("Importieren", "Import"))
        XCTAssertEqual(mode.label(forSegment: 1), L("Exportieren", "Export"))
        let text = try editor()
        text.string = "@daily /usr/bin/true"
        text.didChangeText()
        try await layout()
        let field = try search()
        field.stringValue = "daily"
        field.delegate?.controlTextDidChange?(Notification(name: NSControl.textDidChangeNotification, object: field))
        try await layout()
        mode.selectedSegment = 1
        XCTAssertTrue(mode.sendAction(mode.action, to: mode.target))
        try await layout()
        XCTAssertEqual(try search().stringValue, "")
        mode.selectedSegment = 0
        XCTAssertTrue(mode.sendAction(mode.action, to: mode.target))
        try await layout()
        XCTAssertEqual(try editor().string, "@daily /usr/bin/true")
        XCTAssertEqual(try search().stringValue, "daily")
    }
}
