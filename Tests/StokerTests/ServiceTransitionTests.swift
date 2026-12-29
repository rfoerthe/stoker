import XCTest
@testable import Stoker

final class ServiceTransitionTests: XCTestCase {
    private func sample(_ name: String, loaded: Bool = false) -> Service {
        Service(url: URL(fileURLWithPath: "/sample/\(name).plist"), domain: .user,
                plist: ["Label": name], loaded: loaded)
    }

    @MainActor func testUnloadKeepsProgressUntilFreshConfirmedStatus() throws {
        let desk = Desk()
        let current = sample("local.example", loaded: true)
        let unloaded = sample("local.example")
        desk.selected = current
        desk.executing = true
        desk.transition = ServiceTransition(.unload, jobs: [current])
        // A refresh begun before the command must never clear the indicator.
        desk.checkTransition(after: [unloaded])
        XCTAssertTrue(desk.busy)
        XCTAssertEqual(desk.progress(for: current), L("Wird entladen …", "Unloading…"))
        desk.executing = false
        desk.checkTransition(after: [current])
        XCTAssertTrue(desk.busy)
        XCTAssertTrue(desk.banner.isEmpty)
        var unknown = unloaded
        unknown.statusKnown = false
        desk.checkTransition(after: [unknown])
        XCTAssertTrue(desk.busy)
        XCTAssertTrue(desk.banner.isEmpty)
        desk.checkTransition(after: [unloaded])
        XCTAssertFalse(desk.busy)
        XCTAssertNil(desk.progress(for: current))
        XCTAssertEqual(desk.banner, L("Dienst entladen", "Service unloaded"))
    }

    @MainActor func testChangingSelectionAndLoadingAnIdleService() {
        let desk = Desk()
        let first = sample("local.first")
        let other = sample("local.second")
        desk.selected = first
        desk.transition = ServiceTransition(.load, jobs: [first])
        XCTAssertEqual(desk.progress(for: first), L("Wird geladen …", "Loading…"))
        XCTAssertNil(desk.progress(for: other))
        XCTAssertNil(desk.progressMessage)
        desk.selected = other
        XCTAssertEqual(desk.progressMessage, L("local.first wird geladen …", "Loading local.first…"))
        desk.checkTransition(after: [sample("local.second", loaded: true)])
        XCTAssertTrue(desk.busy)
        let idle = sample("local.first", loaded: true)
        XCTAssertNil(idle.pid)
        desk.checkTransition(after: [idle, other])
        XCTAssertFalse(desk.busy)
        XCTAssertEqual(desk.choice, other.id)
        XCTAssertEqual(desk.banner, L("Dienst geladen", "Service loaded"))
    }

    @MainActor func testGroupRequiresAllMatchingFilesAndLabels() {
        let a = sample("first", loaded: true), b = sample("second", loaded: true)
        let desk = Desk()
        desk.transition = ServiceTransition(.reload, jobs: [a, b])
        XCTAssertEqual(desk.progressMessage, L("2 Dienste werden neu geladen …", "Reloading 2 services…"))
        var changed = b
        changed.plist["Label"] = "replacement"
        desk.checkTransition(after: [a, changed])
        XCTAssertTrue(desk.busy)
        desk.checkTransition(after: [a, b])
        XCTAssertFalse(desk.busy)
        XCTAssertEqual(desk.banner, L("2 Dienste neu geladen", "2 services reloaded"))
    }

    @MainActor func testMissingStatusTimesOutWithoutClaimingSuccess() {
        let job = sample("example")
        let desk = Desk()
        desk.transition = ServiceTransition(.load, jobs: [job], saving: true)
        for _ in 0..<10 { desk.checkTransition(after: [job]) }
        XCTAssertFalse(desk.busy)
        XCTAssertTrue(desk.banner.contains(L("Gesichert", "Saved")))
        XCTAssertTrue(desk.banner.contains(L("nicht bestätigt", "Waiting for confirmation")))
        XCTAssertNil(ServiceTransition(.pause, jobs: [job]))
        XCTAssertNil(ServiceTransition(.unload, jobs: []))
    }
}
