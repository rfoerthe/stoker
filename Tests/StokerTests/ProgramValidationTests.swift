import XCTest
@testable import Stoker

final class ProgramValidationTests: XCTestCase {
    private func hasError(_ fields: Fields, in domain: Domain) -> Bool {
        Finding.check(fields, domain: domain).contains(where: \.severe)
    }

    func testInstalledPrivilegedHelper() throws {
        let label = "com.pcloud.pcloudfs.Mounter.Helper"
        let plist = URL(fileURLWithPath: "/Library/LaunchDaemons/\(label).plist")
        let path = "/Library/PrivilegedHelperTools/\(label)"
        guard let data = try? Data(contentsOf: plist),
              let attributes = try? FileManager.default.attributesOfItem(atPath: path),
              attributes[.ownerAccountID] as? Int == 0,
              let mode = attributes[.posixPermissions] as? Int, mode & 0o111 == 0o100,
              geteuid() != 0 else { throw XCTSkip("No root-only pCloud helper to compare") }
        var job = try XCTUnwrap(try PropertyListSerialization.propertyList(from: data, format: nil) as? Fields)
        guard job["Program"] as? String == path, job["UserName"] == nil else {
            throw XCTSkip("The installed service uses a different program or account")
        }
        XCTAssertNil(ProgramValidation.check(job, daemon: true))
        XCTAssertFalse(hasError(job, in: .globalDaemon))
        XCTAssertTrue(hasError(job, in: .globalAgent))
        job.removeValue(forKey: "Program")
        job["ProgramArguments"] = [path]
        XCTAssertFalse(hasError(job, in: .globalDaemon))
        job["UserName"] = NSUserName()
        XCTAssertTrue(hasError(job, in: .globalDaemon))
    }

    func testServiceAccountAndInvalidPaths() throws {
        let fm = FileManager.default
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("target/debug/tests").appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }
        let helper = root.appendingPathComponent("helper").path
        let plain = root.appendingPathComponent("plain").path
        XCTAssertTrue(fm.createFile(atPath: helper, contents: Data(), attributes: [.posixPermissions: 0o500]))
        XCTAssertTrue(fm.createFile(atPath: plain, contents: Data(), attributes: [.posixPermissions: 0o400]))

        var job: Fields = ["Label": "local.validation", "Program": helper, "RunAtLoad": true]
        XCTAssertFalse(hasError(job, in: .user))
        XCTAssertFalse(hasError(job, in: .customDaemon))
        job["UserName"] = "nobody"
        XCTAssertTrue(hasError(job, in: .customDaemon))
        job["UserName"] = "root"
        XCTAssertFalse(hasError(job, in: .customDaemon))
        for path in [root.appendingPathComponent("missing").path, root.path, plain] {
            job["Program"] = path
            XCTAssertTrue(hasError(job, in: .globalDaemon), path)
            XCTAssertTrue(hasError(job, in: .user), path)
        }
    }

    func testGroupPermissionsAndSymlinks() throws {
        let fm = FileManager.default
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("target/debug/tests").appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }
        let file = root.appendingPathComponent("helper")
        let link = root.appendingPathComponent("link")
        try Data().write(to: file)
        try fm.setAttributes([.posixPermissions: 0o410], ofItemAtPath: file.path)
        let attributes = try fm.attributesOfItem(atPath: file.path)
        let group = try XCTUnwrap(attributes[.groupOwnerAccountName] as? String)
        try fm.createSymbolicLink(at: link, withDestinationURL: file)
        var job: Fields = ["Label": "local.group", "ProgramArguments": ["link"],
                           "WorkingDirectory": root.path, "UserName": "nobody",
                           "GroupName": group, "InitGroups": false, "RunAtLoad": true]
        XCTAssertNil(ProgramValidation.check(job, daemon: true))
        job["GroupName"] = group == "wheel" ? "staff" : "wheel"
        XCTAssertTrue(hasError(job, in: .systemDaemon))
        job["GroupName"] = group
        try fm.removeItem(at: file)
        XCTAssertTrue(hasError(job, in: .customDaemon))
    }
}
