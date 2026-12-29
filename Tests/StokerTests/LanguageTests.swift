import AppKit
import SwiftUI
import XCTest
@testable import Stoker

final class LanguageTests: XCTestCase {
    func testSystemDefaultAndExplicitLanguage() {
        XCTAssertEqual(AppLanguage.system.resolved(preferred: ["de-AT", "en-US"]), .german)
        XCTAssertEqual(AppLanguage.system.resolved(preferred: ["en-GB", "de-DE"]), .english)
        XCTAssertEqual(AppLanguage.system.resolved(preferred: ["it", "de-CH"]), .german)
        XCTAssertEqual(AppLanguage.german.resolved(preferred: ["en"]), .german)
        XCTAssertEqual(AppLanguage.english.resolved(preferred: ["de"]), .english)
    }

    @MainActor func testSwitchPreservesServiceDataDraftFiltersAndSelection() throws {
        defer { AppLanguage.apply(.preference()) }
        AppLanguage.apply(.german)
        let fields: Fields = ["Label":"local.Dienste", "Program":"/usr/bin/true", "Comment":"Vorlage"]
        let job = Service(url: URL(fileURLWithPath: "/sample/local.Dienste.plist"), domain: .user,
                          plist: fields, loaded: true, pid: 123)
        let desk = Desk()
        desk.jobs = [job]
        desk.selected = job
        desk.draft = fields
        desk.filters.runtime = "Läuft"
        desk.applyFilter()
        desk.history.beginUndoGrouping()
        desk.editable.wrappedValue["Comment"] = "Eigene Änderungen"
        desk.history.endUndoGrouping()
        let xml = desk.xmlText
        let group = try XCTUnwrap(desk.groups.first)
        let invalid = try XCTUnwrap(CronFile.parse("0 25 * * * /usr/bin/true", system: false, existing: []).first)
        let term = try XCTUnwrap(ProcessSignal.matching("15").first)
        XCTAssertEqual(invalid.title, "Zeile 1")
        XCTAssertTrue(invalid.issue?.contains("Stunde") == true)
        XCTAssertEqual(term.summary, "Beenden anfordern")
        XCTAssertEqual(group.title, "Benutzeragenten")
        let topics = HelpTopic.allCases.map(\.title)
        AppLanguage.apply(.english)
        desk.applyFilter()
        XCTAssertEqual(group.title, "User Agents")
        XCTAssertEqual(desk.groups.first?.id, group.id)
        XCTAssertEqual(desk.visible.map(\.id), [job.id])
        XCTAssertEqual(desk.choice, job.id)
        XCTAssertEqual(desk.xmlText, xml)
        XCTAssertTrue(desk.dirty)
        XCTAssertEqual(job.statusText, preferences.bool(forKey:"showPid") ? "PID 123" : "Running")
        XCTAssertEqual(Tab.allCases.map(\.title), ["Editor", "Status", "Logs", "Assistant"])
        XCTAssertEqual(SystemPolicy.allCases.map(\.title), ["No Override", "Enabled", "Disabled"])
        XCTAssertEqual(HelpTopic.run.title, "Runtime and Status")
        XCTAssertEqual(HelpTopic.allCases.map(\.title).count, topics.count)
        XCTAssertEqual(HelpTopic.edit.title, "Editing Services")
        XCTAssertEqual(term.summary, "Request termination")
        XCTAssertEqual(invalid.title, "Line 1")
        XCTAssertTrue(invalid.issue?.contains("Hour") == true)
        XCTAssertEqual(ServiceAction.reload.title, "Reload")
        XCTAssertEqual(ServiceAction.restart.title, "Restart")
        XCTAssertEqual(SavePrompt(job: job, start: false).applyTitle, "Save and Reload")
        desk.history.undo()
        XCTAssertFalse(desk.dirty)
        XCTAssertEqual(desk.draft["Comment"] as? String, "Vorlage")
        AppLanguage.apply(.german)
        XCTAssertEqual(HelpTopic.allCases.map(\.title), topics)
        XCTAssertEqual(job.runtimeTitle, "Läuft")
    }

    @MainActor func testGeneralSettingsSwitchesOpenHelpAndToolbar() async throws {
        _ = NSApplication.shared
        let suite = "LanguageTests." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer {
            defaults.removePersistentDomain(forName: suite)
            AppLanguage.apply(.preference())
        }
        XCTAssertEqual(AppLanguage.preference(in: defaults), .system)
        defaults.set("de", forKey: AppLanguage.preferenceKey)
        AppLanguage.apply(.preference(in: defaults))
        let settings = PreferencesWindow(desk: Desk(), defaults: defaults)
        let frame = NSRect(x: 0, y: 0, width: 692, height: 515)
        let window = NSWindow(contentRect: frame, styleMask: .borderless, backing: .buffered, defer: false)
        let host = NSHostingView(rootView: HelpPanel(topic: .run))
        window.contentView = host
        defer { settings.close() }
        func settle() async throws {
            for _ in 0..<3 {
                settings.layoutIfNeeded()
                settings.contentView?.layoutSubtreeIfNeeded()
                host.layoutSubtreeIfNeeded()
                host.display()
                try await Task.sleep(nanoseconds: 50_000_000)
            }
        }
        func labels(_ view: NSView) -> [String] {
            if let picker = view as? NSSegmentedControl {
                return (0..<picker.segmentCount).compactMap { picker.label(forSegment: $0) }
            }
            return view.subviews.flatMap(labels)
        }
        try await settle()
        XCTAssertEqual(settings.title, "Allgemein")
        XCTAssertTrue(labels(host).contains("Aktiviert"))
        defaults.set("en", forKey: AppLanguage.preferenceKey)
        try await settle()
        XCTAssertEqual(AppLanguage.preference(in: defaults), .english)
        XCTAssertEqual(settings.title, "General")
        XCTAssertEqual(settings.toolbar?.items.map(\.label), ["General", "Appearance", "Monitoring", "Updates", "Custom Services"])
        XCTAssertTrue(labels(host).contains("Enabled"))
        XCTAssertFalse(labels(host).contains("Aktiviert"))
        defaults.set("de", forKey: AppLanguage.preferenceKey)
        try await settle()
        XCTAssertEqual(settings.title, "Allgemein")
        XCTAssertTrue(labels(host).contains("Aktiviert"))
        defaults.removeObject(forKey: AppLanguage.preferenceKey)
        try await settle()
        XCTAssertEqual(AppLanguage.preference(in: defaults), .system)
    }
}
