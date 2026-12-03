import AppKit
import SwiftUI

enum OverlayTone: Sendable {
    case warm
    case aqua

    var lightAccent: Color {
        self == .warm ? RestPilotTheme.overlayAccent : RestPilotTheme.overlayWaterAccent
    }

    var darkAccent: Color {
        self == .warm ? RestPilotTheme.active : RestPilotTheme.water
    }
}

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
    private var backgroundPath: String?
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
        backgroundPath = settings.resolvedBackgroundPath()
        isPreview = false
        present(settings: settings) {
            AnyView(BreakOverlayView(
                session: session,
                engine: engine,
                settings: settings,
                backgroundPath: self.backgroundPath
            ))
        }
    }

    func showHabit(engine: ScheduleEngine, settings: AppSettings) {
        guard let session = engine.activeHabitSession() else { return }
        cancelPreviewTimeout()
        previewDismissHandler = nil
        self.engine = engine
        self.settings = settings
        backgroundPath = settings.resolvedBackgroundPath()
        isPreview = false
        present(settings: settings) {
            AnyView(HabitOverlayView(
                session: session,
                engine: engine,
                settings: settings,
                backgroundPath: self.backgroundPath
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
        backgroundPath = settings.resolvedBackgroundPath()
        isPreview = true
        let duration = settings.duration(for: target)
        let deadline = Date().addingTimeInterval(duration)
        let content: BreakContent
        switch target {
        case .break(let kind):
            content = settings.contents(for: kind).first
                ?? BreakContent(text: kind == .eye ? "看看远处，放松双眼" : "站起来活动一下")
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
                backgroundPath: self?.backgroundPath,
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
                    settings: self.settings,
                    backgroundPath: self.backgroundPath
                ))
            }
        } else if let session = engine.activeHabitSession() {
            present(settings: settings, animated: false) {
                AnyView(HabitOverlayView(
                    session: session,
                    engine: engine,
                    settings: self.settings,
                    backgroundPath: self.backgroundPath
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

/// Real AppKit behind-window blur that softly diffuses the user's current
/// desktop content, preserving ambient screen brightness without flashbangs
/// or harsh pitch-black cutoffs.
private struct DesktopBackdropBlur: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = .underWindowBackground
        view.blendingMode = .behindWindow
        view.state = .active
        return view
    }

    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {
        nsView.material = .underWindowBackground
        nsView.blendingMode = .behindWindow
        nsView.state = .active
    }
}

struct OverlayBackground: View {
    @Environment(\.colorScheme) private var colorScheme
    let settings: AppSettings
    let backgroundPath: String?
    var tone: OverlayTone = .warm
    @State private var ambientExpanded = false

    var body: some View {
        ZStack {
            if let backgroundPath, let image = NSImage(contentsOfFile: backgroundPath) {
                Image(nsImage: image)
                    .resizable()
                    .scaledToFill()
                    .scaleEffect(isAmbient(backgroundPath) && ambientExpanded ? 1.018 : 1)
                    .ignoresSafeArea()
                    .onAppear {
                        guard isAmbient(backgroundPath) else { return }
                        withAnimation(.easeInOut(duration: 6.5).repeatForever(autoreverses: true)) {
                            ambientExpanded = true
                        }
                    }
                imageEffect
            } else {
                fallbackBackground
            }
        }
        .clipped()
    }

    private func isAmbient(_ path: String) -> Bool {
        URL(fileURLWithPath: path).deletingPathExtension().lastPathComponent == "ambient"
    }

    @ViewBuilder private var imageEffect: some View {
        switch settings.overlayStyle {
        case .softGradient:
            LinearGradient(
                colors: [
                    Color.black.opacity(settings.backgroundDim * 0.65),
                    Color.black.opacity(settings.backgroundDim)
                ],
                startPoint: .top,
                endPoint: .bottom
            )
        case .frosted:
            Rectangle().fill(.ultraThinMaterial)
            Color.black.opacity(settings.backgroundDim * 0.55)
        case .dimmed:
            Color.black.opacity(max(0.34, settings.backgroundDim))
        }
    }

    @ViewBuilder private var fallbackBackground: some View {
        switch settings.overlayStyle {
        case .softGradient:
            if colorScheme == .dark {
                if tone == .aqua {
                    calmDarkAquaBackground
                } else {
                    calmDarkWarmBackground
                }
            } else {
                if tone == .aqua {
                    calmAquaBackground
                } else {
                    calmLightBackground
                }
            }
        case .frosted:
            frostedDesktopBackground
        case .dimmed:
            Color.black.opacity(max(0.68, settings.overlayOpacity))
        }
    }

    /// Translucent desktop blur tinted gently so screen luminance stays
    /// continuous with the user's workspace (never a flashbang or dead black).
    private var frostedDesktopBackground: some View {
        let tintOpacity = 0.24 + max(0, settings.overlayOpacity - 0.55) * 0.55
        return ZStack {
            DesktopBackdropBlur()
            if colorScheme == .dark {
                (tone == .aqua
                    ? Color(red: 0.14, green: 0.21, blue: 0.27)
                    : Color(red: 0.20, green: 0.19, blue: 0.18))
                    .opacity(tintOpacity)
                EllipticalGradient(
                    colors: [
                        (tone == .aqua
                            ? Color(red: 0.18, green: 0.44, blue: 0.62)
                            : Color(red: 0.50, green: 0.34, blue: 0.22))
                            .opacity(0.22),
                        Color.clear
                    ],
                    center: UnitPoint(x: 0.14, y: 0.10),
                    startRadiusFraction: 0,
                    endRadiusFraction: 0.62
                )
                EllipticalGradient(
                    colors: [
                        (tone == .aqua
                            ? Color(red: 0.16, green: 0.44, blue: 0.40)
                            : Color(red: 0.24, green: 0.38, blue: 0.31))
                            .opacity(0.18),
                        Color.clear
                    ],
                    center: UnitPoint(x: 0.90, y: 0.92),
                    startRadiusFraction: 0,
                    endRadiusFraction: 0.58
                )
            } else {
                (tone == .aqua
                    ? Color(red: 0.85, green: 0.90, blue: 0.94)
                    : Color(red: 0.90, green: 0.875, blue: 0.84))
                    .opacity(tintOpacity)
                EllipticalGradient(
                    colors: [
                        (tone == .aqua
                            ? Color(red: 0.68, green: 0.85, blue: 0.96)
                            : Color(red: 0.96, green: 0.82, blue: 0.70))
                            .opacity(0.28),
                        Color.clear
                    ],
                    center: UnitPoint(x: 0.12, y: 0.08),
                    startRadiusFraction: 0,
                    endRadiusFraction: 0.60
                )
                EllipticalGradient(
                    colors: [
                        (tone == .aqua
                            ? Color(red: 0.74, green: 0.90, blue: 0.85)
                            : Color(red: 0.80, green: 0.87, blue: 0.77))
                            .opacity(0.24),
                        Color.clear
                    ],
                    center: UnitPoint(x: 0.92, y: 0.94),
                    startRadiusFraction: 0,
                    endRadiusFraction: 0.58
                )
            }
        }
    }

    /// Muted warm sand paper (low glare) with faint peach and sage washes.
    private var calmLightBackground: some View {
        let wash = 0.50 + settings.overlayOpacity * 0.40
        return ZStack {
            Color(red: 0.922, green: 0.898, blue: 0.859)
            EllipticalGradient(
                colors: [Color(red: 0.96, green: 0.82, blue: 0.71).opacity(0.75 * wash), Color.clear],
                center: UnitPoint(x: 0.10, y: 0.06),
                startRadiusFraction: 0,
                endRadiusFraction: 0.62
            )
            EllipticalGradient(
                colors: [Color(red: 0.80, green: 0.87, blue: 0.77).opacity(0.70 * wash), Color.clear],
                center: UnitPoint(x: 0.94, y: 0.98),
                startRadiusFraction: 0,
                endRadiusFraction: 0.60
            )
            EllipticalGradient(
                colors: [Color(red: 0.82, green: 0.86, blue: 0.92).opacity(0.60 * wash), Color.clear],
                center: UnitPoint(x: 0.96, y: 0.02),
                startRadiusFraction: 0,
                endRadiusFraction: 0.48
            )
        }
    }

    /// Soft mid-dark warm slate (never pitch black) with gentle amber and sage glows.
    private var calmDarkWarmBackground: some View {
        let wash = 0.55 + settings.overlayOpacity * 0.40
        return ZStack {
            Color(red: 0.165, green: 0.157, blue: 0.149)
            EllipticalGradient(
                colors: [Color(red: 0.48, green: 0.30, blue: 0.19).opacity(0.38 * wash), Color.clear],
                center: UnitPoint(x: 0.12, y: 0.10),
                startRadiusFraction: 0,
                endRadiusFraction: 0.62
            )
            EllipticalGradient(
                colors: [Color(red: 0.21, green: 0.35, blue: 0.28).opacity(0.34 * wash), Color.clear],
                center: UnitPoint(x: 0.92, y: 0.94),
                startRadiusFraction: 0,
                endRadiusFraction: 0.58
            )
            EllipticalGradient(
                colors: [Color(red: 0.24, green: 0.27, blue: 0.36).opacity(0.28 * wash), Color.clear],
                center: UnitPoint(x: 0.94, y: 0.06),
                startRadiusFraction: 0,
                endRadiusFraction: 0.48
            )
        }
    }

    /// Muted mist-blue paper (low glare) for hydration overlays.
    private var calmAquaBackground: some View {
        let wash = 0.50 + settings.overlayOpacity * 0.40
        return ZStack {
            Color(red: 0.886, green: 0.925, blue: 0.949)
            EllipticalGradient(
                colors: [Color(red: 0.68, green: 0.85, blue: 0.95).opacity(0.75 * wash), Color.clear],
                center: UnitPoint(x: 0.12, y: 0.08),
                startRadiusFraction: 0,
                endRadiusFraction: 0.64
            )
            EllipticalGradient(
                colors: [Color(red: 0.74, green: 0.90, blue: 0.85).opacity(0.68 * wash), Color.clear],
                center: UnitPoint(x: 0.92, y: 0.95),
                startRadiusFraction: 0,
                endRadiusFraction: 0.60
            )
            EllipticalGradient(
                colors: [Color(red: 0.81, green: 0.88, blue: 0.96).opacity(0.60 * wash), Color.clear],
                center: UnitPoint(x: 0.95, y: 0.06),
                startRadiusFraction: 0,
                endRadiusFraction: 0.50
            )
        }
    }

    /// Soft slate-teal backdrop for hydration overlays in dark mode.
    private var calmDarkAquaBackground: some View {
        let wash = 0.55 + settings.overlayOpacity * 0.40
        return ZStack {
            Color(red: 0.125, green: 0.175, blue: 0.215)
            EllipticalGradient(
                colors: [Color(red: 0.13, green: 0.40, blue: 0.58).opacity(0.42 * wash), Color.clear],
                center: UnitPoint(x: 0.14, y: 0.10),
                startRadiusFraction: 0,
                endRadiusFraction: 0.64
            )
            EllipticalGradient(
                colors: [Color(red: 0.14, green: 0.42, blue: 0.39).opacity(0.34 * wash), Color.clear],
                center: UnitPoint(x: 0.90, y: 0.92),
                startRadiusFraction: 0,
                endRadiusFraction: 0.58
            )
            EllipticalGradient(
                colors: [Color(red: 0.18, green: 0.29, blue: 0.46).opacity(0.30 * wash), Color.clear],
                center: UnitPoint(x: 0.94, y: 0.08),
                startRadiusFraction: 0,
                endRadiusFraction: 0.48
            )
        }
    }
}

enum OverlayActionControlSize {
    case regular
    case compact

    var fontSize: CGFloat { self == .regular ? 15 : 13 }
    var keycapFontSize: CGFloat { self == .regular ? 11 : 10 }
    var height: CGFloat { self == .regular ? 44 : 34 }
    var horizontalPadding: CGFloat { self == .regular ? 20 : 14 }
    var contentSpacing: CGFloat { self == .regular ? 9 : 6 }
    var actionSpacing: CGFloat { self == .regular ? 10 : 8 }
}

/// Pill used at the bottom of the break screen.
struct OverlayActionLabel: View {
    let title: String
    let usesLightText: Bool
    var icon: String? = nil
    var raised = false
    var emphasizedTint: Color? = nil
    var keycap: String? = nil
    var controlSize: OverlayActionControlSize = .regular

    var body: some View {
        HStack(spacing: controlSize.contentSpacing) {
            if let icon {
                Image(systemName: icon)
                    .font(.system(size: controlSize.fontSize - 1, weight: .semibold))
            }
            Text(title)
                .font(.system(size: controlSize.fontSize, weight: emphasizedTint != nil ? .semibold : .medium))
                .lineLimit(1)
                .fixedSize()
            if let keycap {
                Group {
                    if keycap == "return" {
                        Image(systemName: "return")
                            .font(.system(size: controlSize.keycapFontSize, weight: .semibold))
                    } else {
                        Text(keycap)
                            .font(.system(size: controlSize.keycapFontSize, weight: .medium, design: .rounded))
                    }
                }
                .padding(.horizontal, 6)
                .padding(.vertical, 2.5)
                .background(keycapFill, in: RoundedRectangle(cornerRadius: 5, style: .continuous))
                .opacity(0.92)
            }
        }
        .foregroundStyle(labelColor)
        .padding(.horizontal, controlSize.horizontalPadding)
        .frame(height: controlSize.height)
        .background(
            Capsule()
                .fill(fillColor)
                .shadow(
                    color: shadowColor,
                    radius: 14,
                    y: 4
                )
        )
        .overlay(Capsule().stroke(strokeColor, lineWidth: 1))
        .contentShape(Capsule())
    }

    private var labelColor: Color {
        if emphasizedTint != nil { return .white }
        if usesLightText { return .white.opacity(raised ? 0.96 : 0.82) }
        return RestPilotTheme.overlayInk.opacity(raised ? 0.92 : 0.58)
    }

    private var fillColor: Color {
        if let emphasizedTint { return emphasizedTint }
        guard raised else { return .clear }
        return usesLightText ? .white.opacity(0.14) : .white
    }

    private var shadowColor: Color {
        if let emphasizedTint { return emphasizedTint.opacity(0.28) }
        guard raised && !usesLightText else { return .clear }
        return Color(red: 0.36, green: 0.29, blue: 0.2).opacity(0.10)
    }

    private var strokeColor: Color {
        if emphasizedTint != nil { return .white.opacity(0.18) }
        guard raised else { return .clear }
        return usesLightText ? .white.opacity(0.24) : RestPilotTheme.overlayInk.opacity(0.07)
    }

    private var keycapFill: Color {
        if emphasizedTint != nil { return .white.opacity(0.22) }
        return usesLightText ? .white.opacity(0.18) : RestPilotTheme.overlayInk.opacity(0.07)
    }
}

struct OverlayButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .opacity(configuration.isPressed ? 0.72 : 1)
            .scaleEffect(configuration.isPressed ? 0.98 : 1)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

struct OverlayPrimaryAction {
    let title: String
    let icon: String?
    let tint: Color?
    let keycap: String?
    let isDisabled: Bool
    let action: () -> Void
}

struct OverlayActionRow: View {
    let usesLightText: Bool
    let controlSize: OverlayActionControlSize
    var primaryAction: OverlayPrimaryAction? = nil
    var snoozeTitle: String = "延后 5 分钟"
    let snoozeAction: (() -> Void)?
    let secondaryTitle: String?
    let secondaryAction: (() -> Void)?
    var enablesEscapeShortcut = true
    var stacksVertically = false

    var body: some View {
        let layout = stacksVertically
            ? AnyLayout(VStackLayout(spacing: controlSize.actionSpacing))
            : AnyLayout(HStackLayout(spacing: controlSize.actionSpacing))
        layout {
            actionButtons
        }
    }

    @ViewBuilder
    private var actionButtons: some View {
        if let primaryAction {
            let button = Button(action: primaryAction.action) {
                OverlayActionLabel(
                    title: primaryAction.title,
                    usesLightText: usesLightText,
                    icon: primaryAction.icon,
                    raised: true,
                    emphasizedTint: primaryAction.tint,
                    keycap: primaryAction.keycap,
                    controlSize: controlSize
                )
            }
            .buttonStyle(OverlayButtonStyle())
            .disabled(primaryAction.isDisabled)

            if primaryAction.keycap == "return" && !primaryAction.isDisabled {
                button.keyboardShortcut(.return, modifiers: [])
            } else {
                button
            }
        }

        if let snoozeAction {
            Button(action: snoozeAction) {
                OverlayActionLabel(
                    title: snoozeTitle,
                    usesLightText: usesLightText,
                    raised: true,
                    controlSize: controlSize
                )
            }
            .buttonStyle(OverlayButtonStyle())
        }

        if let secondaryTitle, let secondaryAction {
            secondaryButton(title: secondaryTitle, action: secondaryAction)
        }
    }

    @ViewBuilder
    private func secondaryButton(
        title: String,
        action: @escaping () -> Void
    ) -> some View {
        let button = Button(action: action) {
            OverlayActionLabel(
                title: title,
                usesLightText: usesLightText,
                raised: snoozeAction == nil && primaryAction == nil,
                keycap: enablesEscapeShortcut ? "esc" : nil,
                controlSize: controlSize
            )
        }
        .buttonStyle(OverlayButtonStyle())

        if enablesEscapeShortcut {
            button.keyboardShortcut(.escape, modifiers: [])
        } else {
            button
        }
    }
}

struct BreakPresentationPositions: Equatable {
    let contentCenterY: CGFloat
    let actionCenterY: CGFloat?
}

struct BreakPresentationLayout: Layout {
    static func positions(
        containerHeight: CGFloat,
        contentHeight: CGFloat,
        actionHeight: CGFloat?
    ) -> BreakPresentationPositions {
        guard let actionHeight else {
            return BreakPresentationPositions(
                contentCenterY: containerHeight / 2,
                actionCenterY: nil
            )
        }

        let compact = containerHeight < 700
        let topInset: CGFloat = compact ? 24 : 48
        let bottomInset: CGFloat = compact ? 24 : 72
        let preferredGap: CGFloat = compact ? 32 : 64
        let preferredContentCenter = containerHeight * 0.45
        let preferredActionCenter = containerHeight * 0.86
        let maximumActionCenter = containerHeight - bottomInset - actionHeight / 2
        var actionCenter = min(preferredActionCenter, maximumActionCenter)
        let minimumContentCenter = topInset + contentHeight / 2
        var maximumContentCenter = actionCenter
            - actionHeight / 2
            - preferredGap
            - contentHeight / 2

        if maximumContentCenter < minimumContentCenter {
            actionCenter = maximumActionCenter
            maximumContentCenter = actionCenter
                - actionHeight / 2
                - preferredGap
                - contentHeight / 2
        }

        return BreakPresentationPositions(
            contentCenterY: max(
                minimumContentCenter,
                min(preferredContentCenter, maximumContentCenter)
            ),
            actionCenterY: actionCenter
        )
    }

    func sizeThatFits(
        proposal: ProposedViewSize,
        subviews: Subviews,
        cache: inout ()
    ) -> CGSize {
        proposal.replacingUnspecifiedDimensions(
            by: CGSize(width: 1280, height: 800)
        )
    }

    func placeSubviews(
        in bounds: CGRect,
        proposal: ProposedViewSize,
        subviews: Subviews,
        cache: inout ()
    ) {
        guard let content = subviews.first else { return }
        let contentProposal = ProposedViewSize(
            width: min(1100, bounds.width),
            height: nil
        )
        let contentSize = content.sizeThatFits(contentProposal)
        let action = subviews.count > 1 ? subviews[1] : nil
        let actionSize = action?.sizeThatFits(
            ProposedViewSize(width: bounds.width, height: nil)
        )
        let positions = Self.positions(
            containerHeight: bounds.height,
            contentHeight: contentSize.height,
            actionHeight: actionSize?.height
        )

        content.place(
            at: CGPoint(
                x: bounds.midX,
                y: bounds.minY + positions.contentCenterY
            ),
            anchor: .center,
            proposal: contentProposal
        )

        if let action,
           let actionSize,
           let actionCenterY = positions.actionCenterY {
            action.place(
                at: CGPoint(
                    x: bounds.midX,
                    y: bounds.minY + actionCenterY
                ),
                anchor: .center,
                proposal: ProposedViewSize(
                    width: actionSize.width,
                    height: actionSize.height
                )
            )
        }
    }
}

/// Pill holding the remaining-time ring and the countdown.
struct CountdownPill: View {
    let time: String
    let progress: Double
    let usesLightText: Bool
    var accent: Color = RestPilotTheme.overlayAccent
    var scale: CGFloat = 1

    var body: some View {
        HStack(spacing: 11 * scale) {
            ProgressRing(
                progress: progress,
                lineWidth: 3.2 * scale,
                tint: usesLightText ? .white : accent,
                track: usesLightText ? .white.opacity(0.28) : RestPilotTheme.overlayInk.opacity(0.09)
            )
            .frame(width: 22 * scale, height: 22 * scale)
            Text(time)
                .font(.system(size: 24 * scale, weight: .semibold, design: .rounded))
                .monospacedDigit()
        }
        .padding(.leading, 16 * scale)
        .padding(.trailing, 20 * scale)
        .frame(height: 50 * scale)
        .background(
            Capsule()
                .fill(usesLightText ? Color.white.opacity(0.14) : Color.white)
                .shadow(
                    color: usesLightText ? .clear : Color(red: 0.36, green: 0.29, blue: 0.2).opacity(0.11),
                    radius: 18 * scale,
                    y: 6 * scale
                )
        )
        .overlay(
            Capsule().stroke(
                usesLightText ? Color.white.opacity(0.24) : RestPilotTheme.overlayInk.opacity(0.06),
                lineWidth: 1
            )
        )
    }
}

/// Small label above the headline naming the kind of break.
struct BreakKindChip: View {
    let title: String
    let usesLightText: Bool
    var icon: String? = nil
    var accent: Color = RestPilotTheme.overlayAccent
    var scale: CGFloat = 1

    var body: some View {
        HStack(spacing: 7 * scale) {
            if let icon {
                Image(systemName: icon)
                    .font(.system(size: 11 * scale, weight: .semibold))
                    .foregroundStyle(usesLightText ? Color.white : accent)
            } else {
                Circle()
                    .fill(usesLightText ? Color.white : accent)
                    .frame(width: 6 * scale, height: 6 * scale)
            }
            Text(title)
                .font(.system(size: 13 * scale, weight: .medium))
        }
        .padding(.horizontal, 13 * scale)
        .frame(height: 30 * scale)
        .background(
            usesLightText ? Color.white.opacity(0.14) : RestPilotTheme.overlayInk.opacity(0.055),
            in: Capsule()
        )
    }
}

struct OverlayCupActionConfig {
    let prompt: String?
    let presets: [HabitMeasurePreset]
    let defaultPresetID: UUID
    let unit: String
    var allowsCustomInput = true
    let onCommitAmount: (Int) -> Void
}

private struct OverlayCupActionView: View {
    let config: OverlayCupActionConfig
    let usesLightText: Bool
    @State private var customAmountText = ""
    @FocusState private var isCustomFieldFocused: Bool

    private var parsedCustomAmount: Int {
        Int(customAmountText.trimmingCharacters(in: .whitespaces)) ?? 0
    }

    private var isCustomAmountValid: Bool {
        parsedCustomAmount >= 1 && parsedCustomAmount <= 3000
    }

    var body: some View {
        let maxAmount = Double(config.presets.map(\.amount).max() ?? 500)
        VStack(spacing: 14) {
            if let prompt = config.prompt {
                Text(prompt)
                    .font(.system(size: 13, weight: .medium))
                    .opacity(usesLightText ? 0.82 : 0.64)
            }
            ViewThatFits(in: .horizontal) {
                cupRow(maxAmount: maxAmount)
                ScrollView(.horizontal, showsIndicators: false) {
                    cupRow(maxAmount: maxAmount)
                        .padding(.horizontal, 4)
                }
            }
            .frame(maxWidth: 960)
        }
    }

    private func cupRow(maxAmount: Double) -> some View {
        HStack(spacing: 12) {
            ForEach(config.presets) { preset in
                let isDefault = preset.id == config.defaultPresetID
                let fillRatio = Double(preset.amount) / max(1, maxAmount)
                let name = preset.name.trimmingCharacters(in: .whitespacesAndNewlines)
                let button = Button {
                    config.onCommitAmount(preset.amount)
                } label: {
                    HStack(spacing: 10) {
                        WaterCupGlyph(
                            fillFraction: fillRatio,
                            tint: isDefault ? .white : (usesLightText ? .white : RestPilotTheme.overlayWaterAccent),
                            stroke: cupStroke(isDefault: isDefault),
                            width: 16,
                            height: 20
                        )
                        VStack(alignment: .leading, spacing: 1.5) {
                            if !name.isEmpty {
                                Text(name)
                                    .font(.system(size: 12, weight: .medium))
                                    .opacity(isDefault ? 0.90 : (usesLightText ? 0.82 : 0.65))
                                    .lineLimit(1)
                            }
                            Text("+\(preset.amount) \(config.unit)")
                                .font(.system(size: 15, weight: .semibold, design: .rounded))
                                .monospacedDigit()
                                .lineLimit(1)
                        }
                        if isDefault && !isCustomFieldFocused {
                            Image(systemName: "return")
                                .font(.system(size: 10.5, weight: .semibold))
                                .padding(.horizontal, 6)
                                .padding(.vertical, 3)
                                .background(Color.white.opacity(0.22), in: RoundedRectangle(cornerRadius: 5, style: .continuous))
                        }
                    }
                    .foregroundStyle(isDefault ? Color.white : (usesLightText ? Color.white.opacity(0.95) : RestPilotTheme.overlayInk))
                    .padding(.horizontal, 20)
                    .frame(height: 54)
                    .background(cupFill(isDefault: isDefault), in: Capsule())
                    .overlay(
                        Capsule().stroke(
                            cupBorder(isDefault: isDefault),
                            lineWidth: 1
                        )
                    )
                    .shadow(
                        color: isDefault ? RestPilotTheme.overlayWaterAccent.opacity(0.28) : (usesLightText ? .clear : Color.black.opacity(0.06)),
                        radius: 14,
                        y: 4
                    )
                    .contentShape(Capsule())
                }
                .buttonStyle(OverlayButtonStyle())
                .fixedSize()

                if isDefault && !isCustomFieldFocused {
                    button.keyboardShortcut(.return, modifiers: [])
                } else {
                    button
                }
            }

            if config.allowsCustomInput {
                customAmountPill
            }
        }
    }

    private var customAmountPill: some View {
        HStack(spacing: 8) {
            Image(systemName: "slider.horizontal.3")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(isCustomFieldFocused ? RestPilotTheme.overlayWaterAccent : (usesLightText ? Color.white.opacity(0.75) : RestPilotTheme.overlayWaterAccent))

            HStack(spacing: 4) {
                TextField("自定义", text: $customAmountText)
                    .textFieldStyle(.plain)
                    .font(.system(size: 15, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(usesLightText ? Color.white : RestPilotTheme.overlayInk)
                    .frame(width: 58)
                    .focused($isCustomFieldFocused)
                    .onChange(of: customAmountText) { newValue in
                        let digits = String(newValue.filter(\.isNumber).prefix(4))
                        if digits != newValue {
                            customAmountText = digits
                        }
                    }
                    .onChange(of: isCustomFieldFocused) { focused in
                        if focused {
                            NSApp.activate(ignoringOtherApps: true)
                        }
                    }
                    .onSubmit {
                        commitCustomAmount()
                    }
                    .accessibilityLabel("自定义饮水量")

                Text(config.unit)
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(usesLightText ? Color.white.opacity(0.72) : RestPilotTheme.overlayInk.opacity(0.55))
            }

            Button {
                commitCustomAmount()
            } label: {
                Text("记录")
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(isCustomAmountValid ? Color.white : (usesLightText ? Color.white.opacity(0.45) : RestPilotTheme.overlayInk.opacity(0.35)))
                    .padding(.horizontal, 12)
                    .frame(height: 32)
                    .background(
                        isCustomAmountValid
                            ? RestPilotTheme.overlayWaterAccent
                            : (usesLightText ? Color.white.opacity(0.12) : RestPilotTheme.overlayInk.opacity(0.06)),
                        in: Capsule()
                    )
                    .contentShape(Capsule())
            }
            .buttonStyle(OverlayButtonStyle())
            .disabled(!isCustomAmountValid)
        }
        .padding(.leading, 16)
        .padding(.trailing, 10)
        .frame(height: 54)
        .background(cupFill(isDefault: false), in: Capsule())
        .overlay(
            Capsule().stroke(
                isCustomFieldFocused
                    ? RestPilotTheme.overlayWaterAccent.opacity(0.85)
                    : cupBorder(isDefault: false),
                lineWidth: isCustomFieldFocused ? 1.5 : 1
            )
        )
        .shadow(
            color: usesLightText ? .clear : Color.black.opacity(0.06),
            radius: 14,
            y: 4
        )
        .fixedSize()
    }

    private func commitCustomAmount() {
        guard isCustomAmountValid else { return }
        config.onCommitAmount(parsedCustomAmount)
    }

    private func cupFill(isDefault: Bool) -> Color {
        if isDefault { return RestPilotTheme.overlayWaterAccent }
        if usesLightText { return Color.white.opacity(0.14) }
        return Color.white
    }

    private func cupBorder(isDefault: Bool) -> Color {
        if isDefault { return Color.white.opacity(0.20) }
        if usesLightText { return Color.white.opacity(0.24) }
        return RestPilotTheme.overlayInk.opacity(0.08)
    }

    private func cupStroke(isDefault: Bool) -> Color {
        if isDefault { return .white }
        if usesLightText { return .white.opacity(0.85) }
        return RestPilotTheme.overlayWaterAccent
    }
}

struct BreakPresentation: View {
    @Environment(\.colorScheme) private var colorScheme
    let eyebrow: String
    var eyebrowIcon: String? = nil
    var tone: OverlayTone = .warm
    /// Nil hides the countdown ring (used for action-based hydration overlays).
    let time: String?
    /// Share of the break still remaining, drawn as the countdown ring.
    var progress: Double = 1
    let content: BreakContent
    let settings: AppSettings
    let hasBackgroundImage: Bool
    let reminderMessage: String?
    var goalProgress: (current: Int, goal: Int)? = nil
    var cupActions: OverlayCupActionConfig? = nil
    var primaryAction: OverlayPrimaryAction? = nil
    var snoozeTitle: String = "延后 5 分钟"
    let snoozeAction: (() -> Void)?
    let secondaryTitle: String?
    let secondaryAction: (() -> Void)?
    var enablesEscapeShortcut = true

    var body: some View {
        let usesLightText = hasBackgroundImage || settings.overlayStyle == .dimmed || colorScheme == .dark
        let accent = colorScheme == .dark ? tone.darkAccent : tone.lightAccent
        BreakPresentationLayout {
            VStack(spacing: 0) {
                BreakKindChip(
                    title: eyebrow,
                    usesLightText: usesLightText,
                    icon: eyebrowIcon,
                    accent: accent
                )
                Text(content.text)
                    .font(.system(size: 48 * settings.textScale, weight: .semibold))
                    .tracking(-0.4)
                    .multilineTextAlignment(.center)
                    .lineSpacing(6)
                    .lineLimit(3)
                    .shadow(color: .black.opacity(hasBackgroundImage ? 0.30 : 0), radius: 14, y: 2)
                    .padding(.top, 26)
                if settings.showCountdown, let time {
                    CountdownPill(
                        time: time,
                        progress: progress,
                        usesLightText: usesLightText,
                        accent: accent,
                        scale: settings.textScale
                    )
                    .padding(.top, 36)
                }
                if let goalProgress, goalProgress.goal > 0 {
                    HydrationProgressTrack(
                        current: goalProgress.current,
                        goal: goalProgress.goal,
                        tint: usesLightText ? Color.white.opacity(0.92) : accent,
                        track: usesLightText ? Color.white.opacity(0.22) : RestPilotTheme.overlayInk.opacity(0.10),
                        height: 6
                    )
                    .frame(maxWidth: 280)
                    .padding(.top, 28)
                }
                if let reminderMessage {
                    Text(reminderMessage)
                        .font(.system(size: 14))
                        .opacity(usesLightText ? 0.88 : 0.64)
                        .shadow(color: .black.opacity(hasBackgroundImage ? 0.35 : 0), radius: 8, y: 1)
                        .padding(.top, goalProgress != nil ? 12 : 22)
                }
                if let cupActions {
                    OverlayCupActionView(config: cupActions, usesLightText: usesLightText)
                        .padding(.top, 28)
                }
                if let path = content.imagePath, let image = NSImage(contentsOfFile: path) {
                    Image(nsImage: image)
                        .resizable()
                        .scaledToFit()
                        .frame(maxWidth: 440 * settings.imageScale, maxHeight: 240 * settings.imageScale)
                        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                        .padding(.top, 28)
                }
            }
            .frame(maxWidth: 1100)

            if primaryAction != nil || snoozeAction != nil || secondaryAction != nil {
                OverlayActionRow(
                    usesLightText: usesLightText,
                    controlSize: .regular,
                    primaryAction: primaryAction,
                    snoozeTitle: snoozeTitle,
                    snoozeAction: snoozeAction,
                    secondaryTitle: secondaryTitle,
                    secondaryAction: secondaryAction,
                    enablesEscapeShortcut: enablesEscapeShortcut
                )
            }
        }
        .padding(.horizontal, 72)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .foregroundStyle(
            usesLightText
                ? Color.white.opacity(0.95)
                : RestPilotTheme.overlayInk
        )
    }
}

private struct BreakOverlayView: View {
    let session: BreakSession
    let engine: ScheduleEngine
    let settings: AppSettings
    let backgroundPath: String?
    @State private var now = Date()

    var body: some View {
        ZStack {
            OverlayBackground(settings: settings, backgroundPath: backgroundPath, tone: .warm)
            BreakPresentation(
                eyebrow: session.kind.displayName,
                eyebrowIcon: session.kind == .eye ? "eye" : "figure.walk",
                tone: .warm,
                time: formattedCountdown(remaining),
                progress: totalDuration > 0 ? remaining / totalDuration : 1,
                content: session.content,
                settings: settings,
                hasBackgroundImage: backgroundPath != nil,
                reminderMessage: reminderMessage,
                snoozeTitle: "延后 5 分钟",
                snoozeAction: session.allowsSnooze
                    ? { engine.snoozeCurrentBreak(minutes: 5) }
                    : nil,
                secondaryTitle: secondaryTitle,
                secondaryAction: secondaryAction,
                enablesEscapeShortcut: true
            )
        }
        .ignoresSafeArea()
        .onReceive(Timer.publish(every: 1, on: .main, in: .common).autoconnect()) { now = $0 }
    }

    private var remaining: TimeInterval {
        engine.remaining(for: session.id, now: now)
    }

    private var totalDuration: TimeInterval {
        engine.viewState(now: now).duration
    }

    private var reminderMessage: String? {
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
    let backgroundPath: String?
    @State private var now = Date()

    var body: some View {
        let presets = session.config.resolvedPresets
        let defaultPreset = session.config.defaultPreset
        let total = engine.todayHabitTotal(for: session.config.id, now: now)
        let goal = session.config.dailyGoal
        let progressText = goal > 0
            ? "今日已喝 \(total) / \(goal) \(session.config.unit)"
            : "今日已喝 \(total) \(session.config.unit)"

        ZStack {
            OverlayBackground(settings: settings, backgroundPath: backgroundPath, tone: .aqua)
            BreakPresentation(
                eyebrow: session.config.title,
                eyebrowIcon: session.config.icon,
                tone: .aqua,
                time: nil,
                progress: 1,
                content: session.content,
                settings: settings,
                hasBackgroundImage: backgroundPath != nil,
                reminderMessage: progressText,
                goalProgress: goal > 0 ? (current: total, goal: goal) : nil,
                cupActions: OverlayCupActionConfig(
                    prompt: "点常用水杯或直接在右侧输入毫升记账，按回车记默认水杯",
                    presets: presets,
                    defaultPresetID: defaultPreset.id,
                    unit: session.config.unit,
                    onCommitAmount: { amount in
                        engine.recordHabitCompletion(
                            session.config.id,
                            amount: amount,
                            sessionID: session.id
                        )
                    }
                ),
                snoozeTitle: "延后 \(HabitSpacingPolicy.snoozeMinutes) 分钟",
                snoozeAction: session.allowsSnooze
                    ? { engine.snoozeActiveHabitBreak(minutes: HabitSpacingPolicy.snoozeMinutes) }
                    : nil,
                secondaryTitle: session.source == .manual ? "关闭" : (settings.showSkipButton ? "跳过" : nil),
                secondaryAction: session.source == .manual || settings.showSkipButton
                    ? { engine.skipActiveHabitBreak() }
                    : nil,
                enablesEscapeShortcut: true
            )
        }
        .ignoresSafeArea()
        .onReceive(Timer.publish(every: 1, on: .main, in: .common).autoconnect()) { now = $0 }
    }
}

private struct PreviewOverlayView: View {
    let target: ReminderTarget
    let content: BreakContent
    let settings: AppSettings
    let backgroundPath: String?
    let deadline: Date
    let close: () -> Void
    @State private var now = Date()

    var body: some View {
        let isHabit: Bool = {
            if case .habit = target { return true }
            return false
        }()
        let tone: OverlayTone = isHabit ? .aqua : .warm
        let label: String
        let icon: String
        let habitConfig: HabitReminderConfig?
        switch target {
        case .break(let kind):
            label = "预览 · \(kind.displayName)"
            icon = kind == .eye ? "eye" : "figure.walk"
            habitConfig = nil
        case .habit(let id):
            let config = settings.habitConfig(id: id) ?? .defaultWater
            label = "预览 · \(config.title)"
            icon = config.icon
            habitConfig = config
        }
        let sampleTotal = habitConfig.map { min($0.defaultAmount * 3, $0.dailyGoal) } ?? 0

        return ZStack {
            OverlayBackground(settings: settings, backgroundPath: backgroundPath, tone: tone)
            BreakPresentation(
                eyebrow: label,
                eyebrowIcon: icon,
                tone: tone,
                time: isHabit ? nil : formattedCountdown(deadline.timeIntervalSince(now)),
                progress: max(0, deadline.timeIntervalSince(now)) / max(1, settings.duration(for: target)),
                content: content,
                settings: settings,
                hasBackgroundImage: backgroundPath != nil,
                reminderMessage: habitConfig.flatMap { config in
                    config.dailyGoal > 0 ? "今日已喝 \(sampleTotal) / \(config.dailyGoal) \(config.unit)" : nil
                },
                goalProgress: habitConfig.flatMap { config in
                    config.dailyGoal > 0 ? (current: sampleTotal, goal: config.dailyGoal) : nil
                },
                cupActions: habitConfig.map { config in
                    OverlayCupActionConfig(
                        prompt: "点常用水杯或直接在右侧输入毫升记账，按回车记默认水杯",
                        presets: config.resolvedPresets,
                        defaultPresetID: config.defaultPreset.id,
                        unit: config.unit,
                        onCommitAmount: { _ in close() }
                    )
                },
                snoozeAction: nil,
                secondaryTitle: "关闭预览",
                secondaryAction: close
            )
        }
        .ignoresSafeArea()
        .onReceive(Timer.publish(every: 1, on: .main, in: .common).autoconnect()) { now = $0 }
    }
}
