import AppKit
import XCTest
@testable import Stoker

final class DisplayMenuTests: XCTestCase {
    @MainActor func testDetailCommandsFollowTheSelectedServiceAndKeepTheirShortcuts() throws {
        _ = NSApplication.shared
        let desk = Desk()
        let menu = NSMenu(title: L("Darstellung", "View"))
        menu.addDetailCommands(for: desk)
        var job = Service(url: URL(fileURLWithPath: "/sample/local.job.plist"), domain: .templates,
                          plist: ["Label": "local.job"])
        desk.selected = job
        menu.update()
        for (index, tab) in Tab.allCases.enumerated() {
            let item = try XCTUnwrap(menu.item(withTitle: tab.title))
            XCTAssertEqual(item.keyEquivalent, String(index + 1))
            XCTAssertEqual(item.isEnabled, tab == .form || tab == .chat)
        }
        let assistant = try XCTUnwrap(menu.item(withTitle: L("Assistent", "Assistant")))
        menu.performActionForItem(at: menu.index(of: assistant))
        XCTAssertEqual(desk.tab, .chat)
        job.domain = .user
        desk.selected = job
        menu.update()
        XCTAssertTrue(menu.items.allSatisfy(\.isEnabled))
        let logs = try XCTUnwrap(menu.item(withTitle: L("Protokolle", "Logs")))
        menu.performActionForItem(at: menu.index(of: logs))
        XCTAssertEqual(desk.tab, .logs)
    }

    @MainActor func testAutomaticTabCommandsStayOutOfDisplayMenu() throws {
        let app = NSApplication.shared
        let previousMain = app.mainMenu
        let previousWindows = app.windowsMenu
        defer {
            app.windowsMenu = previousWindows
            app.mainMenu = previousMain
        }
        let controller = StokerApp()
        for titles in [("Tableiste einblenden", "Alle Tabs einblenden"),
                       ("Hide Tab Bar", "Exit Tab Overview")] {
            controller.menus()
            let menu = try XCTUnwrap(app.mainMenu?.item(withTitle: L("Darstellung", "View"))?.submenu)
            XCTAssertTrue(menu.delegate === controller)
            let commands = menu.items.map(\.title)
            XCTAssertTrue(commands.contains(L("Seitenleiste umschalten", "Toggle Sidebar")))
            XCTAssertTrue(commands.contains("Editor"))
            let windows = try XCTUnwrap(app.windowsMenu)
            XCTAssertNil(windows.item(withTitle: L("Neuer Tab", "New Tab")))
            XCTAssertFalse(windows.items.contains { $0.keyEquivalent == "t" && $0.keyEquivalentModifierMask == .command })
            let newWindow = try XCTUnwrap(windows.item(withTitle: L("Neues Fenster", "New Window")))
            XCTAssertEqual(newWindow.keyEquivalent, "t")
            XCTAssertEqual(newWindow.keyEquivalentModifierMask, [.option, .command])

            // Simulate AppKit adding its localized group after window changes.
            menu.insertItem(.separator(), at: 0)
            menu.insertItem(withTitle: titles.0, action: #selector(NSWindow.toggleTabBar(_:)),
                            keyEquivalent: "", at: 0)
            menu.insertItem(withTitle: titles.1, action: #selector(NSWindow.toggleTabOverview(_:)),
                            keyEquivalent: "\\", at: 1)
            menu.delegate?.menuNeedsUpdate?(menu)
            menu.delegate?.menuNeedsUpdate?(menu)
            XCTAssertEqual(menu.items.map(\.title), commands)
            XCTAssertFalse(menu.items.first?.isSeparatorItem == true)
            XCTAssertEqual(menu.indexOfItem(withTarget: nil, andAction: #selector(NSWindow.toggleTabBar(_:))), -1)
            XCTAssertEqual(menu.indexOfItem(withTarget: nil, andAction: #selector(NSWindow.toggleTabOverview(_:))), -1)
        }
    }
}
