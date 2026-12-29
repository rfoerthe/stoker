import AppKit
import SwiftUI
import XCTest
@testable import Stoker

final class ServiceHelpTests: XCTestCase {
    @MainActor private func render<V: View>(_ rootView: V, width: Int, height: Int) async throws -> [NSView] {
        _ = NSApplication.shared
        let frame = NSRect(x: 0, y: 0, width: width, height: height)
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
        return collect(host)
    }

    @MainActor func testEveryDomainHasAScrollableHelpEntry() async throws {
        for domain in Domain.allCases {
            XCTAssertFalse(domain.helpDescription.isEmpty)
            if domain != .customAgent && domain != .customDaemon { XCTAssertNotNil(domain.helpLocation) }
        }
        let views = try await render(HelpPanel(topic: .services), width: 692, height: 515)
        let scroll = try XCTUnwrap(views.compactMap { $0 as? NSScrollView }.first)
        XCTAssertGreaterThan(scroll.documentView?.bounds.height ?? 0, 1000)
    }

    @MainActor func testHelpOpensWithAnIntroduction() async throws {
        XCTAssertEqual(HelpTopic.allCases.first, .about)
        XCTAssertEqual(HelpPanel().topic, .about)
        XCTAssertEqual(HelpTopic.about.title, L("Was ist Stoker?", "What Is Stoker?"))
    }

    @MainActor func testStatusHelpOffersIndependentActivationAndLoadChoices() async throws {
        let views = try await render(HelpPanel(topic: .run), width: 692, height: 515)
        let controls = views.compactMap { $0 as? NSSegmentedControl }
        let activation = try XCTUnwrap(controls.first { $0.label(forSegment: 0) == L("Aktiviert", "Enabled") })
        let loading = try XCTUnwrap(controls.first { $0.label(forSegment: 0) == L("Geladen", "Loaded") })
        XCTAssertEqual(activation.label(forSegment: 1), L("Deaktiviert", "Disabled"))
        XCTAssertEqual(loading.label(forSegment: 1), L("Entladen", "Unloaded"))
        XCTAssertEqual(activation.selectedSegment, 0)
        XCTAssertEqual(loading.selectedSegment, 1)
        XCTAssertTrue(activation.isEnabled && loading.isEnabled)
    }

    @MainActor func testHomebrewEditorAndPreview() async throws {
        let prefix = URL(fileURLWithPath: "/sample/homebrew")
        let file = prefix.appendingPathComponent("opt/example/sh.brew.example.plist")
        let fields: Fields = ["Label":"sh.brew.example", "ProgramArguments":["/usr/bin/true", "--example"],
                              "KeepAlive":true, "RunAtLoad":true, "LimitLoadToSessionType":"Aqua"]
        let brew = try XCTUnwrap(HomebrewService(source: file, prefix: prefix, label: "sh.brew.example",
                                               storage: prefix.appendingPathComponent("Storage")))
        let job = brew.definition(package: fields, agent: nil)
        let desk = Desk()
        desk.selected = job
        desk.draft = fields
        let views = try await render(DetailView(desk: desk, job: job), width: 1020, height: 735)
        let inputs = views.compactMap { $0 as? NSTextField }.filter { $0.isEditable && $0.isEnabled }
        XCTAssertTrue(inputs.contains { $0.stringValue == "/usr/bin/true" })
        XCTAssertFalse(inputs.contains { $0.stringValue == job.label })
        XCTAssertTrue(views.compactMap { $0 as? NSTextView }.contains { $0.string == desk.xmlText })
    }
}
