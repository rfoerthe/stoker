import XCTest
@testable import Stoker

final class DomainTests: XCTestCase {
    func testIntervals() throws {
        let days = try CronSchedule.expand("0,30 8-10 * * Mon-Fri")
        XCTAssertEqual(days.count,30)
        XCTAssertEqual(try CronSchedule.expand("* 9 * * *").count,60)
        XCTAssertEqual(try CronSchedule.expand("*/15 * * * *").count,4)
        XCTAssertThrowsError(try CronSchedule.expand("60 7 * * *"))
        XCTAssertThrowsError(try CronSchedule.expand("0 10 * 0 *"))
        XCTAssertEqual(try CronSchedule.expand("@midnight"),[["Minute":0,"Hour":0]])
        let expanded = try CronSchedule.compact(days).flatMap{try CronSchedule.expand($0)}
        XCTAssertEqual(Set(expanded),Set(days))
    }

    func testDirectoryAndWriteGuards() throws {
        let root = URL(fileURLWithPath:#filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("target/debug/tests").appendingPathComponent(UUID().uuidString)
        let plist = root.appendingPathComponent("dienst.plist")
        var p:Fields = ["Label":"de.test","Program":"/usr/bin/true","ProgramArguments":["true","Gruß"],"KeepAlive":["SuccessfulExit":false],"RunAtLoad":true]
        let bytes = try Disk.xml(p)
        try Disk.write(bytes,url:plist,domain:.customAgent,replacing:false)
        defer {try? FileManager.default.removeItem(at:root)}
        XCTAssertThrowsError(try Disk.write(Data(),url:plist,domain:.customAgent,replacing:false))
        XCTAssertThrowsError(try Disk.write(Data(),url:plist,domain:.systemDaemon,replacing:true))
        XCTAssertEqual(try Data(contentsOf:plist),bytes)
        let renamed = root.appendingPathComponent("neu.plist")
        p["Label"] = "de.neu"
        try Disk.write(Disk.xml(p),url:renamed,domain:.customAgent,replacing:false)
        try FileManager.default.removeItem(at:plist)
        let data = try Data(contentsOf:renamed)
        let fields = try XCTUnwrap(try PropertyListSerialization.propertyList(from:data,format:nil) as? Fields)
        XCTAssertEqual(fields["Label"] as? String,"de.neu")
        XCTAssertEqual(fields["ProgramArguments"] as? [String],["true","Gruß"])
        try Disk.write(bytes,url:renamed,domain:.customAgent,replacing:true)
        XCTAssertEqual(try Data(contentsOf:renamed),bytes)
    }

    func testLabelsAndTemplates() throws {
        for name in ["/tmp/demo","../job","  ",".hidden",":","a/b","a\nb"] {XCTAssertThrowsError(try Disk.filename(name))}
        XCTAssertEqual(try Disk.filename("local.job.plist"),"local.job")
        let fields = ["Arguments":["#Label#","/logs/#Label#.txt"]]
        let expanded = Disk.expanded(fields,label:"a&ü") as? [String:[String]]
        XCTAssertEqual(expanded?["Arguments"],["a&ü","/logs/a&ü.txt"])
    }

    func testIndependentState() {
        var job = Service(url:URL(fileURLWithPath:"/example.plist"),domain:.user,plist:["Label":"local","Disabled":true])
        XCTAssertFalse(job.enabled);XCTAssertFalse(job.loaded)
        job.overrideDisabled = false
        XCTAssertTrue(job.enabled);XCTAssertEqual(job.runtime,"Nicht geladen")
        job.loaded = true;job.exitCode = 4
        XCTAssertEqual(job.runtime,"Fehler")
        job.exitCode = -9
        XCTAssertEqual(job.runtime,"Signal")
        job.pid = 14
        XCTAssertEqual(job.runtime,"Läuft")
        job.backgroundDisabled = true
        XCTAssertFalse(job.enabled)
        var filters = Filters()
        filters.file = "Deaktiviert"; filters.override = "Aktiviert"; filters.runtime = "Geladen"
        XCTAssertTrue(filters.match(job,quality:"Gültig",bg:nil))
        filters.background = "Aktiviert"
        XCTAssertFalse(filters.match(job,quality:"Gültig",bg:true))
        job.domain = .systemDaemon
        XCTAssertFalse(Services.canManage(job))
        job.domain = .templates
        XCTAssertFalse(Services.canManage(job))
    }

    func testWarnings() {
        var p:Fields = ["Label":"local.job","Program":"/usr/bin/env","StartInterval":10]
        XCTAssertTrue(Finding.check(p,domain:.user).isEmpty)
        p["StartInterval"] = 9
        XCTAssertEqual(Finding.check(p,domain:.user).first?.severe,false)
        p["StartInterval"] = 0
        XCTAssertEqual(Finding.check(p,domain:.user).first?.severe,true)
        p["StartInterval"] = 60
        p["StartCalendarInterval"] = ["Hour":24]
        XCTAssertEqual(Finding.check(p,domain:.user).first?.severe,true)
    }

    func testUserDataIsStoredInTheStokerFolder() {
        let folder = FileManager.default.homeDirectoryForCurrentUser.path + "/Library/Application Support/Stoker"
        XCTAssertEqual(Domain.templates.directory?.path, folder + "/Templates")
        XCTAssertEqual(HomebrewService.storage.path, folder + "/Homebrew")
    }
}
