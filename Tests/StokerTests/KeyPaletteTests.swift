import AppKit
import SwiftUI
import XCTest
@testable import Stoker

final class KeyPaletteTests: XCTestCase {
    @MainActor func testBatchOnlyAddsAvailableKeysAndClosesOnce() {
        let desk = Desk()
        let original: Fields = ["Label": "local.example", "Program": "/usr/bin/true", "StartInterval": 900]
        desk.selected = Service(url: URL(fileURLWithPath: "/sample/example.plist"), domain: .user, plist: original)
        desk.draft = original
        var shown = true
        let palette = KeyPalette(plist: desk.editable, isPresented: Binding(get: { shown }, set: { shown = $0 }), daemon: false)
        palette.add([])
        palette.add(["Program", "unknown"])
        XCTAssertTrue(shown)
        XCTAssertFalse(desk.dirty)
        desk.history.beginUndoGrouping()
        palette.add(["RunAtLoad", "StartInterval", "StartCalendarInterval", "WatchPaths", "ProgramArguments"])
        desk.history.endUndoGrouping()
        XCTAssertFalse(shown)
        XCTAssertTrue(desk.dirty)
        XCTAssertEqual(desk.draft["StartInterval"] as? Int, 900)
        XCTAssertEqual(desk.draft["StartCalendarInterval"] as? [String: Int], ["Hour": 9, "Minute": 0])
        XCTAssertEqual(desk.draft["ProgramArguments"] as? [String], ["/usr/bin/true"])
        XCTAssertEqual(desk.draft["RunAtLoad"] as? Bool, true)
        XCTAssertEqual(desk.draft["WatchPaths"] as? [String], [])
        palette.add(["KeepAlive"])
        XCTAssertNil(desk.draft["KeepAlive"])
        desk.history.undo()
        XCTAssertTrue(NSDictionary(dictionary: desk.draft).isEqual(to: original))
        XCTAssertFalse(desk.dirty)
        desk.history.redo()
        XCTAssertEqual(desk.draft.count, original.count + 4)
    }

    @MainActor func testCoupledKeysAndDaemonRestrictions() {
        var fields: Fields = [:]
        var shown = true
        let palette = KeyPalette(plist: Binding(get: { fields }, set: { fields = $0 }),
                                 isPresented: Binding(get: { shown }, set: { shown = $0 }), daemon: true)
        palette.add(["Program", "ProgramArguments", "StartInterval", "StartCalendarInterval", SessionTypes.key])
        XCTAssertEqual(fields["Program"] as? String, "")
        XCTAssertEqual(fields["ProgramArguments"] as? [String], [])
        XCTAssertEqual(fields["StartInterval"] as? Int, 60)
        XCTAssertNotNil(fields["StartCalendarInterval"])
        XCTAssertNil(fields[SessionTypes.key])
        XCTAssertFalse(shown)
        fields = ["ProgramArguments": ["/usr/bin/true", "--example"]]
        shown = true
        palette.add(["Program", "KeepAlive"])
        XCTAssertEqual(fields["Program"] as? String, "/usr/bin/true")
        XCTAssertEqual(fields["ProgramArguments"] as? [String], ["/usr/bin/true", "--example"])
        XCTAssertEqual(fields["KeepAlive"] as? Bool, true)
        XCTAssertFalse(shown)
    }
}
