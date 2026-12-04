import SwiftUI

/// Clocks — the right half of the top "Now" card (docs/sdd.md §9 item 1,
/// ADR-006 / ADR-013). The first configured clock is the primary one: large
/// time, the full date and optionally the Chinese lunar date. The others show
/// their date only when it differs from the primary clock's.
struct ClocksView: View {
    @EnvironmentObject var appState: AppState

    var body: some View {
        HStack(alignment: .top, spacing: 32) {
            if let primary = appState.clocks.first {
                VStack(alignment: .leading, spacing: 4) {
                    Text(primary.label)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.secondary)
                    Text(primary.time)
                        .font(.system(size: 40, weight: .semibold, design: .monospaced))
                        .monospacedDigit()
                    Text(primary.date)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                    if let lunar = primary.lunar {
                        Text(lunar)
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            ForEach(appState.clocks.dropFirst()) { clock in
                VStack(alignment: .leading, spacing: 4) {
                    Text(clock.label)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    Text(clock.time)
                        .font(.system(.title2, design: .monospaced))
                        .monospacedDigit()
                    if clock.dayOffset != 0 {
                        Text("\(clock.weekday) · \(clock.dayOffset > 0 ? "+" : "-")\(abs(clock.dayOffset)) day")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                // Align the secondary clocks' time with the primary's label row + a bit.
                .padding(.top, 10)
                .help(clock.date)
            }
        }
    }
}
