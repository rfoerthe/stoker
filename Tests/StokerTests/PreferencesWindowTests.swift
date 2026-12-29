import AppKit
import XCTest
@testable import Stoker

final class PreferencesWindowTests: XCTestCase {
    @MainActor private func settle(_ window: NSWindow) async throws {
        for _ in 0..<3 {
            window.layoutIfNeeded()
            window.contentView?.layoutSubtreeIfNeeded()
            window.contentView?.displayIfNeeded()
            try await Task.sleep(nanoseconds: 50_000_000)
        }
    }

    @MainActor func testContentChangesAndScreenLimits() async throws {
        _ = NSApplication.shared
        let suite = "PreferencesTests." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let desk = Desk()
        var updates = 0
        desk.onStatusUpdate = { updates += 1 }
        let window = PreferencesWindow(desk: desk, defaults: defaults)
        defer { window.close() }
        window.center()
        window.appearance = NSAppearance(named: .darkAqua)
        try await settle(window)
        let original = window.frame
        defaults.set("Feste Auswahl", forKey: "session")
        defaults.set(true, forKey: "menuExtra")
        try await settle(window)
        XCTAssertGreaterThan(window.frame.height, original.height)
        if let screen = window.screen, original.maxY - window.frame.height >= screen.visibleFrame.minY {
            XCTAssertEqual(window.frame.maxY, original.maxY, accuracy: 1)
        }
        XCTAssertGreaterThan(updates, 0)
        defaults.set("Letzte Auswahl", forKey: "session")
        try await settle(window)
        XCTAssertEqual(window.frame.height, original.height, accuracy: 1)
        let paths = (0..<180).map { "/sample/path/\($0).plist" }
        defaults.set(paths, forKey: Domain.customAgent.rawValue)
        window.select(.sources)
        try await settle(window)
        let screen = try XCTUnwrap(window.screen ?? NSScreen.main)
        XCTAssertLessThanOrEqual(window.frame.height, screen.visibleFrame.height)
        XCTAssertGreaterThanOrEqual(window.frame.minY, screen.visibleFrame.minY)
        XCTAssertGreaterThan(window.frame.height, original.height)
        let list = try XCTUnwrap(scrollView(in: window.contentView))
        XCTAssertGreaterThan(list.documentView?.frame.height ?? 0, list.contentSize.height)
    }

    @MainActor private func scrollView(in view: NSView?) -> NSScrollView? {
        guard let view else { return nil }
        if let scroll = view as? NSScrollView { return scroll }
        for child in view.subviews {
            if let scroll = scrollView(in: child) { return scroll }
        }
        return nil
    }

    @MainActor func testNativeSettingsWindow() async throws {
        _ = NSApplication.shared
        let suite = "PreferencesTests." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let desk = Desk()
        let window = PreferencesWindow(desk: desk, defaults: defaults)
        window.appearance = NSAppearance(named: .darkAqua)
        window.center()
        let toolbar = try XCTUnwrap(window.toolbar)
        XCTAssertEqual(window.toolbarStyle, .preference)
        XCTAssertFalse(toolbar.allowsUserCustomization)
        XCTAssertEqual(toolbar.displayMode, .iconAndLabel)
        XCTAssertEqual(toolbar.items.map(\.label), PreferencesPage.allCases.map(\.title))
        XCTAssertTrue(toolbar.items.allSatisfy { $0.image != nil })
        XCTAssertEqual(window.page, .general)
        XCTAssertTrue(window.styleMask.contains(.closable))
        XCTAssertFalse(window.styleMask.contains(.resizable))
        XCTAssertFalse(window.styleMask.contains(.miniaturizable))
        var heights = Set<CGFloat>()
        for (page, item) in zip(PreferencesPage.allCases, toolbar.items) {
            let action = try XCTUnwrap(item.action)
            XCTAssertTrue(NSApp.sendAction(action, to: item.target, from: item))
            try await settle(window)
            XCTAssertEqual(window.title, page.title)
            XCTAssertEqual(toolbar.selectedItemIdentifier, page.identifier)
            XCTAssertEqual(window.page, page)
            XCTAssertNil(desk.tool)
            heights.insert(window.frame.height)
            if #available(macOS 15, *), let screen = window.screen {
                let scroll = try XCTUnwrap(scrollView(in: window.contentView))
                let document = try XCTUnwrap(scroll.documentView)
                let chrome = window.frame.height - window.contentLayoutRect.height
                XCTAssertEqual(window.frame.height, min(screen.visibleFrame.height, chrome + ceil(document.frame.height)), accuracy: 1)
            }
        }
        XCTAssertGreaterThanOrEqual(heights.count, 3)
        let other = Desk()
        window.follow(other)
        XCTAssertTrue(window.desk === other)
        XCTAssertEqual(window.page, .sources)
        window.close()
        let restored = PreferencesWindow(desk: other, defaults: defaults)
        defer { restored.close() }
        try await settle(restored)
        XCTAssertEqual(restored.page, .sources)
        XCTAssertEqual(restored.toolbar?.selectedItemIdentifier, PreferencesPage.sources.identifier)
    }
}
