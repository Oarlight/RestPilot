import AppKit
import SwiftUI

/// Who ends the overlay decides how it leaves: a countdown that runs out
/// fades away slowly, while an explicit user action leaves quickly so the
/// user is back at work without waiting on the animation.
enum OverlayDismissal {
    case natural
    case userAction
}

@MainActor
final class InteractiveOverlayPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

@MainActor
final class OverlayHostingView: NSHostingView<AnyView> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

@MainActor
final class OverlayController {
    private var windows: [NSWindow] = []
    private weak var engine: ScheduleEngine?
    private var settings: AppSettings = .default
    private var isPreview = false
    private var transitionID = 0
    private var previewTimeout: DispatchWorkItem?
    private var previewDismissHandler: (() -> Void)?
    private let enterDuration: TimeInterval = 1.8
    private let naturalExitDuration: TimeInterval = 1.2
    private let userExitDuration: TimeInterval = 0.35

    func show(engine: ScheduleEngine, settings: AppSettings) {
        guard let session = engine.activeBreakSession() else { return }
        cancelPreviewTimeout()
        previewDismissHandler = nil
        self.engine = engine
        self.settings = settings
        isPreview = false
        present(settings: settings) {
            AnyView(BreakOverlayView(
                session: session,
                engine: engine,
                settings: settings
            ))
        }
    }

    func showHabit(engine: ScheduleEngine, settings: AppSettings) {
        guard let session = engine.activeHabitSession() else { return }
        cancelPreviewTimeout()
        previewDismissHandler = nil
        self.engine = engine
        self.settings = settings
        isPreview = false
        present(settings: settings) {
            AnyView(HabitOverlayView(
                session: session,
                engine: engine,
                settings: settings
            ))
        }
    }

    func showPreview(kind: BreakKind, settings: AppSettings, onDismiss: (() -> Void)? = nil) {
        showPreview(target: .break(kind), settings: settings, onDismiss: onDismiss)
    }

    func showPreview(target: ReminderTarget, settings: AppSettings, onDismiss: (() -> Void)? = nil) {
        cancelPreviewTimeout()
        previewDismissHandler = onDismiss
        self.settings = settings
        self.engine = nil
        isPreview = true
        let duration = settings.duration(for: target)
        let deadline = Date().addingTimeInterval(duration)
        let content: BreakContent
        switch target {
        case .break(let kind):
            content = settings.contents(for: kind).first
                ?? BreakContent(text: kind == .eye ? "看向窗外，或房间里最远的地方" : "站起来活动一下")
        case .habit(let id):
            let config = settings.habitConfig(id: id) ?? .defaultWater
            content = config.enabledContents().first
                ?? BreakContent(text: "喝几口温水，给身体补补水")
        }
        present(settings: settings) { [weak self] in
            AnyView(PreviewOverlayView(
                target: target,
                content: content,
                settings: settings,
                deadline: deadline,
                close: { self?.hide(.userAction) }
            ))
        }
        let timeout = DispatchWorkItem { [weak self] in
            guard self?.isPreview == true else { return }
            self?.hide(.natural)
        }
        previewTimeout = timeout
        DispatchQueue.main.asyncAfter(deadline: .now() + duration, execute: timeout)
    }

    func rebuild() {
        guard let engine else { return }
        if let session = engine.activeBreakSession() {
            present(settings: settings, animated: false) {
                AnyView(BreakOverlayView(
                    session: session,
                    engine: engine,
                    settings: self.settings
                ))
            }
        } else if let session = engine.activeHabitSession() {
            present(settings: settings, animated: false) {
                AnyView(HabitOverlayView(
                    session: session,
                    engine: engine,
                    settings: self.settings
                ))
            }
        }
    }

    private func present(settings: AppSettings, animated: Bool = true, content: () -> AnyView) {
        transitionID &+= 1
        let currentTransition = transitionID
        let outgoing = windows
        let shouldAnimate = animated && settings.fadeInOverlay
        let incoming = buildWindows(
            settings: settings,
            initialAlpha: shouldAnimate ? 0 : 1,
            content: content
        )
        windows = incoming

        guard shouldAnimate else {
            close(outgoing, animated: false)
            return
        }

        close(outgoing, animated: true, dismissal: .natural)
        DispatchQueue.main.async { [weak self] in
            guard let self, self.transitionID == currentTransition else { return }
            NSAnimationContext.runAnimationGroup { context in
                context.duration = self.enterDuration
                context.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                for window in incoming {
                    window.animator().alphaValue = 1
                }
            }
        }
    }

    private func buildWindows(
        settings: AppSettings,
        initialAlpha: CGFloat,
        content: () -> AnyView
    ) -> [NSWindow] {
        let screens = settings.showOnAllDisplays ? NSScreen.screens : [NSScreen.main].compactMap { $0 }
        var result: [NSWindow] = []
        for screen in screens {
            let window = InteractiveOverlayPanel(
                contentRect: screen.frame,
                styleMask: [.borderless, .nonactivatingPanel],
                backing: .buffered,
                defer: false,
                screen: screen
            )
            window.level = .screenSaver
            window.backgroundColor = .clear
            window.isOpaque = false
            window.hasShadow = false
            window.isMovable = false
            window.animationBehavior = .none
            window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
            window.ignoresMouseEvents = false
            window.contentView = OverlayHostingView(rootView: content())
            window.alphaValue = initialAlpha
            window.setFrame(screen.frame, display: true)
            window.orderFrontRegardless()
            window.displayIfNeeded()
            result.append(window)
        }
        result.first?.makeKey()
        return result
    }

    func hide(_ dismissal: OverlayDismissal) {
        cancelPreviewTimeout()
        transitionID &+= 1
        let outgoing = windows
        windows.removeAll()
        let onDismiss = isPreview ? previewDismissHandler : nil
        previewDismissHandler = nil
        isPreview = false
        close(
            outgoing,
            animated: settings.fadeInOverlay,
            dismissal: dismissal,
            completion: onDismiss
        )
    }

    private func cancelPreviewTimeout() {
        previewTimeout?.cancel()
        previewTimeout = nil
    }

    private func close(
        _ windows: [NSWindow],
        animated: Bool,
        dismissal: OverlayDismissal = .natural,
        completion: (() -> Void)? = nil
    ) {
        guard !windows.isEmpty else {
            completion?()
            return
        }
        guard animated else {
            windows.forEach { $0.orderOut(nil) }
            completion?()
            return
        }
        let duration: TimeInterval
        let timing: CAMediaTimingFunctionName
        switch dismissal {
        case .natural:
            duration = naturalExitDuration
            timing = .easeInEaseOut
        case .userAction:
            // Drop visibly from the first frame so the click feels answered.
            duration = userExitDuration
            timing = .easeOut
        }
        windows.forEach { $0.ignoresMouseEvents = true }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = duration
            context.timingFunction = CAMediaTimingFunction(name: timing)
            for window in windows {
                window.animator().alphaValue = 0
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + duration) {
            windows.forEach { $0.orderOut(nil) }
            completion?()
        }
    }
}

/// Picks the page for a break kind; shared by real breaks and previews.
private struct BreakRestPage: View {
    let kind: BreakKind
    let message: String
    let remaining: TimeInterval
    let total: TimeInterval
    let settings: AppSettings
    let note: String?
    let actions: RestPageActions

    var body: some View {
        switch kind {
        case .eye:
            EyeRestPage(
                message: message,
                remaining: remaining,
                total: total,
                showsCountdown: settings.showCountdown,
                endsWithSound: settings.playSoundWhenBreakEnds,
                note: note,
                actions: actions
            )
        case .stand:
            StandRestPage(
                title: message,
                remaining: remaining,
                total: total,
                showsCountdown: settings.showCountdown,
                endsWithSound: settings.playSoundWhenBreakEnds,
                note: note,
                actions: actions
            )
        }
    }
}

private struct BreakOverlayView: View {
    let session: BreakSession
    let engine: ScheduleEngine
    let settings: AppSettings
    @State private var now = Date()

    var body: some View {
        BreakRestPage(
            kind: session.kind,
            message: session.content.text,
            remaining: engine.remaining(for: session.id, now: now),
            total: engine.viewState(now: now).duration,
            settings: settings,
            note: restDebtNote,
            actions: RestPageActions(
                snoozeTitle: "延后 5 分钟",
                snooze: session.allowsSnooze ? { engine.snoozeCurrentBreak(minutes: 5) } : nil,
                secondaryTitle: secondaryTitle,
                secondary: secondaryAction
            )
        )
        .ignoresSafeArea()
        .onReceive(Timer.publish(every: 1, on: .main, in: .common).autoconnect()) { now = $0 }
    }

    private var restDebtNote: String? {
        guard session.restDebt > 0 else { return nil }
        var parts = ["今天还欠 \(formattedRestDebt(session.restDebt))休息"]
        if session.extendedBy > 0 {
            parts.append("本次多休 \(formattedRestDebt(session.extendedBy))补足")
        }
        return parts.joined(separator: " · ")
    }

    private var secondaryTitle: String? {
        if session.source == .manual { return "结束休息" }
        return settings.showSkipButton ? "跳过" : nil
    }

    private var secondaryAction: (() -> Void)? {
        if session.source == .manual {
            return { engine.endManualBreak() }
        }
        guard settings.showSkipButton else { return nil }
        return { engine.skipBreak() }
    }
}

private struct HabitOverlayView: View {
    let session: HabitOverlaySession
    let engine: ScheduleEngine
    let settings: AppSettings
    @State private var now = Date()

    var body: some View {
        let config = session.config
        let canDismiss = session.source == .manual || settings.showSkipButton
        WaterRestPage(
            title: config.title,
            message: session.content.text,
            total: engine.todayHabitTotal(for: config.id, now: now),
            goal: config.dailyGoal,
            unit: config.unit,
            presets: config.resolvedPresets,
            defaultPresetID: config.defaultPreset.id,
            onCommit: { amount in
                engine.recordHabitCompletion(config.id, amount: amount, sessionID: session.id)
            },
            actions: RestPageActions(
                snoozeTitle: "延后 \(HabitSpacingPolicy.snoozeMinutes) 分钟",
                snooze: session.allowsSnooze
                    ? { engine.snoozeActiveHabitBreak(minutes: HabitSpacingPolicy.snoozeMinutes) }
                    : nil,
                secondaryTitle: session.source == .manual ? "关闭" : "跳过",
                secondary: canDismiss ? { engine.skipActiveHabitBreak() } : nil
            )
        )
        .ignoresSafeArea()
        .onReceive(Timer.publish(every: 1, on: .main, in: .common).autoconnect()) { now = $0 }
    }
}

private struct PreviewOverlayView: View {
    let target: ReminderTarget
    let content: BreakContent
    let settings: AppSettings
    let deadline: Date
    let close: () -> Void
    @State private var now = Date()

    var body: some View {
        page
            .ignoresSafeArea()
            .onReceive(Timer.publish(every: 1, on: .main, in: .common).autoconnect()) { now = $0 }
    }

    @ViewBuilder
    private var page: some View {
        let actions = RestPageActions(secondaryTitle: "关闭预览", secondary: close)
        switch target {
        case .break(let kind):
            BreakRestPage(
                kind: kind,
                message: content.text,
                remaining: max(0, deadline.timeIntervalSince(now)),
                total: settings.duration(for: target),
                settings: settings,
                note: nil,
                actions: actions
            )
        case .habit(let id):
            let config = settings.habitConfig(id: id) ?? .defaultWater
            WaterRestPage(
                title: config.title,
                message: content.text,
                total: min(config.defaultAmount * 3, config.dailyGoal),
                goal: config.dailyGoal,
                unit: config.unit,
                presets: config.resolvedPresets,
                defaultPresetID: config.defaultPreset.id,
                onCommit: { _ in close() },
                actions: actions
            )
        }
    }
}
