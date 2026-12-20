import AppKit
import XCTest
@testable import ClaudePopup

final class SelectionPresenceCheckerTests: XCTestCase {
    func testExcludedBundleIdentifiersContainsSystemApps() {
        let excluded = SelectionPresenceChecker.excludedBundleIdentifiers

        XCTAssertTrue(excluded.contains("com.apple.finder"))
        XCTAssertTrue(excluded.contains("com.apple.dock"))
        XCTAssertTrue(excluded.contains("com.apple.systempreferences"))
        XCTAssertFalse(excluded.contains("com.google.Chrome"))
        XCTAssertFalse(excluded.contains("com.apple.Safari"))
        XCTAssertFalse(excluded.contains("com.apple.TextEdit"))
    }

    func testBrowserBundleIdentifiersContainsExpectedBrowsers() {
        let browsers = SelectionPresenceChecker.browserBundleIdentifiers

        let expectedBrowsers: Set<String> = [
            "com.google.Chrome",
            "com.google.Chrome.canary",
            "com.apple.Safari",
            "company.thebrowser.Browser",
            "com.brave.Browser",
            "com.microsoft.edgemac",
            "org.mozilla.firefox",
            "org.chromium.Chromium",
            "com.vivaldi.Vivaldi",
            "com.operasoftware.Opera"
        ]

        XCTAssertTrue(expectedBrowsers.isSubset(of: browsers))
        XCTAssertFalse(browsers.contains("com.apple.finder"))
        XCTAssertFalse(browsers.contains("com.apple.TextEdit"))
        XCTAssertFalse(browsers.contains("com.apple.Terminal"))
    }

    func testShouldIgnoreReturnsTrueForCurrentApplication() {
        XCTAssertTrue(SelectionPresenceChecker.shouldIgnore(application: .current))
    }
}
