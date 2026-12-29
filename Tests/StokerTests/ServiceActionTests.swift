import AppKit
import XCTest
@testable import Stoker

final class ServiceActionTests: XCTestCase {
    private func service(_ id: String = "example", enabled: Bool = true, loaded: Bool = false, pid: Int? = nil) -> Service {
        Service(url: URL(fileURLWithPath: "/sample/\(id).plist"), domain: .user,
                plist: ["Label": "local.\(id)", "Program": "/usr/bin/true", "Disabled": !enabled],
                loaded: loaded, pid: pid)
    }

    @MainActor func testPauseShortcutTracksTheDisplayedProcess() throws {
        let desk = Desk()
        let running = service(loaded: true, pid: 47240)
        desk.selected = running
        XCTAssertEqual(running.pauseAction, .pause)
        XCTAssertTrue(desk.canTogglePause(for: running))

        desk.selected?.paused = true
        let paused = try XCTUnwrap(desk.selected)
        XCTAssertEqual(paused.pauseAction, .resume)
        XCTAssertTrue(desk.canTogglePause(for: paused))
        XCTAssertFalse(desk.canTogglePause(for: running))
        desk.selected?.pid = 47241
        XCTAssertFalse(desk.canTogglePause(for: paused))
        desk.selected = service("another", loaded: true, pid: 47240)
        XCTAssertFalse(desk.canTogglePause(for: running))
    }

    @MainActor func testPauseShortcutRespectsServiceRestrictions() {
        let desk = Desk()
        let running = service(loaded: true, pid: 47240)
        for pid: Int? in [nil, 0, -1] {
            let idle = service(loaded: true, pid: pid)
            desk.selected = idle
            XCTAssertFalse(desk.canTogglePause(for: idle))
        }
        var protected = running
        protected.domain = .systemDaemon
        desk.selected = protected
        XCTAssertFalse(desk.canTogglePause(for: protected))
        desk.selected = running
        desk.dirty = true
        XCTAssertFalse(desk.canTogglePause(for: running))
        desk.dirty = false
        desk.executing = true
        XCTAssertFalse(desk.canTogglePause(for: running))
        desk.executing = false
        desk.openSignalDialog()
        XCTAssertFalse(desk.canTogglePause(for: running))
        desk.tool = nil
        XCTAssertTrue(desk.canTogglePause(for: running))
    }

    func testActivationAndLoadStatusAreIndependent() {
        for enabled in [false, true] {
            for loaded in [false, true] {
                let job = service(enabled: enabled, loaded: loaded)
                XCTAssertEqual(job.restriction(for: .load) == nil, enabled && !loaded)
                XCTAssertEqual(job.restriction(for: .unload) == nil, loaded)
                XCTAssertEqual(job.restriction(for: .reload) == nil, enabled && loaded)
                XCTAssertEqual(job.restriction(for: .start) == nil, enabled)
                for action: ServiceAction in [.stop, .restart, .pause, .resume] {
                    XCTAssertNotNil(job.restriction(for: action))
                }
            }
        }
        var running = service(loaded: true, pid: 123)
        XCTAssertNotNil(running.restriction(for: .start))
        XCTAssertNil(running.restriction(for: .restart))
        XCTAssertNil(running.restriction(for: .pause))
        XCTAssertNotNil(running.restriction(for: .resume))
        running.paused = true
        XCTAssertNil(running.restriction(for: .resume))
        XCTAssertNotNil(running.restriction(for: .pause))
        running.overrideDisabled = true
        XCTAssertNil(running.restriction(for: .stop))
        XCTAssertNil(running.restriction(for: .unload))
        XCTAssertNotNil(running.restriction(for: .restart))
    }

    func testSystemAndBackgroundRestrictions() {
        var job = service(enabled: false)
        job.overrideDisabled = false
        XCTAssertNil(job.restriction(for: .load))
        XCTAssertNotNil(job.restriction(for: .enable))
        XCTAssertNil(job.restriction(for: .disable))
        XCTAssertEqual(SavePrompt(job: job, start: false).choices, [.only])
        job.backgroundDisabled = true
        XCTAssertNotNil(job.restriction(for: .load))
        XCTAssertNotNil(job.restriction(for: .start))
        job.backgroundDisabled = nil
        job.overrideDisabled = true
        XCTAssertNotNil(job.restriction(for: .disable))
        XCTAssertNil(job.restriction(for: .enable))
        job.statusKnown = false
        XCTAssertNotNil(job.restriction(for: .load))
        XCTAssertNotNil(job.restriction(for: .unload))
        XCTAssertEqual(SavePrompt(job: job, start: false).choices, [.only])
        for domain: Domain in [.systemDaemon, .templates] {
            job.domain = domain
            XCTAssertTrue(ServiceAction.allCases.allSatisfy { job.restriction(for: $0) != nil })
        }
    }

    @MainActor func testDraftAndGroupCheckCurrentStateBeforeActing() throws {
        let desk = Desk()
        let current = service("first")
        let second = service("second")
        let third = service("third", enabled: false)
        desk.jobs = [current, second, third]
        desk.selected = current
        desk.draft = current.plist
        XCTAssertTrue(desk.canRun(.start))
        desk.editable.wrappedValue["Disabled"] = true
        XCTAssertFalse(desk.canRun(.start))
        XCTAssertFalse(desk.canRun(.load))
        XCTAssertNotNil(desk.statusHint(for: current))
        XCTAssertEqual(desk.groupTargets(.start, in: desk.jobs).map(\.id), [second.id])
        desk.jobs[1].loaded = true
        XCTAssertFalse(desk.jobs[1].matchesStatus(of: second))
        XCTAssertTrue(desk.groupTargets(.load, in: [second, third]).isEmpty)
        desk.selected?.loaded = true
        desk.selected?.pid = 123
        XCTAssertTrue(desk.canRun(.stop))
        XCTAssertTrue(desk.canRun(.unload))
        XCTAssertFalse(desk.canRun(.restart))
        let pending = desk.pendingService(try XCTUnwrap(desk.selected))
        XCTAssertEqual(SavePrompt(job: pending, start: false).choices, [.only, .unload])
        desk.executing = true
        XCTAssertTrue(ServiceAction.allCases.allSatisfy { !desk.canRun($0) })
    }

    func testTransitionVerifiesSaveAndUnload() throws {
        var job = service(enabled: false, loaded: true)
        let action = try XCTUnwrap(SaveMode.unload.transition(for: job))
        var transition = try XCTUnwrap(ServiceTransition(action, jobs: [job], saving: true))
        guard case .waiting = transition.observe([job], now: 0) else { return XCTFail() }
        job.loaded = false
        guard case .confirmed = transition.observe([job], now: 1) else { return XCTFail() }
        XCTAssertTrue(transition.success.contains(L("entladen", "unloaded")))
    }
}
