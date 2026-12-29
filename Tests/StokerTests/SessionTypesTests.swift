import AppKit
import SwiftUI
import XCTest
@testable import Stoker

final class SessionTypesTests: XCTestCase {
    func testCanonicalSingleAndMultipleValues() throws {
        XCTAssertEqual(SessionTypes.Choice.allCases.map(\.rawValue), ["Aqua", "Background", "LoginWindow"])
        var selection = try XCTUnwrap(SessionTypes("Aqua"))
        XCTAssertEqual(selection.selected, [.aqua])
        selection.set(.loginWindow, enabled: true)
        selection.set(.background, enabled: true)
        selection.set(.loginWindow, enabled: true)
        let data = try Disk.xml([SessionTypes.key: try XCTUnwrap(selection.propertyValue)])
        let decoded = try XCTUnwrap(try PropertyListSerialization.propertyList(from: data, format: nil) as? Fields)
        XCTAssertEqual(decoded[SessionTypes.key] as? [String], ["Aqua", "Background", "LoginWindow"])
        selection.set(.aqua, enabled: false)
        selection.set(.loginWindow, enabled: false)
        selection.set(.background, enabled: false)
        XCTAssertEqual(selection.propertyValue as? String, "Background")
    }

    func testExistingValuesArePreservedUntilRemoved() throws {
        var selection = try XCTUnwrap(SessionTypes(["Background", "StandardIO", "System", "Aqua", "Aqua"]))
        XCTAssertEqual(selection.selected, [.background, .aqua])
        selection.set(.background, enabled: false)
        XCTAssertEqual(selection.propertyValue as? [String], ["Aqua", "StandardIO", "System"])
        selection.removeAdditional(at: 0)
        XCTAssertEqual(selection.propertyValue as? [String], ["Aqua", "System"])
        selection.removeAdditional(at: 0)
        XCTAssertEqual(selection.propertyValue as? String, "Aqua")
        XCTAssertNil(SessionTypes(["Aqua", 4] as [Any]))
        var empty = try XCTUnwrap(SessionTypes([String]()))
        empty.set(.loginWindow, enabled: true)
        XCTAssertEqual(empty.propertyValue as? String, "LoginWindow")
    }

    @MainActor func testCheckboxesUseDraftAndSupportUndo() throws {
        let desk = Desk()
        let p: Fields = ["Label": "local.example", "Program": "/usr/bin/true", SessionTypes.key: "Aqua"]
        desk.selected = Service(url: URL(fileURLWithPath: "/example/local.example.plist"), domain: .user, plist: p)
        desk.draft = p
        let control = SessionTypePicker(plist: desk.editable, daemon: false)
        XCTAssertTrue(control.binding(for: .aqua).wrappedValue)
        XCTAssertFalse(desk.dirty)
        desk.history.beginUndoGrouping()
        control.binding(for: .background).wrappedValue = true
        desk.history.endUndoGrouping()
        XCTAssertEqual(desk.draft[SessionTypes.key] as? [String], ["Aqua", "Background"])
        XCTAssertTrue(desk.dirty)
        desk.history.undo()
        XCTAssertEqual(desk.draft[SessionTypes.key] as? String, "Aqua")
        XCTAssertFalse(desk.dirty)
        desk.history.redo()
        XCTAssertTrue(control.binding(for: .background).wrappedValue)
        XCTAssertEqual(desk.selected?.plist[SessionTypes.key] as? String, "Aqua")
        SessionTypePicker(plist: desk.editable, daemon: true).binding(for: .loginWindow).wrappedValue = true
        XCTAssertFalse(control.binding(for: .loginWindow).wrappedValue)
    }

    @MainActor func testFormDoesNotUseFreeTextOrMutateLegacyValues() throws {
        _ = NSApplication.shared
        let desk = Desk()
        let names = ["Aqua", "Background", "LoginWindow", "StandardIO", "System"]
        let p: Fields = ["Label": "local.example", "Program": "/usr/bin/true", SessionTypes.key: names]
        desk.selected = Service(url: URL(fileURLWithPath: "/example/local.example.plist"), domain: .user, plist: p)
        desk.draft = p
        let frame = NSRect(x: 0, y: 0, width: 530, height: 790)
        let window = NSWindow(contentRect: frame, styleMask: .borderless, backing: .buffered, defer: false)
        let host = NSHostingView(rootView: StandardEditor(plist: desk.editable, onSchedule: {}, daemon: false).background(Color.canvas))
        host.sizingOptions = []
        window.contentView = host
        host.frame = frame
        host.layoutSubtreeIfNeeded()
        host.display()
        func checkFields(_ node: NSView) {
            if let field = node as? NSTextField, field.isEditable {
                XCTAssertFalse(names.contains(field.stringValue))
            }
            node.subviews.forEach(checkFields)
        }
        checkFields(host)
        XCTAssertFalse(desk.dirty)
        XCTAssertEqual(desk.draft[SessionTypes.key] as? [String], names)
    }
}
