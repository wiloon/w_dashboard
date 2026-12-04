// `[[clocks]]` `lunar` flag (docs/sdd.md §5.5 / §9.3): optional, default
// false; the built-in default clocks show the lunar date for Beijing.

import XCTest

@testable import WDashboardCore

final class ConfigClocksTests: XCTestCase {
    private func load(_ contents: String) throws -> Config {
        let path = NSTemporaryDirectory() + "w_dashboard_clocks_\(UUID().uuidString).toml"
        try contents.write(toFile: path, atomically: true, encoding: .utf8)
        defer { try? FileManager.default.removeItem(atPath: path) }
        return try loadConfig(path: path)
    }

    func testDefaultClocksShowLunarForBeijing() throws {
        let cfg = try load("[general]\nrefresh_interval_secs = 60\n")
        XCTAssertEqual(cfg.clocks.map(\.lunar), [true, false])
    }

    func testLunarFlagParsedAndDefaultsToFalse() throws {
        let cfg = try load("""
            [[clocks]]
            label = "Beijing"
            tz = "Asia/Shanghai"
            lunar = true

            [[clocks]]
            label = "New York"
            tz = "America/New_York"
            """)
        XCTAssertEqual(cfg.clocks.map(\.lunar), [true, false])
    }

    func testDisplayTimezoneDefaultsToShanghai() throws {
        let cfg = try load("[general]\nrefresh_interval_secs = 60\n")
        XCTAssertEqual(cfg.displayTimezone, "Asia/Shanghai")
    }

    func testDisplayTimezoneParsed() throws {
        let cfg = try load("[general]\ndisplay_timezone = \"America/Los_Angeles\"\n")
        XCTAssertEqual(cfg.displayTimezone, "America/Los_Angeles")
    }

    func testInvalidDisplayTimezoneIsError() {
        XCTAssertThrowsError(try load("[general]\ndisplay_timezone = \"Mars/Olympus\"\n"))
    }
}
