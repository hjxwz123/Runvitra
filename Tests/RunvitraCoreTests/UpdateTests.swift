import XCTest
@testable import RunvitraCore

final class AppVersionTests: XCTestCase {
    func testParsing() {
        XCTAssertEqual(AppVersion("v1.2.3")?.numbers, [1, 2, 3])
        XCTAssertEqual(AppVersion("0.1")?.numbers, [0, 1])
        XCTAssertEqual(AppVersion("1.2.3-beta.2")?.prerelease, "beta.2")
        XCTAssertEqual(AppVersion("1.2.3+45")?.numbers, [1, 2, 3])
        XCTAssertNil(AppVersion(""))
        XCTAssertNil(AppVersion("latest"))
        XCTAssertNil(AppVersion("1..2"))
        XCTAssertNil(AppVersion("1.-2"))
    }

    func testOrdering() {
        func v(_ s: String) -> AppVersion { AppVersion(s)! }
        XCTAssertLessThan(v("0.1.0"), v("0.1.1"))
        XCTAssertLessThan(v("0.9"), v("0.10"))
        XCTAssertEqual(v("1.0"), v("1.0.0"))
        XCTAssertLessThan(v("1.0.0-beta.1"), v("1.0.0"))
        XCTAssertLessThan(v("1.0.0-beta.2"), v("1.0.0-beta.10"))
        XCTAssertFalse(v("1.0.0") < v("1.0.0-rc.1"))
        XCTAssertEqual(v("v2.0.0").description, "2.0.0")
    }
}

final class UpdateVerdictTests: XCTestCase {
    private func release(tag: String, prerelease: Bool = false, assets: String = "[]") -> Data {
        Data("""
        {"tag_name":"\(tag)","name":"Runvitra \(tag)","body":"notes","html_url":"https://github.com/hjxwz123/Runvitra/releases/tag/\(tag)",
         "published_at":"2026-12-01T10:00:00Z","draft":false,"prerelease":\(prerelease),"assets":\(assets)}
        """.utf8)
    }

    func testNewerReleaseIsAvailable() {
        let assets = #"[{"name":"Runvitra.zip","size":1234,"browser_download_url":"https://example.com/Runvitra.zip"}]"#
        guard case .available(let r) = UpdateVerdict.evaluate(status: 200, data: release(tag: "v0.2.0", assets: assets), currentVersion: "0.1.0") else {
            return XCTFail("expected an update")
        }
        XCTAssertEqual(r.appArchive?.name, "Runvitra.zip")
        XCTAssertNotNil(r.publishedAt)
    }

    func testSameOrOlderIsUpToDate() {
        XCTAssertEqual(UpdateVerdict.evaluate(status: 200, data: release(tag: "v0.1.0"), currentVersion: "0.1.0"), .upToDate(latest: "0.1.0"))
        XCTAssertEqual(UpdateVerdict.evaluate(status: 200, data: release(tag: "v0.0.9"), currentVersion: "0.1.0"), .upToDate(latest: "0.0.9"))
    }

    func testStatusCodes() {
        XCTAssertEqual(UpdateVerdict.evaluate(status: 404, data: Data(), currentVersion: "0.1.0"), .noReleases)
        if case .failed = UpdateVerdict.evaluate(status: 403, data: Data(), currentVersion: "0.1.0") {} else { XCTFail() }
        let reset = Date(timeIntervalSince1970: 1_800_000_000)   // 2027-01-15 08:00:00 UTC
        XCTAssertEqual(UpdateVerdict.evaluate(status: 403, data: Data(), currentVersion: "0.1.0",
                                              rateLimitReset: reset, timeZone: TimeZone(identifier: "UTC")!),
                       .failed("GitHub 暂时限制了请求次数，请在 08:00 后再试"))
        if case .failed = UpdateVerdict.evaluate(status: 200, data: Data("{}".utf8), currentVersion: "0.1.0") {} else { XCTFail() }
        if case .failed = UpdateVerdict.evaluate(status: 200, data: release(tag: "nightly"), currentVersion: "0.1.0") {} else { XCTFail() }
    }
}

final class WmlUpdaterTests: XCTestCase {
    private func checkResult(status: String, extra: String = "") -> [String: Any] {
        let json = """
        {"status":"\(status)","current_version":"0.1.0","latest_version":"0.1.2",
         "tag":"v0.1.2","published_at":"2026-12-30T05:13:52Z","notes":"notes",
         "asset":{"name":"Runvitra.zip","size":9214852,"sha256":"abc"}\(extra)}
        """
        return try! JSONSerialization.jsonObject(with: Data(json.utf8)) as! [String: Any]
    }

    func testConfigurationDescribesDirectoryInstallIntoTheRunningApp() {
        let config = WmlUpdater.configuration(currentVersion: "0.1.2",
                                              installPath: "/Applications/Runvitra.app",
                                              stateDir: "/tmp/runvitra-updater")
        XCTAssertEqual(config["app_id"] as? String, "com.runvitra.Runvitra")
        XCTAssertEqual(config["current_version"] as? String, "0.1.2")
        XCTAssertEqual(config["state_dir"] as? String, "/tmp/runvitra-updater")
        let source = config["source"] as? [String: Any]
        XCTAssertEqual(source?["type"] as? String, "github")
        XCTAssertEqual(source?["owner"] as? String, "hjxwz123")
        XCTAssertEqual(source?["repo"] as? String, "Runvitra")
        XCTAssertEqual(source?["tag_prefix"] as? String, "v")
        let install = config["install"] as? [String: Any]
        XCTAssertEqual(install?["type"] as? String, "directory")
        XCTAssertEqual(install?["path"] as? String, "/Applications/Runvitra.app")
        XCTAssertEqual(install?["strip_components"] as? Int, 1)
        XCTAssertEqual(install?["relaunch_path"] as? String,
                       "/Applications/Runvitra.app/Contents/MacOS/Runvitra")
        let rules = config["asset_rules"] as? [[String: Any]]
        XCTAssertEqual(rules?.count, 2)
        XCTAssertEqual(rules?.first?["match"] as? String, "Runvitra.zip")
    }

    func testVerdictFromWmlCheckResult() {
        XCTAssertEqual(WmlUpdater.verdict(fromCheckResult: checkResult(status: "up_to_date")),
                       .upToDate(latest: "0.1.2"))
        XCTAssertEqual(WmlUpdater.verdict(fromCheckResult: checkResult(status: "no_release")), .noReleases)
        guard case .available(let release) = WmlUpdater.verdict(fromCheckResult: checkResult(status: "update_available")) else {
            return XCTFail("expected an available update")
        }
        XCTAssertEqual(release.tagName, "v0.1.2")
        XCTAssertEqual(release.version?.description, "0.1.2")
        XCTAssertEqual(release.appArchive?.name, "Runvitra.zip")
        XCTAssertEqual(release.appArchive?.size, 9214852)
        XCTAssertEqual(release.body, "notes")
        XCTAssertNotNil(release.publishedAt)
        XCTAssertEqual(release.htmlURL.absoluteString,
                       "https://github.com/hjxwz123/Runvitra/releases/tag/v0.1.2")
        if case .failed = WmlUpdater.verdict(fromCheckResult: checkResult(status: "weird")) {} else {
            XCTFail("unknown status must fail")
        }
    }


    /// 真 sidecar + 真 GitHub：设置 `WML_UPDATE_BIN` 时运行（CI 没有这个二进制会跳过）。
    func testSidecarCheckReportsAnAvailableUpdate() throws {
        guard let binary = ProcessInfo.processInfo.environment["WML_UPDATE_BIN"],
              FileManager.default.isExecutableFile(atPath: binary) else {
            throw XCTSkip("WML_UPDATE_BIN is not set")
        }
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let configURL = dir.appendingPathComponent("updater.json")
        try WmlUpdater.writeConfiguration(to: configURL, currentVersion: "0.1.0",
                                          installPath: "/Applications/Runvitra.app",
                                          stateDir: dir.appendingPathComponent("state").path)
        let outcome = try WmlUpdate.run(binary: binary, config: configURL.path, command: "check",
                                        currentVersion: "0.1.0", timeout: 60)
        let result = try XCTUnwrap(outcome.result)
        guard case .available(let release) = WmlUpdater.verdict(fromCheckResult: result) else {
            return XCTFail("expected an available update, got \(outcome.status)")
        }
        XCTAssertEqual(release.version?.description, "0.1.2")
        XCTAssertEqual(release.appArchive?.name, "Runvitra.zip")
    }
}
