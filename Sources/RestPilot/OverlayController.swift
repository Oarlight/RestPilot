import AppKit
import SwiftUI

enum OverlayTone: Sendable {
    case warm
    case aqua

    var lightAccent: Color {
        self == .warm ? RestPilotTheme.overlayAccent : RestPilotTheme.overlayWaterAccent
    }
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
final class OverlayTransitionState: ObservableObject {
    @Published var opacity: Double

    init(opacity: Double) {
        self.opacity = opacity
    }
}

private struct OverlayTransitionRoot: View {
    @ObservedObject var transition: OverlayTransitionState
    let content: AnyView

    var body: some View {
        content.opacity(transition.opacity)
    }
}

@MainActor
final class OverlayController {
    private var windows: [NSWindow] = []
    private var transitionState: OverlayTransitionState?
    private weak var engine: ScheduleEngine?
    private var settings: AppSettings = .default
    private var isPreview = false
    private var backgroundPath: String?
    private var transitionID = 0
    private var previewTimeout: DispatchWorkItem?
    private var previewDismissHandler: (() -> Void)?
    private let enterDuration: TimeInterval = 1.8
    private let exitDuration: TimeInterval = 0.65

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
                close: { self?.hide() }
            ))
        }
        let timeout = DispatchWorkItem { [weak self] in
            guard self?.isPreview == true else { return }
            self?.hide()
        }
        previewTimeout = timeout
        DispatchQueue.main.asyncAfter(deadline: .now() + duration, execute: timeout)
    }

    func rebuild() {
        guard let engine else { return }
        if let session = engine.activeBreakSession() {
            present(settings: settings) {
                AnyView(BreakOverlayView(
                    session: session,
                    engine: engine,
                    settings: self.settings,
                    backgroundPath: self.backgroundPath
                ))
            }
        } else if let session = engine.activeHabitSession() {
            present(settings: settings) {
                AnyView(HabitOverlayView(
                    session: session,
                    engine: engine,
                    settings: self.settings,
                    backgroundPath: self.backgroundPath
                ))
            }
        }
    }

    private func present(settings: AppSettings, content: () -> AnyView) {
        transitionID &+= 1
        let currentTransition = transitionID
        let outgoing = windows
        let outgoingTransition = transitionState
        let incomingTransition = OverlayTransitionState(opacity: settings.fadeInOverlay ? 0 : 1)
        let incoming = buildWindows(settings: settings) {
            AnyView(OverlayTransitionRoot(
                transition: incomingTransition,
                content: content()
            ))
        }
        windows = incoming
        transitionState = incomingTransition

        guard settings.fadeInOverlay else {
            close(outgoing, transition: outgoingTransition, animated: false)
            return
        }

        close(outgoing, transition: outgoingTransition, animated: true)
        // Start after AppKit has committed a transparent frame. The entire
        // SwiftUI root shares one opacity value, keeping every display,
        // background and foreground element in the same transition.
        DispatchQueue.main.async { [weak self] in
            guard let self, self.transitionID == currentTransition else { return }
            withAnimation(.easeInOut(duration: self.enterDuration)) {
                incomingTransition.opacity = 1
            }
        }
    }

    private func buildWindows(settings: AppSettings, content: () -> AnyView) -> [NSWindow] {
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
            window.alphaValue = 1
            window.setFrame(screen.frame, display: true)
            window.orderFrontRegardless()
            window.displayIfNeeded()
            result.append(window)
        }
        result.first?.makeKey()
        return result
    }

    func hide() {
        cancelPreviewTimeout()
        transitionID &+= 1
        let outgoing = windows
        let outgoingTransition = transitionState
        windows.removeAll()
        transitionState = nil
        let onDismiss = isPreview ? previewDismissHandler : nil
        previewDismissHandler = nil
        isPreview = false
        close(
            outgoing,
            transition: outgoingTransition,
            animated: settings.fadeInOverlay,
            completion: onDismiss
        )
    }

    private func cancelPreviewTimeout() {
        previewTimeout?.cancel()
        previewTimeout = nil
    }

    private func close(
        _ windows: [NSWindow],
        transition: OverlayTransitionState?,
        animated: Bool,
        completion: (() -> Void)? = nil
    ) {
        guard !windows.isEmpty else {
            completion?()
            return
        }
        guard animated, let transition else {
            windows.forEach { $0.orderOut(nil) }
            completion?()
            return
        }
        withAnimation(.easeInOut(duration: exitDuration)) {
            transition.opacity = 0
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + exitDuration) {
            windows.forEach { $0.orderOut(nil) }
            completion?()
        }
    }
}

struct OverlayBackground: View {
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
            if tone == .aqua {
                calmAquaBackground
            } else {
                calmLightBackground
            }
        case .frosted:
            Rectangle().fill(.thickMaterial)
            (tone == .aqua
                ? Color(red: 0.935, green: 0.965, blue: 0.985)
                : Color(red: 0.965, green: 0.958, blue: 0.94))
                .opacity(0.56 + settings.overlayOpacity * 0.30)
        case .dimmed:
            Color.black.opacity(max(0.68, settings.overlayOpacity))
        }
    }

    /// Cream paper with faint peach, sage and sky washes.
    private var calmLightBackground: some View {
        let wash = 0.55 + settings.overlayOpacity * 0.45
        return ZStack {
            Color(red: 0.969, green: 0.953, blue: 0.922)
            EllipticalGradient(
                colors: [Color(red: 1.0, green: 0.851, blue: 0.741).opacity(0.95 * wash), Color(red: 1.0, green: 0.851, blue: 0.741).opacity(0)],
                center: UnitPoint(x: 0.10, y: 0.06),
                startRadiusFraction: 0,
                endRadiusFraction: 0.62
            )
            EllipticalGradient(
                colors: [Color(red: 0.843, green: 0.902, blue: 0.812).opacity(0.85 * wash), Color(red: 0.843, green: 0.902, blue: 0.812).opacity(0)],
                center: UnitPoint(x: 0.94, y: 0.98),
                startRadiusFraction: 0,
                endRadiusFraction: 0.60
            )
            EllipticalGradient(
                colors: [Color(red: 0.863, green: 0.898, blue: 0.957).opacity(0.75 * wash), Color(red: 0.863, green: 0.898, blue: 0.957).opacity(0)],
                center: UnitPoint(x: 0.96, y: 0.02),
                startRadiusFraction: 0,
                endRadiusFraction: 0.48
            )
            EllipticalGradient(
                colors: [Color(red: 0.992, green: 0.906, blue: 0.851).opacity(0.70 * wash), Color(red: 0.992, green: 0.906, blue: 0.851).opacity(0)],
                center: UnitPoint(x: 0.04, y: 1.0),
                startRadiusFraction: 0,
                endRadiusFraction: 0.44
            )
        }
    }

    /// Soft alabaster paper with gentle cerulean, mist and seafoam washes for hydration.
    private var calmAquaBackground: some View {
        let wash = 0.55 + settings.overlayOpacity * 0.45
        return ZStack {
            Color(red: 0.945, green: 0.968, blue: 0.982)
            EllipticalGradient(
                colors: [Color(red: 0.72, green: 0.89, blue: 0.98).opacity(0.90 * wash), Color(red: 0.72, green: 0.89, blue: 0.98).opacity(0)],
                center: UnitPoint(x: 0.12, y: 0.08),
                startRadiusFraction: 0,
                endRadiusFraction: 0.64
            )
            EllipticalGradient(
                colors: [Color(red: 0.78, green: 0.94, blue: 0.89).opacity(0.82 * wash), Color(red: 0.78, green: 0.94, blue: 0.89).opacity(0)],
                center: UnitPoint(x: 0.92, y: 0.95),
                startRadiusFraction: 0,
                endRadiusFraction: 0.60
            )
            EllipticalGradient(
                colors: [Color(red: 0.85, green: 0.91, blue: 0.99).opacity(0.75 * wash), Color(red: 0.85, green: 0.91, blue: 0.99).opacity(0)],
                center: UnitPoint(x: 0.95, y: 0.06),
                startRadiusFraction: 0,
                endRadiusFraction: 0.50
            )
            EllipticalGradient(
                colors: [Color(red: 0.96, green: 0.94, blue: 0.88).opacity(0.65 * wash), Color(red: 0.96, green: 0.94, blue: 0.88).opacity(0)],
                center: UnitPoint(x: 0.05, y: 0.96),
                startRadiusFraction: 0,
                endRadiusFraction: 0.44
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
        return usesLightText ? .black.opacity(0.24) : .white
    }

    private var shadowColor: Color {
        if let emphasizedTint { return emphasizedTint.opacity(0.28) }
        guard raised && !usesLightText else { return .clear }
        return Color(red: 0.36, green: 0.29, blue: 0.2).opacity(0.10)
    }

    private var strokeColor: Color {
        if emphasizedTint != nil { return .white.opacity(0.18) }
        guard raised else { return .clear }
        return usesLightText ? .white.opacity(0.30) : RestPilotTheme.overlayInk.opacity(0.07)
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
                // Without a raised pill next to it this is the only control,
                // so it takes the raised look.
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

/// White pill holding the remaining-time ring and the countdown.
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
                .fill(usesLightText ? Color.black.opacity(0.24) : Color.white)
                .shadow(
                    color: usesLightText ? .clear : Color(red: 0.36, green: 0.29, blue: 0.2).opacity(0.11),
                    radius: 18 * scale,
                    y: 6 * scale
                )
        )
        .overlay(
            Capsule().stroke(
                usesLightText ? Color.white.opacity(0.30) : RestPilotTheme.overlayInk.opacity(0.06),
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
            usesLightText ? Color.black.opacity(0.22) : RestPilotTheme.overlayInk.opacity(0.055),
            in: Capsule()
        )
    }
}

struct OverlayCupSelectorConfig {
    let prompt: String?
    let presets: [HabitMeasurePreset]
    let unit: String
    /// When set, tapping a cup selects it (standalone water overlay). When nil,
    /// tapping a cup immediately logs that amount (merged break overlay).
    let selectedPresetID: UUID?
    let completedSummary: String?
    let onSelect: (HabitMeasurePreset) -> Void
}

private struct OverlayCupSelectorView: View {
    let config: OverlayCupSelectorConfig
    let usesLightText: Bool

    var body: some View {
        if let completedSummary = config.completedSummary {
            HStack(spacing: 7) {
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(usesLightText ? Color.white : RestPilotTheme.stand)
                Text(completedSummary)
                    .font(.system(size: 13.5, weight: .medium))
            }
            .padding(.horizontal, 16)
            .frame(height: 38)
            .background(
                usesLightText ? Color.black.opacity(0.24) : RestPilotTheme.standSurface,
                in: Capsule()
            )
            .overlay(
                Capsule().stroke(
                    usesLightText ? Color.white.opacity(0.24) : RestPilotTheme.stand.opacity(0.25),
                    lineWidth: 1
                )
            )
        } else {
            let maxAmount = Double(config.presets.map(\.amount).max() ?? 500)
            VStack(spacing: 10) {
                if let prompt = config.prompt {
                    Text(prompt)
                        .font(.system(size: 12.5, weight: .medium))
                        .opacity(usesLightText ? 0.85 : 0.62)
                }
                HStack(spacing: 10) {
                    ForEach(config.presets) { preset in
                        let isSelected = config.selectedPresetID == preset.id
                        let fillRatio = Double(preset.amount) / max(1, maxAmount)
                        let name = preset.name.trimmingCharacters(in: .whitespacesAndNewlines)
                        Button {
                            config.onSelect(preset)
                        } label: {
                            HStack(spacing: 8) {
                                WaterCupGlyph(
                                    fillFraction: fillRatio,
                                    tint: usesLightText ? .white : RestPilotTheme.overlayWaterAccent,
                                    stroke: cupStroke(selected: isSelected),
                                    width: 14,
                                    height: 17
                                )
                                VStack(alignment: .leading, spacing: 1) {
                                    if !name.isEmpty {
                                        Text(name)
                                            .font(.system(size: 11, weight: .medium))
                                            .opacity(usesLightText ? 0.82 : 0.65)
                                            .lineLimit(1)
                                    }
                                    Text("\(preset.amount) \(config.unit)")
                                        .font(.system(size: 13, weight: isSelected ? .semibold : .medium, design: .rounded))
                                        .monospacedDigit()
                                        .lineLimit(1)
                                }
                            }
                            .padding(.horizontal, 15)
                            .frame(height: 44)
                            .background(cupFill(selected: isSelected), in: Capsule())
                            .overlay(
                                Capsule().stroke(
                                    cupBorder(selected: isSelected),
                                    lineWidth: isSelected ? 1.5 : 1
                                )
                            )
                            .shadow(
                                color: isSelected && !usesLightText ? RestPilotTheme.overlayWaterAccent.opacity(0.16) : .clear,
                                radius: 10,
                                y: 3
                            )
                            .contentShape(Capsule())
                        }
                        .buttonStyle(OverlayButtonStyle())
                    }
                }
            }
        }
    }

    private func cupFill(selected: Bool) -> Color {
        if usesLightText {
            return selected ? Color.white.opacity(0.24) : Color.black.opacity(0.20)
        }
        return selected ? Color.white : Color.white.opacity(0.68)
    }

    private func cupBorder(selected: Bool) -> Color {
        if usesLightText {
            return selected ? Color.white.opacity(0.75) : Color.white.opacity(0.22)
        }
        return selected ? RestPilotTheme.overlayWaterAccent : RestPilotTheme.overlayInk.opacity(0.08)
    }

    private func cupStroke(selected: Bool) -> Color {
        if usesLightText {
            return selected ? .white : .white.opacity(0.75)
        }
        return selected ? RestPilotTheme.overlayWaterAccent : RestPilotTheme.overlayInk.opacity(0.45)
    }
}

struct BreakPresentation: View {
    let eyebrow: String
    var eyebrowIcon: String? = nil
    var secondaryChip: (title: String, icon: String, accent: Color)? = nil
    var tone: OverlayTone = .warm
    let time: String
    /// Share of the break still remaining, drawn as the countdown ring.
    var progress: Double = 1
    let content: BreakContent
    let settings: AppSettings
    let hasBackgroundImage: Bool
    let reminderMessage: String?
    var goalProgress: (current: Int, goal: Int)? = nil
    var cupSelector: OverlayCupSelectorConfig? = nil
    var primaryAction: OverlayPrimaryAction? = nil
    var snoozeTitle: String = "延后 5 分钟"
    let snoozeAction: (() -> Void)?
    let secondaryTitle: String?
    let secondaryAction: (() -> Void)?
    var enablesEscapeShortcut = true

    var body: some View {
        let usesLightText = hasBackgroundImage || settings.overlayStyle == .dimmed
        let accent = tone.lightAccent
        BreakPresentationLayout {
            VStack(spacing: 0) {
                HStack(spacing: 8) {
                    BreakKindChip(
                        title: eyebrow,
                        usesLightText: usesLightText,
                        icon: eyebrowIcon,
                        accent: accent
                    )
                    if let secondaryChip {
                        BreakKindChip(
                            title: secondaryChip.title,
                            usesLightText: usesLightText,
                            icon: secondaryChip.icon,
                            accent: secondaryChip.accent
                        )
                    }
                }
                Text(content.text)
                    .font(.system(size: 48 * settings.textScale, weight: .semibold))
                    .tracking(-0.4)
                    .multilineTextAlignment(.center)
                    .lineSpacing(6)
                    .lineLimit(3)
                    .shadow(color: .black.opacity(hasBackgroundImage ? 0.30 : 0), radius: 14, y: 2)
                    .padding(.top, 26)
                if settings.showCountdown {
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
                    .frame(maxWidth: 260)
                    .padding(.top, 22)
                }
                if let reminderMessage {
                    Text(reminderMessage)
                        .font(.system(size: 14))
                        .opacity(usesLightText ? 0.9 : 0.62)
                        .shadow(color: .black.opacity(hasBackgroundImage ? 0.35 : 0), radius: 8, y: 1)
                        .padding(.top, goalProgress != nil ? 11 : 22)
                }
                if let cupSelector {
                    OverlayCupSelectorView(config: cupSelector, usesLightText: usesLightText)
                        .padding(.top, 22)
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
    @State private var recordedWaterAmount: Int?

    var body: some View {
        let attachedHabit = session.attachedHabits.first
        let habitCompleted = attachedHabit.map { engine.isAttachedHabitCompleted($0.id) } ?? false
        let habitTotal = attachedHabit.map { engine.todayHabitTotal(for: $0.id, now: now) } ?? 0

        ZStack {
            OverlayBackground(settings: settings, backgroundPath: backgroundPath, tone: .warm)
            BreakPresentation(
                eyebrow: session.kind.displayName,
                eyebrowIcon: session.kind == .eye ? "eye" : "figure.walk",
                secondaryChip: attachedHabit.map { habit in
                    (title: habit.title, icon: habit.icon, accent: RestPilotTheme.overlayWaterAccent)
                },
                tone: .warm,
                time: formattedCountdown(remaining),
                progress: totalDuration > 0 ? remaining / totalDuration : 1,
                content: session.content,
                settings: settings,
                hasBackgroundImage: backgroundPath != nil,
                reminderMessage: reminderMessage,
                cupSelector: attachedHabit.map { habit in
                    let summary: String?
                    if habitCompleted {
                        let logged = recordedWaterAmount ?? habit.defaultAmount
                        let progress = habit.dailyGoal > 0
                            ? "今日 \(habitTotal) / \(habit.dailyGoal) \(habit.unit)"
                            : "今日 \(habitTotal) \(habit.unit)"
                        summary = "已补水 +\(logged) \(habit.unit) · \(progress)"
                    } else {
                        summary = nil
                    }
                    let prompt = habit.dailyGoal > 0
                        ? "顺手记一下这次喝了多少（今日 \(habitTotal) / \(habit.dailyGoal) \(habit.unit)）"
                        : "顺手记一下这次喝了多少"
                    return OverlayCupSelectorConfig(
                        prompt: prompt,
                        presets: habit.resolvedPresets,
                        unit: habit.unit,
                        selectedPresetID: nil,
                        completedSummary: summary,
                        onSelect: { preset in
                            recordedWaterAmount = preset.amount
                            engine.recordHabitCompletion(habit.id, amount: preset.amount)
                            now = Date()
                        }
                    )
                },
                snoozeTitle: "延后 5 分钟",
                snoozeAction: session.allowsSnooze
                    ? { engine.snoozeCurrentBreak(minutes: 5) }
                    : nil,
                secondaryTitle: skipAvailable ? secondaryTitle : nil,
                secondaryAction: skipAvailable ? secondaryAction : nil,
                enablesEscapeShortcut: !session.delaysSkip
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

    /// Seconds until the skip button appears. Zero when skipping is immediate.
    private var skipDelayRemaining: TimeInterval {
        guard session.delaysSkip else { return 0 }
        return max(0, RestDebtPolicy.skipDelay - now.timeIntervalSince(session.startedAt))
    }

    private var skipAvailable: Bool { skipDelayRemaining <= 0 }

    private var reminderMessage: String? {
        guard session.restDebt > 0 else { return nil }
        var parts = ["今天还欠 \(formattedRestDebt(session.restDebt))休息"]
        if session.extendedBy > 0 {
            parts.append("这次延长 \(formattedRestDebt(session.extendedBy))")
        }
        if !skipAvailable, settings.showSkipButton {
            parts.append("\(Int(skipDelayRemaining.rounded(.up))) 秒后可跳过")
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
    @State private var selectedPresetID: UUID

    init(
        session: HabitOverlaySession,
        engine: ScheduleEngine,
        settings: AppSettings,
        backgroundPath: String?
    ) {
        self.session = session
        self.engine = engine
        self.settings = settings
        self.backgroundPath = backgroundPath
        _selectedPresetID = State(initialValue: session.config.defaultPreset.id)
    }

    var body: some View {
        let presets = session.config.resolvedPresets
        let selectedPreset = presets.first { $0.id == selectedPresetID } ?? session.config.defaultPreset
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
                time: formattedCountdown(remaining),
                progress: totalDuration > 0 ? remaining / totalDuration : 1,
                content: session.content,
                settings: settings,
                hasBackgroundImage: backgroundPath != nil,
                reminderMessage: progressText,
                goalProgress: goal > 0 ? (current: total, goal: goal) : nil,
                cupSelector: OverlayCupSelectorConfig(
                    prompt: "选一下这次用的水杯",
                    presets: presets,
                    unit: session.config.unit,
                    selectedPresetID: selectedPreset.id,
                    completedSummary: nil,
                    onSelect: { selectedPresetID = $0.id }
                ),
                primaryAction: OverlayPrimaryAction(
                    title: "喝好了 · +\(selectedPreset.amount) \(session.config.unit)",
                    icon: session.config.icon,
                    tint: RestPilotTheme.overlayWaterAccent,
                    keycap: "return",
                    isDisabled: false,
                    action: { engine.recordHabitCompletion(session.config.id, amount: selectedPreset.amount) }
                ),
                snoozeTitle: "延后 \(HabitCoalescePolicy.snoozeMinutes) 分钟",
                snoozeAction: session.allowsSnooze
                    ? { engine.snoozeActiveHabitBreak(minutes: HabitCoalescePolicy.snoozeMinutes) }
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

    private var remaining: TimeInterval {
        engine.remaining(for: session.id, now: now)
    }

    private var totalDuration: TimeInterval {
        engine.viewState(now: now).duration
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
    @State private var previewSelectedPresetID: UUID?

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
        let selectedPresetID = previewSelectedPresetID ?? habitConfig?.defaultPreset.id

        return ZStack {
            OverlayBackground(settings: settings, backgroundPath: backgroundPath, tone: tone)
            BreakPresentation(
                eyebrow: label,
                eyebrowIcon: icon,
                tone: tone,
                time: formattedCountdown(deadline.timeIntervalSince(now)),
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
                cupSelector: habitConfig.map { config in
                    OverlayCupSelectorConfig(
                        prompt: "选一下这次用的水杯",
                        presets: config.resolvedPresets,
                        unit: config.unit,
                        selectedPresetID: selectedPresetID,
                        completedSummary: nil,
                        onSelect: { previewSelectedPresetID = $0.id }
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
