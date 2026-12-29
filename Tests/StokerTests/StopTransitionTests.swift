import XCTest
@testable import Stoker

final class StopTransitionTests: XCTestCase {
    private func sample(_ pid: Int?, label: String = "local.helper") -> Service {
        Service(url: URL(fileURLWithPath: "/sample/\(label).plist"), domain: .globalDaemon,
                plist: ["Label": label, "RunAtLoad": true, "KeepAlive": false, "MachServices": [label: true]],
                loaded: true, pid: pid)
    }

    @MainActor func testStopWaitsForExitAndConfirmsLoadedIdleJob() {
        let job = sample(8707)
        let desk = Desk()
        desk.selected = job
        desk.transition = ServiceTransition(.stop, jobs: [job])
        desk.executing = true
        desk.checkTransition(after: [sample(nil)], now: 1)
        XCTAssertTrue(desk.busy)
        XCTAssertEqual(desk.progress(for: job), L("Wird gestoppt …", "Stopping…"))
        desk.executing = false
        // Time spent approving a system action does not count towards the exit timeout.
        desk.checkTransition(after: [job], now: 22)
        desk.checkTransition(after: [job], now: 27)
        XCTAssertTrue(desk.busy)
        XCTAssertTrue(desk.banner.isEmpty)
        desk.checkTransition(after: [sample(nil)], now: 28)
        XCTAssertTrue(desk.busy)
        desk.checkTransition(after: [sample(nil)], now: 29)
        XCTAssertFalse(desk.busy)
        XCTAssertEqual(desk.banner, L("Prozess gestoppt", "Process stopped"))
        XCTAssertNil(desk.stopNotice)
    }

    @MainActor func testReplacementDoesNotCountAsStoppedOrTriggerAnotherCommand() {
        let desk = Desk()
        desk.transition = ServiceTransition(.stop, jobs: [sample(8707)])
        desk.checkTransition(after: [sample(nil)], now: 1)
        desk.checkTransition(after: [sample(9000)], now: 2)
        XCTAssertFalse(desk.busy)
        XCTAssertTrue(desk.banner.isEmpty)
        XCTAssertEqual(desk.stopNotice?.title, L("Dienst läuft wieder", "Service Restarted"))
        XCTAssertEqual(desk.stopNotice?.job?.pid, 9000)
        XCTAssertTrue(desk.stopNotice?.detail.contains("8707 → 9000") == true)
    }

    @MainActor func testSameProcessAfterExitTimeoutIsNotSuccess() {
        let desk = Desk()
        var job = sample(8707)
        job.plist["ExitTimeOut"] = 20
        desk.transition = ServiceTransition(.stop, jobs: [job])
        desk.checkTransition(after: [job], now: 1)
        desk.checkTransition(after: [job], now: 21)
        XCTAssertTrue(desk.busy)
        desk.checkTransition(after: [job], now: 26)
        XCTAssertFalse(desk.busy)
        XCTAssertTrue(desk.banner.isEmpty)
        XCTAssertEqual(desk.stopNotice?.title, L("Dienst läuft weiter", "Service Still Running"))
        XCTAssertEqual(desk.stopNotice?.job?.pid, 8707)
    }

    @MainActor func testUnknownStatusAndOtherServicesCannotConfirmStop() {
        let desk = Desk()
        let job = sample(8707)
        var unknown = sample(nil)
        unknown.statusKnown = false
        var renamed = sample(nil)
        renamed.plist["Label"] = "local.changed"
        desk.transition = ServiceTransition(.stop, jobs: [job])
        desk.checkTransition(after: [sample(nil, label: "different")], now: 0)
        desk.checkTransition(after: [renamed], now: 1)
        desk.checkTransition(after: [unknown], now: 30)
        XCTAssertFalse(desk.busy)
        XCTAssertEqual(desk.stopNotice?.title, L("Stopp nicht bestätigt", "Stop Not Confirmed"))
        XCTAssertNil(desk.stopNotice?.job)
        XCTAssertTrue(desk.banner.isEmpty)
        XCTAssertNil(ServiceTransition(.stop, jobs: [sample(nil)]))
    }

    @MainActor func testGroupReportsOnlyRemainingJobs() {
        let desk = Desk()
        let first = sample(8707)
        let other = sample(12, label: "other")
        desk.transition = ServiceTransition(.stop, jobs: [first, other])
        desk.checkTransition(after: [sample(nil), other], now: 0)
        desk.checkTransition(after: [sample(nil), other], now: 10)
        XCTAssertFalse(desk.busy)
        XCTAssertTrue(desk.stopNotice?.detail.contains("other") == true)
        XCTAssertFalse(desk.stopNotice?.detail.contains(first.label) == true)
        XCTAssertNil(desk.stopNotice?.job)
    }

    @MainActor func testExpectedStopSignalIsNotDisplayedAsCrash() throws {
        let desk = Desk()
        var idle = sample(nil)
        idle.exitCode = -9
        XCTAssertEqual(idle.runtime, "Signal")
        desk.transition = ServiceTransition(.stop, jobs: [sample(8707)])
        desk.jobs = desk.markingRequestedStops(in: [idle])
        desk.transition = nil
        let stopped = try XCTUnwrap(desk.markingRequestedStops(in: [idle]).first)
        XCTAssertEqual(stopped.statusText, L("Gestoppt", "Stopped"))
        XCTAssertEqual(stopped.exitCode, -9)
        XCTAssertTrue(stopped.loaded)
        desk.jobs = desk.markingRequestedStops(in: [sample(9123)])
        XCTAssertEqual(desk.jobs.first?.runtime, "Läuft")
        XCTAssertEqual(desk.markingRequestedStops(in: [idle]).first?.runtime, "Signal")
    }
}
