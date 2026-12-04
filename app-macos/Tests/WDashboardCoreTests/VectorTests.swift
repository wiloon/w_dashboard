// Contract tests: loads docs/test-vectors/ (the language-agnostic
// consistency gate, see docs/sdd.md §10) and asserts parse/derive results.
// Mirrors app-linux/tests/vectors.rs.

import XCTest

@testable import WDashboardCore

final class VectorTests: XCTestCase {
    private var repoRoot: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()  // WDashboardCoreTests
            .deletingLastPathComponent()  // Tests
            .deletingLastPathComponent()  // app-macos
            .deletingLastPathComponent()  // w_dashboard
    }

    private func vectorFiles(_ subpath: String) throws -> [URL] {
        let dir = repoRoot.appendingPathComponent("docs/test-vectors").appendingPathComponent(subpath)
        let files =
            try FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "json" }
            .sorted { $0.path < $1.path }
        XCTAssertFalse(files.isEmpty, "no vectors found in \(dir.path)")
        return files
    }

    func testGitPorcelainVectors() throws {
        struct Expected: Decodable {
            var branch: String?
            var upstream: String?
            var ahead: Int
            var behind: Int
            var staged: Int
            var modified: Int
            var untracked: Int
            var conflicted: Int
        }
        struct Vector: Decodable {
            var input: String
            var expected: Expected
        }

        for file in try vectorFiles("git-porcelain") {
            let data = try Data(contentsOf: file)
            let vector = try JSONDecoder().decode(Vector.self, from: data)
            let parsed = parsePorcelainV2(vector.input)
            let name = file.lastPathComponent
            XCTAssertEqual(parsed.branch, vector.expected.branch, "branch mismatch in \(name)")
            XCTAssertEqual(parsed.upstream, vector.expected.upstream, "upstream mismatch in \(name)")
            XCTAssertEqual(parsed.ahead, vector.expected.ahead, "ahead mismatch in \(name)")
            XCTAssertEqual(parsed.behind, vector.expected.behind, "behind mismatch in \(name)")
            XCTAssertEqual(parsed.staged, vector.expected.staged, "staged mismatch in \(name)")
            XCTAssertEqual(parsed.modified, vector.expected.modified, "modified mismatch in \(name)")
            XCTAssertEqual(parsed.untracked, vector.expected.untracked, "untracked mismatch in \(name)")
            XCTAssertEqual(parsed.conflicted, vector.expected.conflicted, "conflicted mismatch in \(name)")
        }
    }

    func testRepoStateVectors() throws {
        struct Input: Decodable {
            var ahead: Int
            var behind: Int
            var staged: Int
            var modified: Int
            var untracked: Int
            var conflicted: Int
            var has_upstream: Bool
            var error: String?
        }
        struct Vector: Decodable {
            var input: Input
            var expected: String
        }

        func state(from s: String, file: String) -> RepoState? {
            switch s {
            case "Clean": return .clean
            case "Dirty": return .dirty
            case "NeedsPush": return .needsPush
            case "NeedsPull": return .needsPull
            case "Diverged": return .diverged
            case "NoUpstream": return .noUpstream
            case "Error": return .error
            default:
                XCTFail("unknown expected state \(s) in \(file)")
                return nil
            }
        }

        for file in try vectorFiles("repo-state") {
            let data = try Data(contentsOf: file)
            let vector = try JSONDecoder().decode(Vector.self, from: data)
            let input = DeriveInput(
                ahead: vector.input.ahead,
                behind: vector.input.behind,
                staged: vector.input.staged,
                modified: vector.input.modified,
                untracked: vector.input.untracked,
                conflicted: vector.input.conflicted,
                hasUpstream: vector.input.has_upstream,
                error: vector.input.error
            )
            guard let expected = state(from: vector.expected, file: file.lastPathComponent) else { continue }
            XCTAssertEqual(deriveState(input), expected, "state mismatch in \(file.lastPathComponent)")
        }
    }

    func testRepoActionsVectors() throws {
        struct Expected: Decodable {
            var pull: Bool
            var push: Bool
            var fetch: Bool
        }
        struct Vector: Decodable {
            var input: String
            var expected: Expected
        }

        func state(from s: String, file: String) -> RepoState? {
            switch s {
            case "Clean": return .clean
            case "Dirty": return .dirty
            case "NeedsPush": return .needsPush
            case "NeedsPull": return .needsPull
            case "Diverged": return .diverged
            case "NoUpstream": return .noUpstream
            case "Error": return .error
            default:
                XCTFail("unknown state \(s) in \(file)")
                return nil
            }
        }

        for file in try vectorFiles("repo-actions") {
            let data = try Data(contentsOf: file)
            let vector = try JSONDecoder().decode(Vector.self, from: data)
            guard let st = state(from: vector.input, file: file.lastPathComponent) else { continue }
            let actions = allowedActions(st)
            let name = file.lastPathComponent
            XCTAssertEqual(actions.pull, vector.expected.pull, "pull mismatch in \(name)")
            XCTAssertEqual(actions.push, vector.expected.push, "push mismatch in \(name)")
            XCTAssertEqual(actions.fetch, vector.expected.fetch, "fetch mismatch in \(name)")
        }
    }

    func testWmoCodesVectors() throws {
        let file = repoRoot.appendingPathComponent("docs/test-vectors/wmo-codes/mapping.json")
        let data = try Data(contentsOf: file)
        let mapping = try JSONDecoder().decode([String: String].self, from: data)
        XCTAssertFalse(mapping.isEmpty, "no wmo-codes entries in \(file.path)")

        for (codeStr, expectedDesc) in mapping {
            guard let code = Int(codeStr) else {
                XCTFail("bad code \(codeStr)")
                continue
            }
            XCTAssertEqual(wmoDescription(code), expectedDesc, "wmo code \(code) mismatch")
        }
    }

    func testWeatherJSONVectors() throws {
        for file in try vectorFiles("weather-json") {
            let name = file.lastPathComponent
            let data = try Data(contentsOf: file)
            guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                XCTFail("bad vector \(name)")
                continue
            }
            let locationLabel = root["location_label"] as? String ?? ""
            let temperatureUnit = root["temperature_unit"] as? String ?? ""
            let fetchedAt = Int64(root["fetched_at"] as? Int ?? 0)
            let input = root["input"] as Any
            let expectedAny = root["expected"]

            let result = Result {
                try parseForecastJSON(input, locationLabel: locationLabel, temperatureUnit: temperatureUnit, fetchedAt: fetchedAt)
            }

            if expectedAny == nil || expectedAny is NSNull {
                if case .success(let report) = result {
                    XCTFail("expected parse error in \(name), got \(report)")
                }
                continue
            }

            guard let expected = expectedAny as? [String: Any] else {
                XCTFail("bad expected in \(name)")
                continue
            }

            switch result {
            case .failure(let error):
                XCTFail("\(name): unexpected error \(error)")
            case .success(let report):
                XCTAssertEqual(report.locationLabel, expected["location_label"] as? String, "location_label mismatch in \(name)")
                XCTAssertEqual(report.latitude, expected["latitude"] as? Double ?? .nan, "latitude mismatch in \(name)")
                XCTAssertEqual(report.longitude, expected["longitude"] as? Double ?? .nan, "longitude mismatch in \(name)")
                XCTAssertEqual(report.fetchedAt, Int64(expected["fetched_at"] as? Int ?? -1), "fetched_at mismatch in \(name)")
                XCTAssertEqual(report.temperatureUnit, expected["temperature_unit"] as? String, "temperature_unit mismatch in \(name)")

                guard let expectedCurrent = expected["current"] as? [String: Any] else {
                    XCTFail("missing expected.current in \(name)")
                    continue
                }
                XCTAssertEqual(report.current.temperature, expectedCurrent["temperature"] as? Double ?? .nan, "current.temperature mismatch in \(name)")
                XCTAssertEqual(report.current.weatherCode, expectedCurrent["weather_code"] as? Int ?? Int.min, "current.weather_code mismatch in \(name)")
                XCTAssertEqual(report.current.description, expectedCurrent["description"] as? String, "current.description mismatch in \(name)")
                XCTAssertEqual(report.current.date, expectedCurrent["date"] as? String, "current.date mismatch in \(name)")
                XCTAssertEqual(report.current.apparentTemperature, expectedCurrent["apparent_temperature"] as? Double, "current.apparent_temperature mismatch in \(name)")
                XCTAssertEqual(report.current.windSpeed, expectedCurrent["wind_speed"] as? Double, "current.wind_speed mismatch in \(name)")
                XCTAssertEqual(report.current.windDirection, expectedCurrent["wind_direction"] as? Int, "current.wind_direction mismatch in \(name)")

                if let expectedSplit = root["expected_split"] as? [String: Any] {
                    let split = splitDays(report)
                    XCTAssertEqual(split.today?.date, expectedSplit["today"] as? String, "split.today mismatch in \(name)")
                    XCTAssertEqual(split.upcoming.map(\.date), expectedSplit["upcoming"] as? [String] ?? ["<missing>"], "split.upcoming mismatch in \(name)")
                }

                let expectedDaily = (expected["daily"] as? [Any]) ?? []
                XCTAssertEqual(report.daily.count, expectedDaily.count, "daily length mismatch in \(name)")
                for (day, expectedDayAny) in zip(report.daily, expectedDaily) {
                    guard let expectedDay = expectedDayAny as? [String: Any] else { continue }
                    XCTAssertEqual(day.date, expectedDay["date"] as? String, "day.date mismatch in \(name)")
                    XCTAssertEqual(day.tempMax, expectedDay["temp_max"] as? Double ?? .nan, "day.temp_max mismatch in \(name)")
                    XCTAssertEqual(day.tempMin, expectedDay["temp_min"] as? Double ?? .nan, "day.temp_min mismatch in \(name)")
                    XCTAssertEqual(day.weatherCode, expectedDay["weather_code"] as? Int ?? Int.min, "day.weather_code mismatch in \(name)")
                    XCTAssertEqual(day.description, expectedDay["description"] as? String, "day.description mismatch in \(name)")
                    XCTAssertEqual(
                        day.precipitationProbabilityMax, expectedDay["precipitation_probability_max"] as? Int,
                        "day.precipitation_probability_max mismatch in \(name)"
                    )
                }
            }
        }
    }

    // ---- Display time (docs/sdd.md §9.4) ----

    private func loadDisplayTimeRows(_ file: String) throws -> [[String: Any]] {
        let url = try XCTUnwrap(try vectorFiles("display-time").first { $0.lastPathComponent == file }, "missing display-time/\(file)")
        return try XCTUnwrap(try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [[String: Any]])
    }

    func testPrimaryClockVectors() throws {
        let rows = try loadDisplayTimeRows("primary-clock.json")
        XCTAssertFalse(rows.isEmpty)
        for row in rows {
            let name = row["name"] as? String ?? "?"
            let clocks = try XCTUnwrap(row["clocks"] as? [[String: Any]]).map {
                ClockConfig(label: $0["label"] as? String ?? "", tz: $0["tz"] as? String ?? "", lunar: $0["lunar"] as? Bool ?? false)
            }
            let tz = try XCTUnwrap(row["display_timezone"] as? String)
            let expected = try XCTUnwrap(row["expected"] as? [String: Any])
            let expectedPrimary = try XCTUnwrap(expected["primary"] as? [String: Any])
            let result = selectPrimaryClock(clocks, displayTimezone: tz)
            XCTAssertEqual(result.primary.label, expectedPrimary["label"] as? String, "primary.label in \(name)")
            XCTAssertEqual(result.primary.tz, expectedPrimary["tz"] as? String, "primary.tz in \(name)")
            XCTAssertEqual(result.primary.lunar, expectedPrimary["lunar"] as? Bool, "primary.lunar in \(name)")
            XCTAssertEqual(result.secondaries.map(\.label), expected["secondaries"] as? [String], "secondaries in \(name)")
        }
    }

    func testRelativeAgeVectors() throws {
        let rows = try loadDisplayTimeRows("relative-age.json")
        XCTAssertFalse(rows.isEmpty)
        for row in rows {
            let now = Int64(try XCTUnwrap(row["now"] as? Int))
            let then = Int64(try XCTUnwrap(row["then"] as? Int))
            XCTAssertEqual(relativeAge(now: now, then: then), row["expected"] as? String, "relative age for \(now - then)s")
        }
    }

    // ---- Precip kind (docs/sdd.md §7.4.1) ----

    func testPrecipKindVectors() throws {
        let url = try XCTUnwrap(try vectorFiles("precip-kind").first { $0.lastPathComponent == "cases.json" })
        let rows = try XCTUnwrap(try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [[String: Any]])
        XCTAssertFalse(rows.isEmpty)
        for row in rows {
            let code = try XCTUnwrap(row["weather_code"] as? Int)
            let tempMax = try XCTUnwrap((row["temp_max"] as? NSNumber)?.doubleValue)
            let unit = try XCTUnwrap(row["temperature_unit"] as? String)
            XCTAssertEqual(
                precipKind(weatherCode: code, tempMax: tempMax, temperatureUnit: unit).rawValue, row["expected"] as? String,
                "precip kind mismatch for code \(code), \(tempMax) \(unit)")
        }
    }

    // ---- Lunar (docs/sdd.md §9.3) ----

    func testLunarVectors() throws {
        let url = try XCTUnwrap(try vectorFiles("lunar").first { $0.lastPathComponent == "dates.json" })
        let rows = try XCTUnwrap(try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [[String: Any]])
        XCTAssertFalse(rows.isEmpty)
        let tz = TimeZone(identifier: "Asia/Shanghai")!
        var gregorian = Calendar(identifier: .gregorian)
        gregorian.timeZone = tz
        for row in rows {
            let dateString = try XCTUnwrap(row["date"] as? String)
            let parts = dateString.split(separator: "-").compactMap { Int($0) }
            let date = try XCTUnwrap(gregorian.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2], hour: 12)))
            let expectedComponents = LunarDate(
                cycleYear: try XCTUnwrap(row["cycle_year"] as? Int),
                month: try XCTUnwrap(row["month"] as? Int),
                day: try XCTUnwrap(row["day"] as? Int),
                isLeapMonth: try XCTUnwrap(row["is_leap_month"] as? Bool))
            XCTAssertEqual(lunarDate(of: date, in: tz), expectedComponents, "lunar conversion mismatch for \(dateString)")
            XCTAssertEqual(lunarLabel(expectedComponents), row["expected"] as? String, "lunar label mismatch for \(dateString)")
        }
    }

    // ---- Wind (docs/sdd.md §7.4.1) ----

    func testWindBeaufortVectors() throws {
        let rows = try loadWindRows("beaufort.json")
        XCTAssertFalse(rows.isEmpty)
        for row in rows {
            let speed = try XCTUnwrap((row["speed_kmh"] as? NSNumber)?.doubleValue)
            XCTAssertEqual(windBeaufort(speed), row["expected"] as? Int, "beaufort mismatch for \(speed) km/h")
        }
    }

    func testWindCompassVectors() throws {
        let rows = try loadWindRows("compass.json")
        XCTAssertFalse(rows.isEmpty)
        for row in rows {
            let deg = try XCTUnwrap(row["direction_deg"] as? Int)
            XCTAssertEqual(windCompass(deg), row["expected"] as? String, "compass mismatch for \(deg)°")
        }
    }

    private func loadWindRows(_ file: String) throws -> [[String: Any]] {
        let url = try XCTUnwrap(try vectorFiles("wind").first { $0.lastPathComponent == file }, "missing wind/\(file)")
        let data = try Data(contentsOf: url)
        return try XCTUnwrap(try JSONSerialization.jsonObject(with: data) as? [[String: Any]])
    }

    // ---- Pomodoro (docs/sdd.md §11, ADR-012) ----

    private struct PomodoroStateVec: Decodable, Equatable {
        var phase: PomodoroPhase
        var phase_started_at: Int64?
        var focus_secs: Int64
        var break_secs: Int64

        var asState: PomodoroState {
            PomodoroState(
                phase: phase, phaseStartedAt: phase_started_at,
                focusSecs: focus_secs, breakSecs: break_secs)
        }
    }

    func testPomodoroTransitionVectors() throws {
        struct Vector: Decodable {
            struct Input: Decodable {
                var state: PomodoroStateVec
                var event: PomodoroEvent
                var now: Int64
            }
            var input: Input
            var expected: PomodoroStateVec
        }

        for file in try vectorFiles("pomodoro-transition") {
            let name = file.lastPathComponent
            let vector = try JSONDecoder().decode(Vector.self, from: Data(contentsOf: file))
            let got = pomodoroReduce(vector.input.state.asState, vector.input.event, now: vector.input.now)
            XCTAssertEqual(got, vector.expected.asState, "pomodoro transition mismatch in \(name)")
        }
    }

    func testPomodoroViewVectors() throws {
        struct Vector: Decodable {
            struct Input: Decodable {
                var phase: PomodoroPhase
                var phase_started_at: Int64?
                var focus_secs: Int64
                var break_secs: Int64
                var now: Int64
            }
            struct Expected: Decodable {
                var phase: PomodoroPhase
                var remaining_secs: Int64
                var elapsed_secs: Int64
                var overtime_secs: Int64
                var progress: Double
                var alerting: Bool
            }
            var input: Input
            var expected: Expected
        }

        for file in try vectorFiles("pomodoro") {
            let name = file.lastPathComponent
            let vector = try JSONDecoder().decode(Vector.self, from: Data(contentsOf: file))
            let state = PomodoroState(
                phase: vector.input.phase, phaseStartedAt: vector.input.phase_started_at,
                focusSecs: vector.input.focus_secs, breakSecs: vector.input.break_secs)
            let got = pomodoroView(state, now: vector.input.now)
            let exp = vector.expected
            XCTAssertEqual(got.phase, exp.phase, "phase mismatch in \(name)")
            XCTAssertEqual(got.remainingSecs, exp.remaining_secs, "remaining_secs mismatch in \(name)")
            XCTAssertEqual(got.elapsedSecs, exp.elapsed_secs, "elapsed_secs mismatch in \(name)")
            XCTAssertEqual(got.overtimeSecs, exp.overtime_secs, "overtime_secs mismatch in \(name)")
            XCTAssertEqual(got.progress, exp.progress, "progress mismatch in \(name)")
            XCTAssertEqual(got.alerting, exp.alerting, "alerting mismatch in \(name)")
        }
    }

    // ---------------- Network health (docs/sdd.md §12) ----------------

    func testPingOutputVectors() throws {
        struct Expected: Decodable {
            var sent: Int?
            var rtts_ms: [Double]?
            var error: String?
        }
        struct Vector: Decodable {
            struct Input: Decodable { var text: String }
            var input: Input
            var expected: Expected
        }

        for file in try vectorFiles("ping-output") {
            let name = file.lastPathComponent
            let vector = try JSONDecoder().decode(Vector.self, from: Data(contentsOf: file))
            if vector.expected.error != nil {
                XCTAssertThrowsError(try parsePing(vector.input.text), "expected parse error in \(name)")
                continue
            }
            let got = try parsePing(vector.input.text)
            XCTAssertEqual(got.sent, vector.expected.sent, "sent mismatch in \(name)")
            XCTAssertEqual(got.rttsMs, vector.expected.rtts_ms, "rtts_ms mismatch in \(name)")
        }
    }

    func testProbeStatsVectors() throws {
        struct Vector: Decodable {
            struct Input: Decodable {
                var sent: Int
                var rtts_ms: [Double]
            }
            var input: Input
            var expected: ProbeStats
        }

        for file in try vectorFiles("probe-stats") {
            let name = file.lastPathComponent
            let vector = try JSONDecoder().decode(Vector.self, from: Data(contentsOf: file))
            let got = probeStats(sent: vector.input.sent, rttsMs: vector.input.rtts_ms)
            XCTAssertEqual(got, vector.expected, "probe stats mismatch in \(name)")
        }
    }

    func testProbeGroupVectors() throws {
        struct Vector: Decodable {
            struct Result: Decodable {
                var label: String
                var stats: ProbeStats
            }
            struct Input: Decodable {
                var group: ProbeGroup
                var results: [Result]
            }
            var input: Input
            var expected: GroupSummary?
        }

        for file in try vectorFiles("probe-group") {
            let name = file.lastPathComponent
            let vector = try JSONDecoder().decode(Vector.self, from: Data(contentsOf: file))
            let got = probeGroupSummary(vector.input.group, vector.input.results.map { ($0.label, $0.stats) })
            XCTAssertEqual(got, vector.expected, "group summary mismatch in \(name)")
        }
    }

    func testCaptivePortalVectors() throws {
        struct Vector: Decodable {
            struct Input: Decodable {
                var status: Int
                var body: String
            }
            var input: Input
            var expected: CaptiveState
        }

        for file in try vectorFiles("captive-portal") {
            let name = file.lastPathComponent
            let vector = try JSONDecoder().decode(Vector.self, from: Data(contentsOf: file))
            XCTAssertEqual(
                classifyCaptive(status: vector.input.status, body: vector.input.body), vector.expected,
                "captive mismatch in \(name)")
        }
    }

    func testNetworkHealthVectors() throws {
        struct Vector: Decodable {
            var input: HealthInput
            var expected: HealthLevel
        }

        for file in try vectorFiles("network-health") {
            let name = file.lastPathComponent
            let vector = try JSONDecoder().decode(Vector.self, from: Data(contentsOf: file))
            XCTAssertEqual(networkHealth(vector.input), vector.expected, "health mismatch in \(name)")
        }
    }

    func testThroughputVectors() throws {
        struct Vector: Decodable {
            struct Input: Decodable {
                var bytes: Int64
                var elapsed_ms: Int64
            }
            struct Expected: Decodable { var mbps: Double? }
            var input: Input
            var expected: Expected
        }

        for file in try vectorFiles("throughput") {
            let name = file.lastPathComponent
            let vector = try JSONDecoder().decode(Vector.self, from: Data(contentsOf: file))
            XCTAssertEqual(
                throughputMbps(bytes: vector.input.bytes, elapsedMs: vector.input.elapsed_ms), vector.expected.mbps,
                "throughput mismatch in \(name)")
        }
    }
}
