import SwiftUI
import WDashboardCore

/// Weather card (docs/sdd.md §9 item 4). Two clearly separate regions, split
/// by `splitDays` (§7.4.1): TODAY on the left, in a tinted inset block, and
/// NEXT N DAYS on the right, one aligned row per day with a temperature range
/// bar. Temperatures keep the source's one decimal; the unit symbol appears
/// only on the current temperature.
struct WeatherView: View {
    @EnvironmentObject var appState: AppState

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                Text("Weather").font(.headline)
                if let label = appState.weatherReport?.locationLabel, !label.isEmpty {
                    Text("· \(label)").font(.headline).foregroundStyle(.secondary)
                }
            }
            if !appState.weatherConfigured {
                Text("Not configured").foregroundStyle(.secondary).font(.subheadline)
            } else if let report = appState.weatherReport {
                let split = splitDays(report)
                let forecastDays = appState.config.weather?.forecastDays ?? split.upcoming.count
                let days = Array(split.upcoming.prefix(forecastDays))
                HStack(alignment: .top, spacing: 28) {
                    TodayPanel(report: report, today: split.today, error: appState.weatherError)
                    UpcomingPanel(report: report, days: days)
                }
            } else if let error = appState.weatherError {
                Text(error).foregroundStyle(.red).font(.subheadline)
            } else {
                Text("Loading…").foregroundStyle(.secondary).font(.subheadline)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 10).fill(.regularMaterial))
    }
}

/// Small all-caps region title (`TODAY`, `NEXT 5 DAYS`).
private struct RegionTitle: View {
    let text: String

    var body: some View {
        Text(text.uppercased())
            .font(.system(size: 11, weight: .semibold))
            .tracking(1.2)
            .foregroundStyle(.secondary)
    }
}

// ---------------- Left: today ----------------

private struct TodayPanel: View {
    let report: WeatherReport
    let today: WeatherDay?
    let error: String?

    var body: some View {
        let now = report.current
        VStack(alignment: .leading, spacing: 8) {
            RegionTitle(text: "Today")
            HStack(alignment: .center, spacing: 10) {
                Image(systemName: wmoSymbolName(now.weatherCode))
                    .symbolRenderingMode(.multicolor)
                    .font(.system(size: 36))
                VStack(alignment: .leading, spacing: 0) {
                    Text(temperatureWithUnit(now.temperature, report.temperatureUnit))
                        .font(.system(size: 34, weight: .semibold))
                        .monospacedDigit()
                    Text(now.description)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
            }
            if let today {
                Text("H \(degrees(today.tempMax))   L \(degrees(today.tempMin))")
                    .font(.body.weight(.semibold))
                    .monospacedDigit()
            }
            VStack(alignment: .leading, spacing: 4) {
                if let feels = now.apparentTemperature {
                    DetailRow(symbol: "thermometer.medium", text: "Feels like \(degrees(feels))")
                }
                if let wind = windText(now) {
                    DetailRow(symbol: "wind", text: wind)
                }
                if let precip = today?.precipitationProbabilityMax {
                    DetailRow(symbol: "drop.fill", text: "Precip \(precip)%")
                }
            }
            if let error {
                Text("Updated \(updatedTime(report.fetchedAt)) · retrying")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .help(error)
            }
        }
        .padding(14)
        .frame(minWidth: 220, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 10).fill(Color.primary.opacity(0.05)))
        .fixedSize(horizontal: true, vertical: false)
    }
}

private struct DetailRow: View {
    let symbol: String
    let text: String

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: symbol)
                .frame(width: 16)
            Text(text).monospacedDigit()
        }
        .font(.callout)
        .foregroundStyle(.secondary)
    }
}

// ---------------- Right: upcoming days ----------------

private struct UpcomingPanel: View {
    let report: WeatherReport
    let days: [WeatherDay]

    var body: some View {
        let tomorrow = report.current.date.flatMap(nextDate)
        let low = days.map(\.tempMin).min() ?? 0
        let high = days.map(\.tempMax).max() ?? 0
        VStack(alignment: .leading, spacing: 8) {
            RegionTitle(text: "Next \(days.count) days")
            Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 10) {
                ForEach(Array(days.enumerated()), id: \.element.date) { index, day in
                    GridRow(alignment: .center) {
                        Text(index == 0 && day.date == tomorrow ? "Tomorrow" : dayTitle(day.date))
                            .font(.callout.weight(.medium))
                            .frame(width: 82, alignment: .leading)
                        Image(systemName: wmoSymbolName(day.weatherCode))
                            .symbolRenderingMode(.multicolor)
                            .font(.system(size: 18))
                            .frame(width: 26)
                            .help(day.description)
                        Group {
                            if let precip = day.precipitationProbabilityMax {
                                HStack(spacing: 2) {
                                    Image(systemName: "drop.fill").font(.caption2)
                                    Text("\(precip)%")
                                }
                            } else {
                                Text("")
                            }
                        }
                        .font(.callout)
                        .foregroundStyle(.blue)
                        .frame(width: 52, alignment: .leading)
                        Text(degrees(day.tempMin))
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                            .frame(width: 48, alignment: .trailing)
                        RangeBar(low: low, high: high, dayMin: day.tempMin, dayMax: day.tempMax)
                            .frame(minWidth: 100, maxWidth: .infinity)
                            .gridColumnAlignment(.leading)
                        Text(degrees(day.tempMax))
                            .font(.callout.weight(.semibold))
                            .monospacedDigit()
                            .frame(width: 48, alignment: .leading)
                    }
                }
            }
        }
        .padding(.vertical, 14)
    }
}

/// One day's `[min, max]` drawn on the shared axis of all shown days
/// (docs/sdd.md §9 item 4), cool-to-warm gradient.
private struct RangeBar: View {
    let low: Double
    let high: Double
    let dayMin: Double
    let dayMax: Double

    var body: some View {
        GeometryReader { geo in
            let span = max(high - low, 0.1)
            let start = (dayMin - low) / span * geo.size.width
            let width = max((dayMax - dayMin) / span * geo.size.width, 6)
            ZStack(alignment: .leading) {
                Capsule().fill(Color.secondary.opacity(0.15))
                Capsule()
                    .fill(LinearGradient(colors: [.cyan, .yellow, .orange], startPoint: .leading, endPoint: .trailing))
                    .frame(width: width)
                    .offset(x: min(start, geo.size.width - width))
            }
        }
        .frame(height: 6)
    }
}

// ---------------- Formatting helpers ----------------

/// `10.6°C` — only the current temperature carries the unit.
private func temperatureWithUnit(_ value: Double, _ unit: String) -> String {
    degrees(value) + (unit == "fahrenheit" ? "F" : "C")
}

/// `9.0°` — Open-Meteo temperatures have one decimal; keep it.
private func degrees(_ value: Double) -> String {
    String(format: "%.1f°", value)
}

/// `SW 2 · 8 km/h`; `2 · 8 km/h` without a direction; nil without a speed.
private func windText(_ now: WeatherNow) -> String? {
    guard let speed = now.windSpeed else { return nil }
    let tail = "\(windBeaufort(speed)) · \(Int(speed.rounded())) km/h"
    guard let direction = now.windDirection else { return tail }
    return "\(windCompass(direction)) \(tail)"
}

/// Dates in the report are calendar dates (`YYYY-MM-DD`), not instants, so
/// they are handled in a fixed Gregorian/UTC calendar (§9 item 4).
private let utcCalendar: Calendar = {
    var c = Calendar(identifier: .gregorian)
    c.timeZone = TimeZone(identifier: "UTC")!
    return c
}()

private func utcFormatter(_ format: String) -> DateFormatter {
    let f = DateFormatter()
    f.calendar = utcCalendar
    f.timeZone = utcCalendar.timeZone
    f.locale = Locale(identifier: "en_US_POSIX")
    f.dateFormat = format
    return f
}

private let isoDateFormatter = utcFormatter("yyyy-MM-dd")
private let dayTitleFormatter = utcFormatter("EEE MM/dd")

/// `2026-12-06` → `Sun 12/06`.
private func dayTitle(_ date: String) -> String {
    isoDateFormatter.date(from: date).map(dayTitleFormatter.string(from:)) ?? date
}

private func nextDate(_ date: String) -> String? {
    isoDateFormatter.date(from: date)
        .flatMap { utcCalendar.date(byAdding: .day, value: 1, to: $0) }
        .map(isoDateFormatter.string(from:))
}

private let updatedFormatter: DateFormatter = {
    let f = DateFormatter()
    f.dateFormat = "HH:mm"
    return f
}()

private func updatedTime(_ unix: Int64) -> String {
    updatedFormatter.string(from: Date(timeIntervalSince1970: TimeInterval(unix)))
}
