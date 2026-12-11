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
