import AppKit
import SwiftUI
import XCTest
@testable import Stoker

final class ScheduleTests: XCTestCase {
    func testCalendarPresetsPreserveValuesWhenOpened() throws {
        let cases: [(ScheduleRule.Frequency, CronSchedule.Record)] = [
            (.everyMinute, [:]),
            (.hourly, ["Minute": 30]),
            (.daily, ["Hour": 9, "Minute": 0]),
            (.weekly, ["Hour": 9, "Minute": 30, "Weekday": 7]),
            (.monthly, ["Day": 31, "Hour": 0, "Minute": 0]),
            (.yearly, ["Day": 29, "Month": 2, "Hour": 23, "Minute": 59]),
            (.custom, ["Month": 9, "Weekday": 0]),
            (.custom, ["Month": 0, "Hour": 3]),
            (.custom, ["Day": 1, "Weekday": 4, "Minute": 5])
        ]
        for (frequency, row) in cases {
            let rule = ScheduleRule(row)
            XCTAssertEqual(rule.frequency, frequency)
            let fields: Fields = ["StartCalendarInterval": row, "RunAtLoad": true]
            let draft = ScheduleDraft(plist: fields)
            let output = try XCTUnwrap(draft.applying(to: fields))
            XCTAssertEqual(output["StartCalendarInterval"] as? CronSchedule.Record, row)
            XCTAssertEqual(output["RunAtLoad"] as? Bool, true)
            XCTAssertNil(output["StartInterval"])
        }
        let rows = cases.map { $0.1 }
        let draft = ScheduleDraft(plist: ["StartCalendarInterval": rows])
        XCTAssertEqual(draft.applying(to: [:])?["StartCalendarInterval"] as? [CronSchedule.Record], rows)
    }

    func testSwitchingFrequencyAndClockOnlyChangesTheDraft() throws {
        let fields: Fields = ["StartCalendarInterval": ["Hour": 9, "Minute": 0], "KeepAlive": true]
        var draft = ScheduleDraft(plist: fields)
        XCTAssertEqual(draft.rules[0].time.timeIntervalSinceReferenceDate, 9 * 3600)
        draft.rules[0].select(.weekly)
        draft.rules[0].record["Weekday"] = 5
        draft.rules[0].time = Date(timeIntervalSinceReferenceDate: 16 * 3600 + 47 * 60)
        XCTAssertEqual(draft.rules[0].record, ["Weekday": 5, "Hour": 16, "Minute": 47])
        draft.rules[0].select(.monthly)
        XCTAssertEqual(draft.rules[0].record, ["Day": 1, "Hour": 16, "Minute": 47])
        draft.rules[0].select(.yearly)
        XCTAssertEqual(draft.rules[0].record["Month"], 1)
        draft.rules[0].select(.hourly)
        XCTAssertEqual(draft.rules[0].record, ["Minute": 47])
        draft.rules[0].select(.everyMinute)
        XCTAssertTrue(draft.rules[0].record.isEmpty)
        draft.rules.removeAll()
        let result = try XCTUnwrap(draft.applying(to: fields))
        XCTAssertNil(result["StartCalendarInterval"])
        XCTAssertEqual(result["KeepAlive"] as? Bool, true)
        XCTAssertEqual(fields["StartCalendarInterval"] as? CronSchedule.Record, ["Hour": 9, "Minute": 0])
    }

    func testIntervalAndCalendarAreIndependent() throws {
        let row: CronSchedule.Record = ["Hour": 9, "Minute": 0]
        let fields: Fields = ["StartInterval": 3600, "StartCalendarInterval": row]
        var draft = ScheduleDraft(plist: fields)
        XCTAssertEqual(draft.interval, "1")
        XCTAssertEqual(draft.unit, 3600)
        draft.interval = "15"
        draft.unit = 60
        XCTAssertEqual(draft.applying(to: fields)?["StartInterval"] as? Int, 900)
        draft.unit = 1
        draft.interval = "1"
        XCTAssertNotNil(draft.note(throttle: 10))
        draft.interval = String(UInt32.max)
        XCTAssertEqual(draft.seconds, Int(UInt32.max))
        for value in ["", "-1", "3,5", "0", "4294967296", "99999999999999999999999"] {
            draft.interval = value
            XCTAssertNotNil(draft.issue)
            XCTAssertNil(draft.applying(to: fields))
        }
        draft.hasInterval = false
        let result = try XCTUnwrap(draft.applying(to: fields))
        XCTAssertNil(result["StartInterval"])
        XCTAssertEqual(result["StartCalendarInterval"] as? CronSchedule.Record, row)
        draft.rules[0].record["Hour"] = 24
        XCTAssertNil(draft.applying(to: fields))
    }

    func testCalendarDayValidationAllowsLeapDayAndIndependentWeekdays() {
        var draft = ScheduleDraft(plist: ["StartCalendarInterval": ["Month": 2, "Day": 30, "Hour": 8, "Minute": 0]])
        XCTAssertNotNil(draft.issue)
        draft.rules[0].record["Day"] = 29
        XCTAssertNil(draft.issue)
        draft.rules[0].record["Day"] = 31
        draft.rules[0].record["Weekday"] = 3
        XCTAssertNil(draft.issue)
        XCTAssertTrue(draft.note(throttle: 10)?.contains(L("oder", " or ")) == true)
        draft.rules[0].record["Month"] = 13
        XCTAssertNotNil(draft.issue)
    }

    func testCronImportDeduplicatesAndReportsInvalidInput() throws {
        var draft = ScheduleDraft(plist: [:])
        XCTAssertEqual(try draft.addCron("0 9 * * 1-5"), 5)
        XCTAssertEqual(try draft.addCron("0 9 * * MON-FRI"), 0)
        XCTAssertEqual(try draft.addCron("0 9 * * 5-6"), 1)
        XCTAssertTrue(draft.rules.allSatisfy { $0.frequency == .weekly })
        XCTAssertThrowsError(try draft.addCron("65 9 * * 1"))
        XCTAssertThrowsError(try draft.addCron("* * 1-31 1-12 *"))
        XCTAssertEqual(draft.rules.count, 6)
    }

    @MainActor func testLargeScheduleKeepsTheNumberOfTimePickersBounded() async throws {
        _ = NSApplication.shared
        let rows = Array(repeating: ["Hour": 9, "Minute": 0], count: 1000)
        let editor = ScheduleEditor(plist: .constant(["StartCalendarInterval": rows]))
        let host = NSHostingView(rootView: editor)
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: host.fittingSize),
                              styleMask: .borderless, backing: .buffered, defer: false)
        window.contentView = host
        for _ in 0..<3 {
            window.setContentSize(host.fittingSize)
            host.layoutSubtreeIfNeeded()
            host.display()
            try await Task.sleep(nanoseconds: 50_000_000)
        }
        func collect(_ view: NSView) -> [NSView] {
            view.subviews.flatMap { [$0] + collect($0) }
        }
        let views = collect(host)
        let scroll = try XCTUnwrap(views.compactMap { $0 as? NSScrollView }.first)
        XCTAssertGreaterThan(scroll.documentView?.bounds.height ?? 0, 20_000)
        XCTAssertLessThan(host.fittingSize.height, 610)
        XCTAssertLessThan(views.filter { $0 is NSDatePicker }.count, 30)
    }
}
