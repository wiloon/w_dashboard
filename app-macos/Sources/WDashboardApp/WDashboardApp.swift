import SwiftUI

@main
struct WDashboardApp: App {
    @StateObject private var appState = AppState()
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @Environment(\.openWindow) private var openWindow

    var body: some Scene {
        WindowGroup(id: "main") {
            ContentView()
                .environmentObject(appState)
                .onAppear {
                    appDelegate.statusItemController.onSelect = {
                        NSApp.activate(ignoringOtherApps: true)
                        if let window = NSApp.windows.first(where: { $0.styleMask.contains(.titled) }) {
                            if window.isMiniaturized {
                                window.deminiaturize(nil)
                            }
                            window.makeKeyAndOrderFront(nil)
                        } else {
                            openWindow(id: "main")
                        }
                    }
                    // Menu-bar time follows the display time zone (SDD §9.4).
                    appDelegate.statusItemController.setDisplayTimeZone(appState.displayTimeZone)
                    // Drive the menu-bar icon from pomodoro phase changes (SDD §11.4).
                    appState.onPomodoroPhaseChange = { phase in
                        appDelegate.statusItemController.setPomodoroPhase(phase)
                    }
                    // …and from the idle "start a focus" nudge (§11.4 step 8).
                    appState.onPomodoroNudgeChange = { nudging in
                        appDelegate.statusItemController.setPomodoroNudge(nudging)
                    }
                    // …the repeat reminder's Dock bounce and the overtime badge (§11.4 steps 3, 9).
                    appState.onPomodoroReminder = {
                        appDelegate.statusItemController.remindAgain()
                    }
                    appState.onPomodoroOvertimeChange = { minutes in
                        appDelegate.statusItemController.setPomodoroOvertime(minutes: minutes)
                    }
                }
                .onChange(of: appState.config.displayTimezone) { _ in
                    appDelegate.statusItemController.setDisplayTimeZone(appState.displayTimeZone)
                }
        }
        // Fits Now + Weather without the empty band below (docs/sdd.md §9).
        .defaultSize(width: 920, height: 520)
    }
}
