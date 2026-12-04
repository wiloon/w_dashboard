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
        // No card title: like the Now card, the small all-caps region titles
        // (`TODAY · DALIAN`, `NEXT 5 DAYS`) lead the eye (docs/sdd.md §9 item 4).
        VStack(alignment: .leading, spacing: 10) {
            if !appState.weatherConfigured {
                RegionTitle(text: "Weather")
                Text("Not configured").foregroundStyle(.secondary).font(.subheadline)
            } else if let report = appState.weatherReport {
                let split = splitDays(report)
                let forecastDays = appState.config.weather?.forecastDays ?? split.upcoming.count
                let days = Array(split.upcoming.prefix(forecastDays))
                HStack(alignment: .top, spacing: 28) {
                    TodayPanel(
                        report: report, today: split.today, error: appState.weatherError,
                        updatedAge: relativeAge(now: Int64(Date().timeIntervalSince1970), then: report.fetchedAt),
                        updatedAt: "\(appState.formatDisplayTime(Date(timeIntervalSince1970: TimeInterval(report.fetchedAt)), "HH:mm")) (\(appState.displayTimeZoneLabel))")
                    UpcomingPanel(report: report, days: days)
                }
            } else if let error = appState.weatherError {
                RegionTitle(text: "Weather")
                Text(error).foregroundStyle(.red).font(.subheadline)
            } else {
                RegionTitle(text: "Weather")
                Text("Loading…").foregroundStyle(.secondary).font(.subheadline)
            }
        }
        .padding(16)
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
    /// `9 min ago` (§9.4 `relative_age`).
    let updatedAge: String
    /// `16:41 (Beijing)` — the absolute time in the display time zone, for hover.
    let updatedAt: String

    var body: some View {
        let now = report.current
        VStack(alignment: .leading, spacing: 8) {
            RegionTitle(text: report.locationLabel.isEmpty ? "Today" : "Today · \(report.locationLabel)")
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
                        .foregroundStyle(.secondary)
                }
                if let wind = windText(now) {
                    DetailRow(symbol: "wind", text: wind)
                        .foregroundStyle(.secondary)
                        .help(windHelp(now) ?? wind)
                }
                if let precip = today?.precipitationProbabilityMax {
                    let kind = precipKind(
                        weatherCode: today?.weatherCode ?? now.weatherCode,
                        tempMax: today?.tempMax ?? now.temperature,
                        temperatureUnit: report.temperatureUnit)
                    PrecipLabel(kind: kind, percent: precip, prefix: "Precip ")
                }
            }
            // Always-on freshness line (§8, §9.4): relative age, so it never
            // depends on a time zone; the absolute time is in the hover.
            Text("Updated \(updatedAge)" + (error == nil ? "" : " · retrying"))
                .font(.caption)
                .foregroundStyle(.secondary)
                .help("Updated \(updatedAt)" + (error.map { "\n\($0)" } ?? ""))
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
                        // Fixed frame: rain / snow glyphs are taller than a
                        // plain cloud and must not stretch the row (§9 item 4).
                        Image(systemName: wmoSymbolName(day.weatherCode))
                            .symbolRenderingMode(.multicolor)
                            .font(.system(size: 18))
                            .frame(width: 26, height: 22)
                            .help(day.description)
                        Group {
                            if let precip = day.precipitationProbabilityMax {
                                let kind = precipKind(
                                    weatherCode: day.weatherCode, tempMax: day.tempMax,
                                    temperatureUnit: report.temperatureUnit)
                                PrecipLabel(kind: kind, percent: precip, prefix: "")
                            } else {
                                Text("")
                            }
                        }
                        .font(.callout)
                        .frame(width: 56, alignment: .leading)
                        Text(degrees(day.tempMin))
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                            .frame(width: 48, alignment: .trailing)
                        RangeBar(
                            low: low, high: high, dayMin: day.tempMin, dayMax: day.tempMax,
                            unit: report.temperatureUnit)
                            .frame(minWidth: 100, maxWidth: 240)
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
/// (docs/sdd.md §9 item 4). The gradient spans the whole axis and is coloured
/// by absolute temperature, so each row only reveals its own stretch: a cold
/// day reads blue, a warm one orange.
private struct RangeBar: View {
    let low: Double
    let high: Double
    let dayMin: Double
    let dayMax: Double
    let unit: String

    var body: some View {
        GeometryReader { geo in
            let span = max(high - low, 0.1)
            let width = max((dayMax - dayMin) / span * geo.size.width, 6)
            let start = min((dayMin - low) / span * geo.size.width, geo.size.width - width)
            ZStack(alignment: .leading) {
                Capsule().fill(Color.secondary.opacity(0.15))
                LinearGradient(stops: axisStops, startPoint: .leading, endPoint: .trailing)
                    .mask(
                        Capsule()
                            .frame(width: width)
                            .offset(x: start)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    )
            }
        }
        .frame(height: 6)
    }

    /// Colour stops along the axis `low…high`, sampled from the fixed scale.
    private var axisStops: [Gradient.Stop] {
        let samples = 12
        return (0...samples).map { i in
            let fraction = Double(i) / Double(samples)
            let temp = low + (high - low) * fraction
            return Gradient.Stop(color: temperatureColor(celsius: toCelsius(temp, unit)), location: fraction)
        }
    }
}

/// Fixed temperature colour scale in °C (docs/sdd.md §9 item 4).
private let temperatureScale: [(celsius: Double, r: Double, g: Double, b: Double)] = [
    (-20, 0x58, 0x56, 0xD6),
    (-10, 0x00, 0x7A, 0xFF),
    (0, 0x32, 0xAD, 0xE6),
    (10, 0x34, 0xC7, 0x59),
    (18, 0xFF, 0xCC, 0x00),
    (26, 0xFF, 0x95, 0x00),
    (34, 0xFF, 0x3B, 0x30),
]

private func temperatureColor(celsius t: Double) -> Color {
    let scale = temperatureScale
    if t <= scale[0].celsius { return rgb(scale[0]) }
    for (a, b) in zip(scale, scale.dropFirst()) where t <= b.celsius {
        let f = (t - a.celsius) / (b.celsius - a.celsius)
        return Color(
            red: (a.r + (b.r - a.r) * f) / 255,
            green: (a.g + (b.g - a.g) * f) / 255,
            blue: (a.b + (b.b - a.b) * f) / 255)
    }
    return rgb(scale[scale.count - 1])
}

private func rgb(_ s: (celsius: Double, r: Double, g: Double, b: Double)) -> Color {
    Color(red: s.r / 255, green: s.g / 255, blue: s.b / 255)
}

private func toCelsius(_ value: Double, _ unit: String) -> Double {
    unit == "fahrenheit" ? (value - 32) * 5 / 9 : value
}

/// Drop or snowflake (§7.4.1 `precip_kind`).
private func precipSymbol(_ kind: PrecipKind) -> String {
    kind == .snow ? "snowflake" : "drop.fill"
}

/// Precipitation chance (§9 item 4). Below 20% it is noise: all grey. From
/// 20% up the icon turns blue and the text goes primary + semibold — the text
/// is never blue, since blue already means "cold" on the range bars.
private struct PrecipLabel: View {
    let kind: PrecipKind
    let percent: Int
    let prefix: String

    var body: some View {
        let notable = percent >= 20
        HStack(spacing: prefix.isEmpty ? 3 : 6) {
            Image(systemName: precipSymbol(kind))
                .font(prefix.isEmpty ? .caption2 : .callout)
                .frame(width: prefix.isEmpty ? nil : 16)
                .foregroundStyle(notable ? Color.blue : Color.secondary)
            Text("\(prefix)\(percent)%")
                .fontWeight(notable ? .semibold : .regular)
                .foregroundStyle(notable ? Color.primary : Color.secondary)
                .monospacedDigit()
        }
        .font(.callout)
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

/// Hover text for the wind row: `Wind from SW (231°) · Beaufort force 2 · 7.6 km/h`.
private func windHelp(_ now: WeatherNow) -> String? {
    guard let speed = now.windSpeed else { return nil }
    let force = "Beaufort force \(windBeaufort(speed)) · \(String(format: "%.1f", speed)) km/h"
    guard let direction = now.windDirection else { return "Wind · \(force)" }
    return "Wind from \(windCompass(direction)) (\(direction)°) · \(force)"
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
