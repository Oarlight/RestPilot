import AppKit
import OSLog
import SwiftUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, ScheduleEngineDelegate {
    private var statusItem: NSStatusItem!
    private let popover = NSPopover()
    private var preferencesWindow: NSWindow?

    private let store = SettingsStore()
    private var settings: AppSettings = .default
    private var engine: ScheduleEngine!
    private let overlays = OverlayController()
    private let noticeController = BreakNoticeController()
    private var monitors: SystemMonitors!
    private let logger = Logger(subsystem: "local.nidhogg.RestPilot", category: "schedule")
    private let statusItemFont = NSFont.monospacedDigitSystemFont(
        ofSize: NSFont.menuBarFont(ofSize: 0).pointSize,
        weight: .regular
    )
    private var lastStatusTitle: String?
    private var lastStatusSymbol: String?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        settings = store.loadSettings()
        engine = ScheduleEngine(settings: settings, snapshot: store.loadSnapshot())
        engine.delegate = self

        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let button = statusItem.button {
            button.font = statusItemFont
            button.image = NSImage(systemSymbolName: "figure.walk", accessibilityDescription: "RestPilot")
            button.imagePosition = .imageLeading
            button.action = #selector(togglePopover)
            button.target = self
        }
        configurePopover()

        monitors = SystemMonitors { [weak self] in self?.settings ?? .default }
        monitors.onIdleChanged = { [weak self] idle, elapsed in
            self?.engine.setPaused(idle, reason: .idle, idleElapsed: elapsed)
        }
        monitors.onLockChanged = { [weak self] locked in
            guard let self else { return }
            if self.settings.pauseWhenLocked {
                self.engine.setPaused(locked, reason: .screenLocked)
            } else if !locked {
                self.engine.tick()
            }
        }
        monitors.onSleepChanged = { [weak self] sleeping in self?.engine.setPaused(sleeping, reason: .systemSleeping) }
        monitors.onDisplaysChanged = { [weak self] in
            guard let self else { return }
            if self.engine.snapshot.phase.isOverlayActive {
                self.overlays.rebuild()
            }
        }
        engine.clearTransientPauseReasons()
        monitors.start()
        engine.start()
        switch engine.snapshot.phase {
        case .resting:
            overlays.show(engine: engine, settings: settings)
        case .habitResting:
            overlays.showHabit(engine: engine, settings: settings)
        case .working, .snoozed, .stopped:
            break
        }
        if CommandLine.arguments.contains("--show-settings") {
            openPreferences()
        }
        if CommandLine.arguments.contains("--preview-eye") {
            overlays.showPreview(target: .break(.eye), settings: settings)
        }
        if CommandLine.arguments.contains("--preview-water") {
            overlays.showPreview(target: .habit(BuiltInHabitID.water), settings: settings)
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        noticeController.hide()
        store.saveSnapshot(engine.snapshot)
        store.saveSettings(settings)
        monitors.stop()
        engine.stop()
    }

    @objc private func togglePopover() {
        guard let button = statusItem.button, let contentView = popover.contentViewController?.view else { return }
        if popover.isShown {
            popover.performClose(nil)
        } else {
            contentView.layoutSubtreeIfNeeded()
            popover.contentSize = contentView.fittingSize
            popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
            NSApp.activate(ignoringOtherApps: true)
        }
    }

    private func configurePopover() {
        popover.behavior = .transient
        popover.contentViewController = NSHostingController(rootView: MenuPopoverView(
            engine: engine,
            openSettings: { [weak self] in self?.openPreferences() }
        ))
    }

    private func openPreferences() {
        popover.performClose(nil)
        if preferencesWindow == nil {
            let view = PreferencesView(
                settings: settings,
                onSave: { [weak self] value in self?.applySettings(value) },
                onPreview: { [weak self] (target: ReminderTarget, value: AppSettings) in
                    guard let self else { return }
                    let shouldRestorePreferences = self.preferencesWindow?.isVisible == true
                    self.overlays.showPreview(target: target, settings: value) { [weak self] in
                        guard shouldRestorePreferences,
                              let self,
                              !self.engine.snapshot.phase.isOverlayActive else { return }
                        self.preferencesWindow?.makeKeyAndOrderFront(nil)
                        NSApp.activate(ignoringOtherApps: true)
                    }
                }
            )
            let controller = NSHostingController(rootView: view)
            let window = NSWindow(contentViewController: controller)
            window.title = "RestPilot 设置"
            window.styleMask = [.titled, .closable, .miniaturizable, .resizable]
            window.titleVisibility = .hidden
            window.titlebarAppearsTransparent = true
            window.backgroundColor = RestPilotTheme.canvasNSColor
            window.setContentSize(SettingsWindowMetrics.defaultSize)
            window.contentMinSize = NSSize(
                width: SettingsWindowMetrics.minWidth,
                height: SettingsWindowMetrics.minHeight
            )
            window.contentMaxSize = SettingsWindowMetrics.maxSize
            window.center()
            window.isReleasedWhenClosed = false
            preferencesWindow = window
        }
        preferencesWindow?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    private func applySettings(_ value: AppSettings) {
        settings = value
        store.saveSettings(value)
        engine.updateSettings(value)
    }

    private func updateNotice() {
        noticeController.update(
            notice: engine.activePreBreakNotice(),
            onSnooze: { [weak self] in self?.engine.snoozeUpcomingBreak(minutes: 5) },
            onSkip: { [weak self] in self?.engine.skipUpcomingBreak() }
        )
    }

    func scheduleEngineDidTick(_ engine: ScheduleEngine) {
        updateStatusItem()
        updateNotice()
    }

    func scheduleEngineDidChangeState(_ engine: ScheduleEngine) {
        store.saveSnapshot(engine.snapshot)
        updateStatusItem()
        updateNotice()
        if popover.isShown, let contentView = popover.contentViewController?.view {
            DispatchQueue.main.async { [weak self] in
                guard let self, self.popover.isShown else { return }
                contentView.layoutSubtreeIfNeeded()
                let targetSize = contentView.fittingSize
                if abs(self.popover.contentSize.height - targetSize.height) > 1 {
                    self.popover.contentSize = targetSize
                }
            }
        }
    }

    func scheduleEngine(_ engine: ScheduleEngine, didEnterBreak kind: BreakKind) {
        noticeController.hide()
        popover.performClose(nil)
        if let session = engine.activeBreakSession() {
            logger.info(
                "break_enter id=\(session.id.uuidString, privacy: .public) kind=\(kind.rawValue, privacy: .public) source=\(session.source.rawValue, privacy: .public) eye_slots=\(engine.snapshot.scheduledEyeBreaksSinceStand)"
            )
        }
        overlays.show(engine: engine, settings: settings)
    }

    func scheduleEngine(_ engine: ScheduleEngine, didEnterHabit habitID: String) {
        noticeController.hide()
        popover.performClose(nil)
        if let session = engine.activeHabitSession() {
            logger.info(
                "habit_enter id=\(session.id.uuidString, privacy: .public) habit=\(habitID, privacy: .public) source=\(session.source.rawValue, privacy: .public) today_total=\(session.todayTotal)"
            )
        }
        overlays.showHabit(engine: engine, settings: settings)
    }

    func scheduleEngine(_ engine: ScheduleEngine, didEndBreak outcome: BreakOutcome) {
        logger.info(
            "break_end outcome=\(outcome.rawValue, privacy: .public) rest_debt_s=\(Int(engine.restDebt())) next=\(engine.nextScheduledBreakKind()?.rawValue ?? "none", privacy: .public)"
        )
        // Only a countdown that runs out is a natural ending. Every other
        // outcome is an explicit action (skip, snooze, logging a cup, ending
        // or stopping) or an interruption while the user is away, where the
        // fade is not seen anyway.
        overlays.hide(outcome == .completed ? .natural : .userAction)
        if outcome == .completed, settings.playSoundWhenBreakEnds {
            NSSound(named: NSSound.Name(settings.endSoundName))?.play()
        }
    }

    private func updateStatusItem() {
        guard let button = statusItem.button else { return }
        let state = engine.viewState()
        let hasTimer = !state.isStopped && (settings.hasCadencePlan || state.primaryHabitID != nil)
        let title: String
        if settings.showTimeInMenuBar, hasTimer {
            let seconds = max(0, Int(ceil(state.remaining)))
            title = String(format: " %02d:%02d", seconds / 60, seconds % 60)
        } else {
            title = ""
        }
        if title != lastStatusTitle {
            lastStatusTitle = title
            button.attributedTitle = NSAttributedString(
                string: title,
                attributes: [.font: statusItemFont]
            )
        }

        let symbol: String
        if state.isStopped {
            symbol = "stop.circle"
        } else if state.isPaused {
            symbol = "pause.circle"
        } else if case .habitResting = state.phase {
            symbol = "drop.fill"
        } else if state.primaryHabitID != nil {
            symbol = "drop.fill"
        } else {
            symbol = "figure.walk"
        }
        if symbol != lastStatusSymbol {
            lastStatusSymbol = symbol
            button.image = NSImage(
                systemSymbolName: symbol,
                accessibilityDescription: "RestPilot"
            )
        }
    }
}
