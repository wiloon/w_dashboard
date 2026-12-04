import SwiftUI

/// Clocks — the right half of the top "Now" card (docs/sdd.md §9, ADR-013).
/// One column per configured timezone; the first is the primary clock. The date is shown small / on hover
/// (Beijing & New York rarely differ from the local date).
struct ClocksView: View {
    @EnvironmentObject var appState: AppState

    var body: some View {
        HStack(alignment: .lastTextBaseline, spacing: 20) {
            ForEach(Array(appState.clocks.enumerated()), id: \.element.id) { index, clock in
                // The first configured clock is the primary one and is drawn
                // larger (docs/sdd.md §9); the rest keep the regular size.
                let primary = index == 0
                VStack(alignment: .leading, spacing: 2) {
                    Text(clock.label)
                        .font(primary ? .subheadline.weight(.semibold) : .caption)
                        .foregroundStyle(.secondary)
                    Text(clock.time)
                        .font(primary
                            ? .system(size: 34, weight: .semibold, design: .monospaced)
                            : .system(.title2, design: .monospaced))
                        .monospacedDigit()
                    Text(clock.date).font(.caption2).foregroundStyle(.tertiary)
                }
                .help(clock.date)
            }
        }
    }
}
