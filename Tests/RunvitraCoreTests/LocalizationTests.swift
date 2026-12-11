import XCTest
@testable import RunvitraCore

final class LocalizationTests: XCTestCase {
    override func tearDown() {
        Localization.language = .zhHans
        super.tearDown()
    }

    func testPreferredLanguageResolution() {
        XCTAssertEqual(AppLanguage.fromPreferred(["zh-Hans-CN", "en-US"]), .zhHans)
        XCTAssertEqual(AppLanguage.fromPreferred(["zh-Hant-TW"]), .zhHans)
        XCTAssertEqual(AppLanguage.fromPreferred(["en-GB", "zh-Hans"]), .en)
        XCTAssertEqual(AppLanguage.fromPreferred(["ja-JP", "fr-FR"]), .en)
        XCTAssertEqual(AppLanguage.fromPreferred(["ja-JP", "zh-Hans"]), .zhHans)
    }

    func testInterpolationKeyAndSubstitution() {
        let n = 3
        let text: LocalizedText = "\(n) 个进程"
        XCTAssertEqual(text.key, "%@ 个进程")
        XCTAssertEqual(text.arguments, ["3"])
        Localization.language = .zhHans
        XCTAssertEqual(L("\(n) 个进程"), "3 个进程")
        XCTAssertEqual(Localization.substitute("%2$@ of %1$@", ["a", "b"]), "b of a")
        XCTAssertEqual(Localization.substitute("100%", []), "100%")
        XCTAssertEqual(Localization.substitute("%d items", ["x"]), "%d items")
    }

    func testContextSuffix() {
        Localization.language = .zhHans
        XCTAssertEqual(L("用户@@页面"), "用户")
        Localization.language = .en
        XCTAssertEqual(L("用户@@页面"), "Users")
        XCTAssertEqual(L("用户"), "User")
    }

    func testEnglishLookup() {
        Localization.language = .en
        XCTAssertEqual(L("进程"), "Processes")
        let n = 2
        XCTAssertEqual(L("\(n) 个进程"), "2 processes")
    }
}
