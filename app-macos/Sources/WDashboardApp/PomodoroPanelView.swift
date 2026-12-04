import SwiftUI
import WDashboardCore

/// Pomodoro controls — the left half of the top "Now" card (docs/sdd.md §9 / §11.4
/// step 2, ADR-013). Renders `appState.pomodoro` and posts `PomodoroEvent`s; all
/// logic is in the core. The `*Ended` highlight border wraps only this subview,
/// never the clocks sharing the card.
struct PomodoroPanelView: View {
    @EnvironmentObject var appState: AppState

    private var view: PomodoroView { appState.pomodoro }

    var body: some View {
        HStack(alignment: .center, spacing: 20) {
            ring

            // The primary button is centred on the ring; `Stop` floats below it
            // and takes no part in that alignment (docs/sdd.md §9 item 1).
            Group {
                // One toggle button that walks the cycle Focus → Break → Focus…
                // (ADR-012 「Next」). Its label always names the *next* click, and
                // in a `*Ended` phase that same click also acknowledges the alert.
                // It is the most-clicked control in the app, hence the large
                // 44pt-tall capsule (docs/sdd.md §9 item 1).
                Button { appState.pomodoroEvent(primaryEvent) } label: {
                    Label(primaryLabel, systemImage: primaryEvent == .startBreak ? "cup.and.saucer.fill" : "play.fill")
                }
                .buttonStyle(PrimaryCapsuleButtonStyle(color: primaryColor))
                .keyboardShortcut(.return, modifiers: .command)
                .help("\(primaryLabel) (⌘↩)")
            }
            .overlay(alignment: .bottom) {
                Button { appState.pomodoroEvent(.stop) } label: {
                    Label("Stop", systemImage: "stop.fill")
                        .font(.callout)
                }
                .buttonStyle(.borderless)
                .foregroundStyle(.secondary)
                // Hidden in Idle but keeps its space, so starting a focus
                // does not shift the layout (docs/sdd.md §9 item 1).
                .disabled(view.phase == .idle)
                .opacity(view.phase == .idle ? 0 : 1)
                .accessibilityHidden(view.phase == .idle)
                .offset(y: 32)
            }
        }
        // The alert border sits just outside the content, so the ring's left
        // edge lines up with the other cards' 16pt inset (§9 Dashboard).
        .overlay(
            RoundedRectangle(cornerRadius: 12)
                .strokeBorder(view.alerting ? accent : Color.clear, lineWidth: 2)
                .padding(-8)
        )
    }

    /// Circular progress ring with the phase and the remaining / overtime
    /// time stacked inside (ADR-013, docs/sdd.md §9 item 1).
    private var ring: some View {
        ZStack {
            // Strokes are drawn inward so the ring's outer edge sits exactly on
            // the card's 16pt inset (docs/sdd.md §9 item 1).
            Circle()
                .strokeBorder(Color.secondary.opacity(0.2), lineWidth: 8)
            Circle()
                .inset(by: 4)
                .trim(from: 0, to: max(0.0, min(1.0, view.progress)))
                .stroke(accent, style: StrokeStyle(lineWidth: 8, lineCap: .round))
                .rotationEffect(.degrees(-90))
            VStack(spacing: 2) {
                Text(phaseLabel.uppercased())
                    .font(.system(size: 11, weight: .semibold))
                    .tracking(1.2)
                    .foregroundStyle(view.phase == .idle ? Color.secondary : accent)
                Text(timeLabel)
                    .font(.system(size: 28, weight: .medium))
                    .foregroundStyle(view.alerting ? accent : (view.phase == .idle ? Color.secondary : Color.primary))
                    .monospacedDigit()
            }
        }
        .frame(width: 120, height: 120)
        .animation(.linear(duration: 0.25), value: view.progress)
    }

    /// Fill of the primary button: the colour of the phase it starts (focus
    /// green / break blue), or the alert colour while a `*Ended` waits.
    private var primaryColor: Color {
        if view.alerting { return accent }
        return primaryEvent == .startBreak ? .blue : .green
    }

    /// Focus / FocusEnded → the next click starts a break; every other phase
    /// (Idle, Break, BreakEnded) → the next click starts a focus segment.
    private var primaryEvent: PomodoroEvent {
        switch view.phase {
        case .focus, .focusEnded: return .startBreak
        case .idle, .brk, .breakEnded: return .startFocus
        }
    }

    private var primaryLabel: String {
        primaryEvent == .startBreak ? "Start break" : "Start focus"
    }

    private var phaseLabel: String {
        switch view.phase {
        case .idle: return "Idle"
        case .focus: return "Focus"
        case .brk: return "Break"
        case .focusEnded: return "Focus done"
        case .breakEnded: return "Break done"
        }
    }

    private var timeLabel: String {
        switch view.phase {
        // Preview the focus length the primary button will start.
        case .idle: return Self.mmss(Int64(appState.config.pomodoro.focusMinutes) * 60)
        case .focus, .brk: return Self.mmss(view.remainingSecs)
        case .focusEnded, .breakEnded: return "+" + Self.mmss(view.overtimeSecs)
        }
    }

    private var accent: Color {
        switch view.phase {
        case .idle: return .gray
        case .focus: return .green
        case .brk: return .blue
        case .focusEnded: return .red
        case .breakEnded: return .orange
        }
    }

    private static func mmss(_ secs: Int64) -> String {
        let s = max(0, secs)
        return String(format: "%d:%02d", s / 60, s % 60)
    }
}

/// Large capsule button for the pomodoro's primary action (docs/sdd.md §9 item 1):
/// 44pt tall, ~168pt wide, white label on the phase colour.
private struct PrimaryCapsuleButtonStyle: ButtonStyle {
    let color: Color

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 15, weight: .semibold))
            .foregroundStyle(.white)
            .frame(width: 168, height: 44)
            .background(Capsule().fill(color.opacity(configuration.isPressed ? 0.75 : 1)))
            .contentShape(Capsule())
            .scaleEffect(configuration.isPressed ? 0.98 : 1)
            .animation(.easeOut(duration: 0.1), value: configuration.isPressed)
    }
}
