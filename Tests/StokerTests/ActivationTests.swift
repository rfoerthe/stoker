import AppKit
import SwiftUI
import XCTest
@testable import Stoker

final class ActivationTests: XCTestCase {
    private func service(file: Bool = true, system: Bool? = nil) -> Service {
        Service(url: URL(fileURLWithPath: "/sample/local.helper.plist"), domain: .user,
                plist: ["Label": "local.helper", "Program": "/usr/bin/true", "Disabled": !file],
                overrideDisabled: system.map { !$0 })
    }

    @MainActor func testSystemPrecedenceAndEffectiveStatus() {
        let desk = Desk()
        for file in [true, false] {
            for system: Bool? in [nil, true, false] {
                var job = service(file: file, system: system)
                desk.selected = job
                desk.draft = job.plist
                let enabled = system ?? file
                XCTAssertEqual(desk.fileActivation(for: job).wrappedValue, file)
                XCTAssertEqual(job.systemEnabled, enabled)
                XCTAssertEqual(desk.activationStatus(for: job), enabled ? .allowed : .blocked)
                let expected: SystemPolicy = system.map { $0 ? .enabled : .disabled } ?? .inherited
                XCTAssertEqual(job.systemPolicy, expected)
                XCTAssertEqual(desk.systemActivationAction(for: job, choosing: .enabled), system == true ? nil : .enable)
                XCTAssertEqual(desk.systemActivationAction(for: job, choosing: .disabled), system == false ? nil : .disable)
                XCTAssertNil(desk.systemActivationAction(for: job, choosing: .inherited))
                for policy in SystemPolicy.allCases {
                    var filters = Filters()
                    filters.override = policy.rawValue
                    XCTAssertEqual(filters.match(job, quality: "Gültig", bg: nil), expected == policy)
                }
                XCTAssertEqual(job.activationConflict, enabled != file)
                XCTAssertEqual(desk.statusHint(for: job) != nil, enabled != file)
                job.backgroundDisabled = true
                XCTAssertEqual(job.systemEnabled, enabled)
                XCTAssertEqual(desk.activationStatus(for: job), .blocked)
                XCTAssertTrue(desk.statusHint(for: job)?.contains(L("Hintergrundobjekte", "Background Items")) == true)
            }
        }
    }

    @MainActor func testFileSettingEditsOnlyTheDraftAndSupportsUndo() {
        let desk = Desk()
        var job = service()
        job.plist.removeValue(forKey: "Disabled")
        desk.selected = job
        desk.draft = job.plist
        let setting = desk.fileActivation(for: job)
        desk.history.beginUndoGrouping()
        setting.wrappedValue = false
        desk.history.endUndoGrouping()
        XCTAssertTrue(desk.dirty)
        XCTAssertEqual(desk.draft["Disabled"] as? Bool, true)
        XCTAssertTrue(desk.xmlText.contains("<key>Disabled</key>"))
        XCTAssertNil(desk.selected?.plist["Disabled"])
        XCTAssertNil(desk.systemActivationAction(for: job, choosing: .disabled))
        XCTAssertEqual(desk.activationStatus(for: job), .allowed)
        XCTAssertTrue(desk.statusHint(for: job)?.contains(L("Nach dem Sichern", "Saving will block")) == true)
        desk.history.undo()
        XCTAssertFalse(desk.dirty)
        XCTAssertTrue(setting.wrappedValue)
        desk.history.redo()
        setting.wrappedValue = true
        XCTAssertNil(desk.draft["Disabled"])
        XCTAssertFalse(desk.dirty)
    }

    @MainActor func testNoSystemChangesForStaleProtectedOrUnknownServices() {
        let desk = Desk()
        var job = service()
        desk.selected = job
        desk.draft = job.plist
        desk.temporary = true
        XCTAssertEqual(desk.activationStatus(for: job), .draft)
        XCTAssertNil(desk.systemActivationAction(for: job, choosing: .disabled))
        desk.temporary = false
        desk.executing = true
        XCTAssertNil(desk.systemActivationAction(for: job, choosing: .disabled))
        desk.executing = false
        desk.selected?.pid = 35
        XCTAssertNil(desk.systemActivationAction(for: job, choosing: .disabled))
        job.overrideKnown = false
        desk.selected = job
        XCTAssertNil(job.systemPolicy)
        var filters = Filters()
        filters.override = "Keine Vorgabe"
        XCTAssertFalse(filters.match(job, quality: "Gültig", bg: nil))
        XCTAssertEqual(desk.activationStatus(for: job), .unknown)
        XCTAssertNil(desk.systemActivationAction(for: job, choosing: .disabled))
        job.overrideKnown = true
        job.statusKnown = false
        desk.selected = job
        XCTAssertEqual(desk.activationStatus(for: job), .unknown)
        XCTAssertNil(desk.systemActivationAction(for: job, choosing: .disabled))
        job.statusKnown = true
        job.domain = .templates
        desk.selected = job
        XCTAssertEqual(desk.activationStatus(for: job), .template)
        XCTAssertNil(desk.systemActivationAction(for: job, choosing: .disabled))
        job.domain = .systemDaemon
        desk.selected = job
        XCTAssertNil(desk.systemActivationAction(for: job, choosing: .disabled))
        desk.fileActivation(for: job).wrappedValue = false
        XCTAssertFalse(desk.dirty)
    }

    @MainActor func testServiceMenuContainsOnlyRuntimeCommands() {
        _ = NSApplication.shared
        let menu = NSMenu(title: "Dienst")
        menu.addServiceCommands(for: Desk())
        XCTAssertFalse(menu.items.contains { [L("Aktivieren", "Enable"), L("Deaktivieren", "Disable")].contains($0.title) })
        XCTAssertNotNil(menu.item(withTitle: L("Laden", "Load")))
        XCTAssertNotNil(menu.item(withTitle: L("Signal senden …", "Send Signal…")))
    }

    @MainActor func testEditorPickerRequestsConfirmationAndKeepsSavedStateOnCancel() async throws {
        _ = NSApplication.shared
        let desk = Desk()
        let job = service(file: true, system: false)
        desk.selected = job
        desk.draft = job.plist
        var requests: [ServiceAction] = []
        let panel = ActivationPanel(desk: desk, job: job) { requests.append($0) }
        let host = NSHostingView(rootView: panel)
        let bounds = NSRect(x: 0, y: 0, width: 538, height: 160)
        let window = NSWindow(contentRect: bounds, styleMask: .borderless, backing: .buffered, defer: false)
        host.sizingOptions = []
        window.contentView = host
        host.frame = bounds
        func layout() async throws {
            host.layoutSubtreeIfNeeded()
            host.display()
            try await Task.sleep(nanoseconds: 80_000_000)
            host.layoutSubtreeIfNeeded()
        }
        func controls(_ view: NSView) -> [NSView] {
            [view] + view.subviews.flatMap(controls)
        }
        try await layout()
        let views = controls(host)
        let file = try XCTUnwrap(views.compactMap { $0 as? NSSwitch }.first)
        let system = try XCTUnwrap(views.compactMap { $0 as? NSSegmentedControl }.first)
        XCTAssertEqual(file.state, .on)
        XCTAssertEqual(system.segmentCount, 3)
        XCTAssertEqual((0..<3).compactMap { system.label(forSegment: $0) }, [L("Keine Vorgabe", "No Override"), L("Aktiviert", "Enabled"), L("Deaktiviert", "Disabled")])
        XCTAssertFalse(system.isEnabled(forSegment: 0))
        XCTAssertEqual(system.selectedSegment, 2)
        system.selectedSegment = 1
        XCTAssertTrue(system.sendAction(system.action, to: system.target))
        try await layout()
        XCTAssertEqual(requests, [.enable])
        XCTAssertFalse(desk.dirty)
        XCTAssertEqual(system.selectedSegment, 2)
        file.state = .off
        XCTAssertTrue(file.sendAction(file.action, to: file.target))
        try await layout()
        XCTAssertTrue(desk.dirty)
        XCTAssertFalse(system.isEnabled)
        XCTAssertEqual(desk.draft["Disabled"] as? Bool, true)
        XCTAssertEqual(requests, [.enable])

        // An inherited 'on' value must still allow an explicit 'on' override.
        let inherited = service()
        desk.dirty = false
        desk.selected = inherited
        desk.draft = inherited.plist
        host.rootView = ActivationPanel(desk: desk, job: inherited) { requests.append($0) }
        try await layout()
        let choices = try XCTUnwrap(controls(host).compactMap { $0 as? NSSegmentedControl }.first)
        XCTAssertTrue(choices.isEnabled)
        XCTAssertEqual(choices.selectedSegment, 0)
        for index in [1, 2] {
            XCTAssertTrue(choices.isEnabled(forSegment: index))
            choices.selectedSegment = index
            XCTAssertTrue(choices.sendAction(choices.action, to: choices.target))
            try await layout()
            XCTAssertEqual(choices.selectedSegment, 0)
        }
        XCTAssertEqual(requests, [.enable, .enable, .disable])
        XCTAssertNil(desk.selected?.overrideDisabled)
        XCTAssertFalse(desk.dirty)
    }
}
