import SwiftUI
import WDashboardCore

/// Weather card (docs/sdd.md §9 item 4): today on the left — current
/// conditions plus today's high/low, feels-like, wind and precipitation —
/// and the next `forecast_days` days on the right (`splitDays`, §7.4.1).
struct WeatherView: View {
    @EnvironmentObject var appState: AppState

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Weather").font(.headline)
            if !appState.weatherConfigured {
                Text("Not configured").foregroundStyle(.secondary).font(.subheadline)
            } else if let report = appState.weatherReport {
                let split = splitDays(report)
                let forecastDays = appState.config.weather?.forecastDays ?? split.upcoming.count
                HStack(alignment: .top, spacing: 24) {
                    today(report, split.today)
                    upcoming(report, Array(split.upcoming.prefix(forecastDays)))
                }
            } else if let error = appState.weatherError {
                Text(error).foregroundStyle(.red).font(.subheadline)
            } else {
                Text("Loading…").foregroundStyle(.secondary).font(.subheadline)
            }
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 10).fill(.regularMaterial))
    }

    // ---------------- Left: today ----------------

    private func today(_ report: WeatherReport, _ day: WeatherDay?) -> some View {
        let unit = report.temperatureUnit
        let now = report.current
        return VStack(alignment: .leading, spacing: 2) {
            Text(report.locationLabel).font(.subheadline.bold())
            HStack(alignment: .center, spacing: 16) {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 8) {
                        Image(systemName: wmoSymbolName(now.weatherCode))
                            .symbolRenderingMode(.multicolor)
                            .font(.system(size: 32))
                        Text(temperatureString(now.temperature, unit))
                            .font(.system(size: 32, weight: .semibold))
                    }
                    Text(now.description).foregroundStyle(.secondary)
                }
                VStack(alignment: .leading, spacing: 3) {
                    if let day {
                        Text("H \(shortTemp(day.tempMax))  L \(shortTemp(day.tempMin))")
                            .font(.callout.weight(.semibold))
                    }
                    if let feels = now.apparentTemperature {
                        detail("Feels like \(temperatureString(feels, unit))")
                    }
                    if let wind = windString(now) {
                        detail(wind)
                    }
                    if let precip = day?.precipitationProbabilityMax {
                        detail("Precip \(precip)%")
                    }
                }
            }
            if let error = appState.weatherError {
                Text("Updated \(updatedTime(report.fetchedAt)) · retrying")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .help(error)
            }
        }
        .fixedSize()
    }

    private func detail(_ text: String) -> some View {
        Text(text).font(.caption).foregroundStyle(.secondary)
    }

    // ---------------- Right: upcoming days ----------------

    private func upcoming(_ report: WeatherReport, _ days: [WeatherDay]) -> some View {
        let tomorrow = report.current.date.flatMap(nextDate)
        return ScrollView(.horizontal, showsIndicators: false) {
            HStack(alignment: .top, spacing: 12) {
                ForEach(Array(days.enumerated()), id: \.element.date) { index, day in
                    VStack(spacing: 4) {
                        Text(index == 0 && day.date == tomorrow ? "Tomorrow" : dayTitle(day.date))
                            .font(.caption2.weight(.semibold))
                        Image(systemName: wmoSymbolName(day.weatherCode))
                            .symbolRenderingMode(.multicolor)
                            .font(.system(size: 20))
                        Text(day.description)
                            .font(.caption)
                            .multilineTextAlignment(.center)
                            .lineLimit(2)
                        Text(temperatureString(day.tempMax, report.temperatureUnit)).font(.caption.bold())
                        Text(temperatureString(day.tempMin, report.temperatureUnit))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        if let precip = day.precipitationProbabilityMax {
                            Text("precip \(precip)%").font(.caption2).foregroundStyle(.blue)
                        }
                    }
                    .frame(width: 92)
                }
            }
        }
    }
}

// ---------------- Formatting helpers ----------------

private func temperatureString(_ value: Double, _ unit: String) -> String {
    let symbol = unit == "fahrenheit" ? "°F" : "°C"
    return String(format: "%.1f%@", value, symbol)
}

/// `6.0°` — the unit is already shown next to the current temperature.
private func shortTemp(_ value: Double) -> String {
    String(format: "%.1f°", value)
}

/// `Wind NW 4 (22 km/h)`; `Wind 4 (22 km/h)` without a direction; nil without a speed.
private func windString(_ now: WeatherNow) -> String? {
    guard let speed = now.windSpeed else { return nil }
    let kmh = Int(speed.rounded())
    let level = windBeaufort(speed)
    if let direction = now.windDirection {
        return "Wind \(windCompass(direction)) \(level) (\(kmh) km/h)"
    }
    return "Wind \(level) (\(kmh) km/h)"
}

/// Dates in the report are calendar dates (`YYYY-MM-DD`), not instants, so
/// they are handled in a fixed Gregorian/UTC calendar (§9 item 4).
private let utcCalendar: Calendar = {
    var c = Calendar(identifier: .gregorian)
    c.timeZone = TimeZone(identifier: "UTC")!
    return c
}()

private let isoDateFormatter: DateFormatter = {
    let f = DateFormatter()
    f.calendar = utcCalendar
    f.timeZone = utcCalendar.timeZone
    f.locale = Locale(identifier: "en_US_POSIX")
    f.dateFormat = "yyyy-MM-dd"
    return f
}()

private let dayTitleFormatter: DateFormatter = {
    let f = DateFormatter()
    f.calendar = utcCalendar
    f.timeZone = utcCalendar.timeZone
    f.locale = Locale(identifier: "en_US_POSIX")
    f.dateFormat = "EEE MM/dd"
    return f
}()

/// `2024-12-06` → `Fri 12/06`.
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
