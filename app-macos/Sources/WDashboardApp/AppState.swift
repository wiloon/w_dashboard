// UI-facing state and refresh orchestration. Mirrors the responsibilities
// of app-linux/src/main.rs (spawn_collect_repos / spawn_collect_weather /
// reload_and_refresh / timers), adapted to SwiftUI's async/await instead of
// mpsc channels + a polling Slint timer.
//
// Repo collection is incremental (docs/sdd.md §8), like app-linux's worker
// pool: repos are collected a few at a time and each row updates as soon as
// its own result lands, instead of the whole list being replaced at the end.

import AppKit
import CoreLocation
import Foundation
import Network
import SwiftUI
import WDashboardCore

/// One clock column (docs/sdd.md §9 item 1). The first row is the primary clock.
struct ClockRow: Identifiable {
    var id: String { label }
    var label: String
    var time: String
    /// `Fri, Dec 4, 2026`.
    var date: String
    /// `Fri` — shown on a secondary clock only when its date differs.
    var weekday: String
    /// Local calendar day minus the primary clock's (0 on the primary itself).
    var dayOffset: Int
    /// Chinese lunar date (`丙午年 十月廿六`); only for a primary clock with `lunar = true`.
    var lunar: String?
}

@MainActor
final class AppState: ObservableObject {
    @Published private(set) var config: Config
    @Published var repoStatuses: [RepoStatus] = []
    @Published var clocks: [ClockRow] = []
    @Published var weatherReport: WeatherReport?
    @Published var weatherError: String?
    @Published var weatherConfigured: Bool = false
    @Published var refreshing: Bool = false
    /// Indices into `repoStatuses` whose collection is still running. Rows in
    /// this set show a "Checking…" badge instead of a (stale) state badge.
    @Published private(set) var pendingRepoIndices: Set<Int> = []
    /// Repo paths whose Pull/Push/Fetch action is currently running. Those rows
    /// show a progress label and disabled buttons (docs/sdd.md §7.5).
    @Published private(set) var repoActionBusyPaths: Set<String> = []
    /// Repo paths whose single-row manual refresh is running (docs/sdd.md §8.1).
    /// Those rows disable every button and show a progress label.
    @Published private(set) var repoRowRefreshingPaths: Set<String> = []
    /// Last action result per repo path, shown inline until the next full
    /// refresh clears it.
    @Published private(set) var repoActionResults: [String: GitActionResult] = [:]
    @Published var lastUpdated: String = "never"
    @Published var repoFormError: String = ""
    @Published var configLoadError: String?

    // ---------------- Pomodoro (docs/sdd.md §11, ADR-012) ----------------
    /// Display data for the panel, recomputed every tick. `pomodoroState` (the
    /// authoritative in-memory state, never persisted) stays private.
    @Published private(set) var pomodoro: PomodoroView =
        PomodoroView(phase: .idle, remainingSecs: 0, elapsedSecs: 0, overtimeSecs: 0, progress: 0, alerting: false)
    private var pomodoroState: PomodoroState = .idle(focusSecs: 1500, breakSecs: 300)
    private var pomodoroTickTask: Task<Void, Never>?
    /// Last idle-nudge value handed to the menu-bar icon; only re-sent on a change.
    private var lastIdleNudge = false
    /// Repeat-reminder round already delivered for the current `*Ended`
    /// (docs/sdd.md §11.4 step 9). Reset on entry to `*Ended`.
    private var reminderRound: Int64 = 0
    /// Last whole overtime minutes handed to the Dock badge; nil = no badge.
    private var lastOvertimeMinutes: Int64?

    // ---------------- Network health (docs/sdd.md §12, ADR-014) ----------------
    // Latest results only, in memory (never persisted). Scheduling lives in
    // AppState+Network.swift.
    @Published var networkReport: NetworkReport?
    @Published var networkProbing = false
    @Published var linkInfo = LinkInfo()
    @Published var speedReport: SpeedTestReport?
    /// Step key ("domestic-down", …) of the running speed test; nil when idle.
    @Published var speedtestStep: String?
    var probePending = false
    var networkTimerTask: Task<Void, Never>?
    var pathDebounceTask: Task<Void, Never>?
    /// System default path (availability, VPN tunnel) + Wi-Fi-only path (network
    /// switches that a full-tunnel VPN would hide from the default path).
    var pathMonitor: NWPathMonitor?
    var wifiPathMonitor: NWPathMonitor?
    var defaultPath: NWPath?
    var wifiPath: NWPath?
    var lastPathSignature: String?
    let locationManager = CLLocationManager()

    let configPath: String

    private var started = false
    private var clockTimerTask: Task<Void, Never>?
    private var autoRefreshTask: Task<Void, Never>?
    private var weatherRetryTask: Task<Void, Never>?
    /// Bumped on every weather fetch so a slow, stale one cannot overwrite a newer result.
    private var weatherToken = 0
    /// Consecutive weather failures, driving the retry backoff.
    private var weatherFailures = 0
    /// Bumped on every refresh; results carrying an older token are dropped so
    /// a slow run cannot overwrite a newer one.
    private var refreshToken = 0
    /// Repos are collected off the main thread, a few at a time, so one slow
    /// `git fetch` neither blocks the UI nor holds up the other rows.
    private let repoQueue: OperationQueue = {
        let q = OperationQueue()
        q.name = "w_dashboard.repo-collect"
        q.maxConcurrentOperationCount = 4
        q.qualityOfService = .userInitiated
        return q
    }()

    init() {
        let path = defaultConfigPath()
        configPath = path
        do {
            config = try loadConfig(path: path)
        } catch {
            configLoadError = "\(error)"
            config = Config.defaultConfig()
        }
        weatherConfigured = config.weather != nil
        clocks = Self.computeClocks(config, now: Date())
        pomodoroState = PomodoroState.idle(
            focusSecs: Int64(config.pomodoro.focusMinutes) * 60,
            breakSecs: Int64(config.pomodoro.breakMinutes) * 60)
        pomodoro = pomodoroView(pomodoroState, now: Self.nowUnix())
    }

    /// Called once from `ContentView.onAppear`. Kicks off the first
    /// collection plus the clock/auto-refresh timers.
    func start() {
        guard !started else { return }
        started = true
        refresh()
        startClockTimer()
        startAutoRefreshTimer()
        startPomodoroTimer()
        startNetwork()
    }

    // ---------------- Pomodoro ----------------

    /// Notified on every phase change so it can drive the menu-bar icon
    /// (docs/sdd.md §11.4 step 3). Set by the App layer.
    var onPomodoroPhaseChange: ((PomodoroPhase) -> Void)?

    /// Notified when the idle nudge turns on or off (docs/sdd.md §11.4 step 8).
    /// Set by the App layer; drives the menu-bar icon flash.
    var onPomodoroNudgeChange: ((Bool) -> Void)?

    /// Notified on each repeat reminder (docs/sdd.md §11.4 step 9) so the App
    /// layer can bounce the Dock icon again.
    var onPomodoroReminder: (() -> Void)?

    /// Notified when the whole minutes of overtime change while a session has
    /// ended (nil once acknowledged). Drives the Dock badge (§11.4 step 3).
    var onPomodoroOvertimeChange: ((Int64?) -> Void)?

    /// Apply one pomodoro event (panel button or, later, a menu item): reduce,
    /// recompute the view, and notify the icon.
    func pomodoroEvent(_ event: PomodoroEvent) {
        applyPomodoro(event: event, now: Self.nowUnix())
    }

    private func startPomodoroTimer() {
        pomodoroTickTask?.cancel()
        guard config.pomodoro.enabled else { return }
        pomodoroTickTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                guard let self else { return }
                self.applyPomodoro(event: .tick, now: Self.nowUnix())
            }
        }
    }

    private func applyPomodoro(event: PomodoroEvent, now: Int64) {
        let previousPhase = pomodoroState.phase
        pomodoroState = pomodoroReduce(pomodoroState, event, now: now)
        pomodoro = pomodoroView(pomodoroState, now: now)

        let newPhase = pomodoroState.phase
        let ended = newPhase == .focusEnded || newPhase == .breakEnded
        let round = reminderRound(overtimeSecs: pomodoro.overtimeSecs)
        if newPhase != previousPhase {
            onPomodoroPhaseChange?(newPhase)

            if ended {
                // The entry alert counts as the current round (§11.4 step 9), so
                // waking from sleep deep into overtime doesn't double up.
                reminderRound = round
                Self.fireAlert(
                    body: Self.entryBody(phase: newPhase),
                    notify: config.pomodoro.notify,
                    sound: config.pomodoro.sound)
            }
        } else if ended, round > reminderRound {
            reminderRound = round
            Self.fireAlert(
                body: Self.reminderBody(phase: newPhase, overtimeSecs: pomodoro.overtimeSecs),
                notify: config.pomodoro.notify,
                sound: config.pomodoro.sound)
            onPomodoroReminder?()
        }

        let overtimeMinutes: Int64? = ended ? pomodoro.overtimeSecs / 60 : nil
        if overtimeMinutes != lastOvertimeMinutes {
            lastOvertimeMinutes = overtimeMinutes
            onPomodoroOvertimeChange?(overtimeMinutes)
        }

        let nudge = idleNudgeActive(phase: newPhase)
        if nudge != lastIdleNudge {
            lastIdleNudge = nudge
            onPomodoroNudgeChange?(nudge)
        }
    }

    /// Whether to flash the menu-bar icon amber as a "the timer isn't running"
    /// nudge (docs/sdd.md §11.4 step 8): enabled and sitting in `.idle`.
    private func idleNudgeActive(phase: PomodoroPhase) -> Bool {
        config.pomodoro.enabled && config.pomodoro.idleNudge && phase == .idle
    }

    /// How many whole repeat-reminder intervals the overtime spans; 0 when
    /// reminders are off (docs/sdd.md §11.4 step 9).
    private func reminderRound(overtimeSecs: Int64) -> Int64 {
        let interval = Int64(config.pomodoro.remindEveryMinutes) * 60
        return interval > 0 ? overtimeSecs / interval : 0
    }

    private static func entryBody(phase: PomodoroPhase) -> String {
        phase == .focusEnded
            ? "Focus session done — time to get up and move."
            : "Break's over — ready to focus?"
    }

    private static func reminderBody(phase: PomodoroPhase, overtimeSecs: Int64) -> String {
        let minutes = overtimeSecs / 60
        return phase == .focusEnded
            ? "Focus ended \(minutes) min ago — time to get up and move."
            : "Break ended \(minutes) min ago — ready to focus?"
    }

    /// `*Ended` side effects, on entry (docs/sdd.md §11.4 step 4) and on every
    /// repeat reminder (step 9): one notification and one sound, for both focus
    /// and break. Best-effort — failures are ignored (SDD §2).
    private static func fireAlert(body: String, notify: Bool, sound: Bool) {
        if notify {
            let script = "display notification \"\(body)\" with title \"w_dashboard\""
            let task = Process()
            task.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
            task.arguments = ["-e", script]
            try? task.run()
        }
        if sound {
            NSSound(named: "Glass")?.play()
        }
    }

    private static func nowUnix() -> Int64 {
        Int64(Date().timeIntervalSince1970)
    }

    func refresh() {
        let repos = config.repos
        let fetchRemote = config.fetchRemote
        let timeout = TimeInterval(config.commandTimeoutSecs)

        refreshToken &+= 1
        let token = refreshToken
        repoQueue.cancelAllOperations()

        // A full refresh clears any lingering per-row action state (SDD §7.5).
        repoActionBusyPaths.removeAll()
        repoRowRefreshingPaths.removeAll()
        repoActionResults.removeAll()

        // Seed the list in config order, carrying over whatever we already
        // know about each repo, so rows appear immediately and are then
        // replaced one by one as each collection finishes.
        repoStatuses = repos.map { seededStatus(for: $0) }
        pendingRepoIndices = Set(repoStatuses.indices)
        refreshing = !repos.isEmpty

        if repos.isEmpty {
            lastUpdated = formatDisplayTime(Date(), "HH:mm:ss")
        }

        for (index, repo) in repos.enumerated() {
            repoQueue.addOperation { [weak self] in
                let status = collectRepo(repo: repo, fetchRemote: fetchRemote, timeout: timeout)
                Task { @MainActor in
                    self?.apply(status: status, at: index, token: token)
                }
            }
        }

        refreshWeather()
    }

    // ---------------- Weather (docs/sdd.md §7.4, §8) ----------------

    /// Fetch weather in the background. On failure, retry on a short backoff
    /// (60s, 120s, 240s… capped at `refresh_interval_secs`) instead of
    /// leaving the error up until the next full refresh (§8 "天气失败重试").
    /// Any newer call supersedes a pending retry.
    func refreshWeather() {
        weatherRetryTask?.cancel()
        weatherRetryTask = nil
        guard let weatherConfig = config.weather else { return }
        let timeout = TimeInterval(config.commandTimeoutSecs)
        weatherToken &+= 1
        let token = weatherToken
        Task.detached(priority: .userInitiated) { [weak self] in
            let result = Result { try fetchWeather(config: weatherConfig, timeout: timeout) }
            await MainActor.run { [weak self] in
                guard let self, token == self.weatherToken else { return }
                switch result {
                case .success(let report):
                    self.weatherReport = report
                    self.weatherError = nil
                    self.weatherFailures = 0
                case .failure(let error):
                    self.weatherError = "\(error)"
                    self.weatherFailures += 1
                    self.scheduleWeatherRetry()
                }
            }
        }
    }

    private func scheduleWeatherRetry() {
        let exponent = min(weatherFailures - 1, 6)
        var delay = 60 * (1 << exponent)
        let interval = config.refreshIntervalSecs
        if interval > 0 { delay = min(delay, Int(interval)) }
        weatherRetryTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(delay) * 1_000_000_000)
            guard !Task.isCancelled else { return }
            self?.refreshWeather()
        }
    }

    /// The network changed (§12.8 path monitor): a weather fetch that failed
    /// while it was settling is worth retrying right away.
    func weatherNetworkChanged() {
        guard weatherError != nil else { return }
        refreshWeather()
    }

    /// Apply one repo's freshly collected status. Ignores results from a
    /// superseded refresh, and flips `refreshing` off once the last row lands.
    private func apply(status: RepoStatus, at index: Int, token: Int) {
        guard token == refreshToken, repoStatuses.indices.contains(index) else { return }
        repoStatuses[index] = status
        pendingRepoIndices.remove(index)
        lastUpdated = formatDisplayTime(Date(), "HH:mm:ss")
        if pendingRepoIndices.isEmpty {
            refreshing = false
        }
    }

    /// Placeholder row shown while a repo is being collected: the previous
    /// status for the same path when we have one, otherwise a bare entry.
    /// Repos needing action, for the `Repos (n)` tab badge (docs/sdd.md §9,
    /// ADR-016). A row being re-collected keeps its previous result; a
    /// placeholder that has no result yet (bare `Error` with no message) is
    /// not counted, so the badge does not flash on startup.
    var reposNeedingAttention: Int {
        repoStatuses.enumerated().filter { index, status in
            let placeholder = pendingRepoIndices.contains(index) && status.state == .error && status.error == nil
            return status.state.needsAttention && !placeholder
        }.count
    }

    private func seededStatus(for repo: RepoConfig) -> RepoStatus {
        let derivedName = repo.name ?? (repo.path as NSString).lastPathComponent
        let name = derivedName.isEmpty ? repo.path : derivedName
        if var previous = repoStatuses.first(where: { $0.path == repo.path }) {
            previous.name = name
            return previous
        }
        return RepoStatus(name: name, path: repo.path)
    }

    // ---------------- Repo sync actions (SDD §7.5) ----------------

    /// Run one explicit safe action (Pull / Push / Fetch) on the repo at
    /// `path`: mark the row busy, run the git command off the main thread,
    /// re-collect that repo, then update the row and show a one-line result.
    func repoAction(path: String, action: RepoAction) {
        guard !repoActionBusyPaths.contains(path) else { return }
        guard let repo = config.repos.first(where: { $0.path == path }) else { return }
        let timeout = TimeInterval(config.commandTimeoutSecs)

        repoActionBusyPaths.insert(path)
        repoActionResults.removeValue(forKey: path)

        repoQueue.addOperation { [weak self] in
            let result = runRepoAction(repo: repo, action: action, timeout: timeout)
            // fetchRemote=false: pull/push/fetch already refreshed refs.
            let status = collectRepo(repo: repo, fetchRemote: false, timeout: timeout)
            Task { @MainActor in
                self?.applyAction(result: result, status: status, path: path)
            }
        }
    }

    private func applyAction(result: GitActionResult, status: RepoStatus, path: String) {
        repoActionBusyPaths.remove(path)
        repoActionResults[path] = result
        if let index = repoStatuses.firstIndex(where: { $0.path == path }) {
            repoStatuses[index] = status
            pendingRepoIndices.remove(index)
        }
        lastUpdated = formatDisplayTime(Date(), "HH:mm:ss")
    }

    /// Per-row manual refresh (docs/sdd.md §8, §8.1 "定向单行采集"): re-collect
    /// just this repo with the same params a full refresh uses (honouring
    /// `fetchRemote`), with no git write and no new generation token. Clears any
    /// prior action result on the row.
    func refreshRepoRow(path: String) {
        guard !repoRowRefreshingPaths.contains(path), !repoActionBusyPaths.contains(path) else { return }
        guard let repo = config.repos.first(where: { $0.path == path }) else { return }
        let fetchRemote = config.fetchRemote
        let timeout = TimeInterval(config.commandTimeoutSecs)

        repoRowRefreshingPaths.insert(path)
        repoActionResults.removeValue(forKey: path)

        repoQueue.addOperation { [weak self] in
            let status = collectRepo(repo: repo, fetchRemote: fetchRemote, timeout: timeout)
            Task { @MainActor in
                self?.applyRowRefresh(status: status, path: path)
            }
        }
    }

    private func applyRowRefresh(status: RepoStatus, path: String) {
        repoRowRefreshingPaths.remove(path)
        if let index = repoStatuses.firstIndex(where: { $0.path == path }) {
            repoStatuses[index] = status
            pendingRepoIndices.remove(index)
        }
        lastUpdated = formatDisplayTime(Date(), "HH:mm:ss")
    }

    // ---------------- Repo management ----------------
    // Mirrors app-linux's on_add_repo/on_remove_repo/on_update_repo handlers.

    func addRepo(rawPath: String, rawName: String) {
        let path = rawPath.trimmingCharacters(in: .whitespaces)
        let name = rawName.trimmingCharacters(in: .whitespaces)
        guard !path.isEmpty else {
            repoFormError = "Path cannot be empty"
            return
        }
        do {
            try WDashboardCore.addRepo(configPath: configPath, rawPath: path, name: name.isEmpty ? nil : name)
            repoFormError = ""
            reloadAndRefresh()
        } catch {
            repoFormError = "\(error)"
        }
    }

    func removeRepo(rawPath: String) {
        let target = expandPath(rawPath)
        do {
            try WDashboardCore.removeRepo(configPath: configPath, target: target)
            reloadAndRefresh()
        } catch {
            repoFormError = "\(error)"
        }
    }

    func updateRepo(oldRawPath: String, newRawPath: String, newRawName: String) {
        let oldTarget = expandPath(oldRawPath)
        let newPath = newRawPath.trimmingCharacters(in: .whitespaces)
        let newName = newRawName.trimmingCharacters(in: .whitespaces)
        guard !newPath.isEmpty else {
            repoFormError = "Path cannot be empty"
            return
        }
        do {
            try WDashboardCore.updateRepo(
                configPath: configPath, target: oldTarget, newRawPath: newPath,
                newName: newName.isEmpty ? nil : newName
            )
            repoFormError = ""
            reloadAndRefresh()
        } catch {
            repoFormError = "\(error)"
        }
    }

    private func reloadAndRefresh() {
        if let reloaded = try? loadConfig(path: configPath) {
            config = reloaded
            weatherConfigured = reloaded.weather != nil
            clocks = Self.computeClocks(reloaded, now: Date())
        }
        refresh()
    }

    // ---------------- Timers ----------------

    private func startClockTimer() {
        clockTimerTask?.cancel()
        clockTimerTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                guard let self else { return }
                self.clocks = Self.computeClocks(self.config, now: Date())
            }
        }
    }

    private func startAutoRefreshTimer() {
        autoRefreshTask?.cancel()
        let interval = config.refreshIntervalSecs
        guard interval > 0 else { return }
        autoRefreshTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: UInt64(interval) * 1_000_000_000)
                self?.refresh()
            }
        }
    }

    /// The primary clock (the display time zone's, docs/sdd.md §9.4) first,
    /// then the secondaries in config order.
    private static func computeClocks(_ config: Config, now: Date) -> [ClockRow] {
        let selection = selectPrimaryClock(config.clocks, displayTimezone: config.displayTimezone)
        var primaryDay: Int?
        return ([selection.primary] + selection.secondaries).enumerated().map { index, clock in
            let tz = TimeZone(identifier: clock.tz) ?? TimeZone(identifier: "UTC")!
            let day = localDayNumber(now, tz)
            if primaryDay == nil { primaryDay = day }
            return ClockRow(
                label: clock.label,
                time: formatter("HH:mm:ss", tz).string(from: now),
                date: formatter("EEE, MMM d, yyyy", tz).string(from: now),
                weekday: formatter("EEE", tz).string(from: now),
                dayOffset: day - (primaryDay ?? day),
                lunar: index == 0 && clock.lunar ? lunarLabel(lunarDate(of: now, in: tz)) : nil
            )
        }
    }

    /// Clock formatters are rebuilt every second otherwise; cache by format + tz.
    private static var formatterCache: [String: DateFormatter] = [:]

    private static func formatter(_ format: String, _ tz: TimeZone) -> DateFormatter {
        let key = format + "|" + tz.identifier
        if let cached = formatterCache[key] { return cached }
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = tz
        f.dateFormat = format
        formatterCache[key] = f
        return f
    }

    /// Days since 1970-01-01 of `date`'s local calendar day in `tz`.
    private static func localDayNumber(_ date: Date, _ tz: TimeZone) -> Int {
        var local = Calendar(identifier: .gregorian)
        local.timeZone = tz
        let c = local.dateComponents([.year, .month, .day], from: date)
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZone(identifier: "UTC")!
        let midnight = utc.date(from: c) ?? date
        return Int((midnight.timeIntervalSince1970 / 86_400).rounded(.down))
    }

    /// The display time zone (docs/sdd.md §9.4, ADR-017): every time the app
    /// shows uses it, never the system time zone — except secondary clocks.
    var displayTimeZone: TimeZone {
        TimeZone(identifier: config.displayTimezone) ?? TimeZone(identifier: defaultDisplayTimezone)!
    }

    /// Label of the primary clock, e.g. `Beijing`, for hover texts.
    var displayTimeZoneLabel: String {
        clocks.first?.label ?? config.displayTimezone
    }

    /// Format an instant in the display time zone.
    func formatDisplayTime(_ date: Date, _ format: String) -> String {
        Self.formatter(format, displayTimeZone).string(from: date)
    }
}
