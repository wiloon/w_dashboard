// Menu bar (status bar) item. Click summons the main window.
//
// The item always shows the current Beijing time as `HH:mm`, preceded by a
// leading glyph that tracks the pomodoro phase (docs/sdd.md §11.4, ADR-012):
//   - idle:            the w_dashboard glyph (amber `timer` while the idle
//                      nudge flashes)
//   - focus / break:   a `timer` glyph
//   - *Ended (alert):  a solid red (focus) / orange (break) capsule with a white
//                      `bell.fill` + time, flashing against a plain template
//                      frame of the same size, until acknowledged. The Dock icon
//                      bounces and carries a `+M` overtime badge meanwhile.
// The clock rolls over each minute via `clockTimer`.
//
// Kept separate from WDashboardApp.swift since NSStatusItem setup is AppKit.

import AppKit
import SwiftUI
import WDashboardCore

final class StatusItemController: NSObject {
    private var statusItem: NSStatusItem?

    /// Set by the App once it has access to `openWindow`.
    var onSelect: (() -> Void)?

    private var phase: PomodoroPhase = .idle
    /// Idle "start a focus" nudge (docs/sdd.md §11.4 step 8). Flashes
    /// the item amber while idle; the `*Ended` alert outranks it.
    private var nudging = false
    private var flashOn = true
    private var flashTimer: Timer?
    private var attentionRequest: Int?

    /// Ticks every second; redraws only when the `HH:mm` actually rolls over.
    private var clockTimer: Timer?
    private var clockLabel = ""

    // Flash rhythm (docs/sdd.md §11.4 step 3): the alert stays mostly lit and
    // blinks off briefly; the gentler idle nudge keeps an even beat.
    private static let alertOnSecs: TimeInterval = 0.9
    private static let alertOffSecs: TimeInterval = 0.4
    private static let nudgeBeatSecs: TimeInterval = 0.65

    /// Menu-bar time in the display time zone (docs/sdd.md §9.1 / §9.4,
    /// ADR-017), not the system one. Set from `general.display_timezone`.
    private let clockFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(identifier: "Asia/Shanghai")
        f.dateFormat = "HH:mm"
        return f
    }()

    func setDisplayTimeZone(_ timeZone: TimeZone) {
        guard clockFormatter.timeZone != timeZone else { return }
        clockFormatter.timeZone = timeZone
        render()
    }

    private var alerting: Bool { phase == .focusEnded || phase == .breakEnded }

    func setup() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let button = item.button {
            button.action = #selector(handleClick)
            button.target = self
            button.imagePosition = .imageOnly
        }
        statusItem = item
        render()

        clockTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            guard let self else { return }
            if clockFormatter.string(from: Date()) != self.clockLabel {
                self.render()
            }
        }

        // Pick up a "Reduce motion" toggle without waiting for the next phase change.
        NSWorkspace.shared.notificationCenter.addObserver(
            self, selector: #selector(accessibilityOptionsChanged),
            name: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil)
    }

    /// Called from the UI whenever the pomodoro phase changes (docs/sdd.md §11.4).
    func setPomodoroPhase(_ phase: PomodoroPhase) {
        self.phase = phase
        updateFlashing()
    }

    /// Called from the UI when the idle nudge turns on or off (docs/sdd.md §11.4 step 8).
    func setPomodoroNudge(_ on: Bool) {
        nudging = on
        updateFlashing()
    }

    /// Dock badge with the whole minutes of overtime while `*Ended`; nil clears it
    /// (docs/sdd.md §11.4 step 3). Unlike the bounce, it survives activating the app.
    func setPomodoroOvertime(minutes: Int64?) {
        NSApp.dockTile.badgeLabel = minutes.map { "+\($0)" }
    }

    /// A repeat reminder fired (docs/sdd.md §11.4 step 9): bounce the Dock again,
    /// since the previous bounce stops once the app has been activated.
    func remindAgain() {
        guard alerting else { return }
        if let request = attentionRequest {
            NSApp.cancelUserAttentionRequest(request)
        }
        attentionRequest = NSApp.requestUserAttention(.criticalRequest)
    }

    @objc private func accessibilityOptionsChanged() {
        updateFlashing()
    }

    /// (Re)start or stop the flash timer and Dock bounce for whichever reason the
    /// item should be drawing attention: the `*Ended` alert, or the idle nudge.
    private func updateFlashing() {
        let shouldFlash = alerting || (nudging && phase == .idle)
        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion

        flashTimer?.invalidate()
        flashTimer = nil
        flashOn = true
        if shouldFlash && !reduceMotion {
            scheduleFlash()
        }

        // The Dock bounce is reserved for the `*Ended` alert — the idle nudge
        // is the gentler of the two and only flashes the menu-bar item.
        if alerting {
            if attentionRequest == nil {
                attentionRequest = NSApp.requestUserAttention(.criticalRequest)
            }
        } else if let request = attentionRequest {
            NSApp.cancelUserAttentionRequest(request)
            attentionRequest = nil
        }

        render()
    }

    /// One flash beat; re-arms itself so the on / off halves can differ in length.
    private func scheduleFlash() {
        let duration: TimeInterval =
            alerting
            ? (flashOn ? Self.alertOnSecs : Self.alertOffSecs)
            : Self.nudgeBeatSecs
        flashTimer = Timer.scheduledTimer(withTimeInterval: duration, repeats: false) { [weak self] _ in
            guard let self else { return }
            self.flashOn.toggle()
            self.render()
            self.scheduleFlash()
        }
    }

    private func render() {
        guard let button = statusItem?.button else { return }
        clockLabel = clockFormatter.string(from: Date())
        button.title = ""
        button.attributedTitle = NSAttributedString(string: "")
        let image = Self.statusImage(phase: phase, time: clockLabel, flashOn: flashOn, nudging: nudging)
        button.image = image
        button.imagePosition = .imageOnly
    }

    // MARK: - Drawing

    /// Glyph + time drawn into a *single* image so the menu-bar item reads as one
    /// object. Non-alert phases are a template image (the system tints it to match
    /// the menu bar and inverts it as a unit when the menu opens).
    private static func statusImage(phase: PomodoroPhase, time: String, flashOn: Bool, nudging: Bool)
        -> NSImage
    {
        switch phase {
        case .focusEnded:
            return alertImage(time: time, fill: .systemRed, lit: flashOn)
        case .breakEnded:
            return alertImage(time: time, fill: .systemOrange, lit: flashOn)
        case .idle where nudging:
            // Amber idle nudge: the whole glyph + time tinted, dimmed on the off beat.
            let amber = NSColor(calibratedRed: 0.96, green: 0.65, blue: 0.14, alpha: 1)
            let content = contentImage(symbol: "timer", time: time, weight: .regular)
            let image = tinted(content, flashOn ? amber : amber.withAlphaComponent(0.25))
            image.isTemplate = false
            return image
        case .idle:
            let image = contentImage(symbol: "square.grid.2x2", time: time, weight: .regular)
            image.isTemplate = true
            return image
        case .focus, .brk:
            let image = contentImage(symbol: "timer", time: time, weight: .regular)
            image.isTemplate = true
            return image
        }
    }

    /// The `*Ended` alert (docs/sdd.md §11.4 step 3). Lit: a solid capsule in
    /// `fill` with white semibold `bell.fill` + time. Unlit: the same glyph and
    /// time as a plain template, drawn at the capsule's size so neighbouring
    /// menu-bar items don't shift as it flashes.
    private static func alertImage(time: String, fill: NSColor, lit: Bool) -> NSImage {
        let content = contentImage(symbol: "bell.fill", time: time, weight: .semibold)
        let padX: CGFloat = 6
        let padY: CGFloat = 1.5
        let size = NSSize(
            width: ceil(content.size.width + padX * 2),
            height: ceil(content.size.height + padY * 2))
        let foreground = lit ? tinted(content, .white) : content

        let image = NSImage(size: size, flipped: false) { rect in
            if lit {
                fill.setFill()
                NSBezierPath(
                    roundedRect: rect, xRadius: rect.height / 2, yRadius: rect.height / 2
                ).fill()
            }
            foreground.draw(
                in: NSRect(
                    x: padX, y: padY,
                    width: content.size.width, height: content.size.height))
            return true
        }
        image.isTemplate = !lit
        return image
    }

    /// Glyph + `HH:mm` in opaque black on transparent; callers tint it or mark it
    /// as a template.
    private static func contentImage(symbol: String, time: String, weight: NSFont.Weight) -> NSImage {
        let font = NSFont.monospacedDigitSystemFont(ofSize: NSFont.systemFontSize, weight: weight)
        let glyph = NSImage(systemSymbolName: symbol, accessibilityDescription: "w_dashboard")!
            .withSymbolConfiguration(.init(pointSize: font.pointSize, weight: weight, scale: .small))!

        let attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: NSColor.black]
        let textSize = (time as NSString).size(withAttributes: attrs)

        let gap: CGFloat = 3
        let width = ceil(glyph.size.width + gap + textSize.width)
        let height = ceil(max(glyph.size.height, textSize.height))

        return NSImage(size: NSSize(width: width, height: height), flipped: false) { rect in
            let glyphRect = NSRect(
                x: 0, y: ((rect.height - glyph.size.height) / 2).rounded(),
                width: glyph.size.width, height: glyph.size.height)
            glyph.draw(in: glyphRect)
            (time as NSString).draw(
                at: NSPoint(x: glyph.size.width + gap, y: ((rect.height - textSize.height) / 2).rounded()),
                withAttributes: attrs)
            return true
        }
    }

    /// `image`'s coverage painted in a single `color`.
    private static func tinted(_ image: NSImage, _ color: NSColor) -> NSImage {
        NSImage(size: image.size, flipped: false) { rect in
            image.draw(in: rect)
            color.set()
            rect.fill(using: .sourceAtop)
            return true
        }
    }

    @objc private func handleClick() {
        onSelect?()
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    let statusItemController = StatusItemController()

    func applicationDidFinishLaunching(_ notification: Notification) {
        statusItemController.setup()
    }
}
