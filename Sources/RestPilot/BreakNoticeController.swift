import AppKit
import SwiftUI

@MainActor
private final class NonActivatingNoticePanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

@MainActor
private final class BreakNoticeViewModel: ObservableObject {
    @Published var notice: PreBreakNotice?
    var onSnooze: () -> Void = {}
    var onSkip: () -> Void = {}
}

@MainActor
final class BreakNoticeController {
    private var panel: NonActivatingNoticePanel?
    private let viewModel = BreakNoticeViewModel()
    private var isVisible = false
    private var animationGeneration = 0
    private let panelWidth: CGFloat = 412
    private let panelHeight: CGFloat = 58

    func update(
        notice: PreBreakNotice?,
        onSnooze: @escaping () -> Void,
        onSkip: @escaping () -> Void
    ) {
        viewModel.onSnooze = onSnooze
        viewModel.onSkip = onSkip

        guard let notice else {
            hide()
            return
        }

        viewModel.notice = notice
        showIfNeeded()
    }

    func hide() {
        guard isVisible, let panel else {
            viewModel.notice = nil
            return
        }
        isVisible = false
        animationGeneration &+= 1
        let generation = animationGeneration
        panel.ignoresMouseEvents = true
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.2
            context.timingFunction = CAMediaTimingFunction(name: .easeOut)
            panel.animator().alphaValue = 0
        } completionHandler: { [weak self] in
            Task { @MainActor in
                guard let self, self.animationGeneration == generation, !self.isVisible else { return }
                self.panel?.orderOut(nil)
                self.viewModel.notice = nil
            }
        }
    }

    private func showIfNeeded() {
        let screen = NSScreen.main ?? NSScreen.screens.first
        guard let screen else { return }

        if panel == nil {
            let newPanel = NonActivatingNoticePanel(
                contentRect: frame(on: screen),
                styleMask: [.borderless, .nonactivatingPanel],
                backing: .buffered,
                defer: false,
                screen: screen
            )
            newPanel.level = .floating
            newPanel.backgroundColor = .clear
            newPanel.isOpaque = false
            newPanel.hasShadow = false
            newPanel.isMovable = false
            newPanel.hidesOnDeactivate = false
            newPanel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
            newPanel.contentView = OverlayHostingView(rootView: AnyView(
                BreakNoticeBannerView(viewModel: viewModel)
            ))
            newPanel.alphaValue = 0
            panel = newPanel
        }

        guard let panel else { return }
        let targetFrame = frame(on: screen)
        panel.setFrame(targetFrame, display: true)
        panel.ignoresMouseEvents = false

        if !isVisible {
            isVisible = true
            animationGeneration &+= 1
            panel.alphaValue = 0
            panel.orderFrontRegardless()
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.25
                context.timingFunction = CAMediaTimingFunction(name: .easeOut)
                panel.animator().alphaValue = 1
            }
        }
    }

    private func frame(on screen: NSScreen) -> NSRect {
        let visible = screen.visibleFrame
        let x = visible.midX - panelWidth / 2
        let y = visible.maxY - panelHeight - 16
        return NSRect(x: x, y: y, width: panelWidth, height: panelHeight)
    }
}

struct BreakNoticeBannerView: View {
    @ObservedObject private var viewModel: BreakNoticeViewModel

    fileprivate init(viewModel: BreakNoticeViewModel) {
        self.viewModel = viewModel
    }

    var body: some View {
        if let notice = viewModel.notice {
            BreakNoticeContentView(
                notice: notice,
                onSnooze: viewModel.onSnooze,
                onSkip: viewModel.onSkip
            )
            .padding(6)
        }
    }
}

struct BreakNoticeContentView: View {
    let notice: PreBreakNotice
    let onSnooze: () -> Void
    let onSkip: () -> Void

    var body: some View {
        let isEye = notice.kind == .eye
        let tint = isEye ? RestPilotTheme.active : RestPilotTheme.stand
        let surface = isEye ? RestPilotTheme.activeSurface : RestPilotTheme.standSurface
        let secondsLeft = max(1, Int(ceil(notice.remaining)))

        HStack(spacing: 10) {
            IconBadge(
                systemImage: isEye ? "eye" : "figure.walk",
                tint: tint,
                surface: surface,
                size: 30,
                iconSize: 13
            )

            VStack(alignment: .leading, spacing: 1.5) {
                HStack(spacing: 5) {
                    Text("\(secondsLeft) 秒后\(notice.kind.displayName)")
                        .font(.system(size: 13, weight: .semibold))
                        .monospacedDigit()
                        .foregroundStyle(RestPilotTheme.ink)
                        .lineLimit(1)
                }
                Text(subtitleText)
                    .font(.system(size: 11))
                    .foregroundStyle(RestPilotTheme.inkSecondary)
                    .lineLimit(1)
            }

            Spacer(minLength: 4)

            HStack(spacing: 5) {
                Button(action: onSnooze) {
                    Text("延后 5 分钟")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(RestPilotTheme.ink)
                        .padding(.horizontal, 10)
                        .frame(height: 28)
                        .background(RestPilotTheme.fill, in: Capsule())
                        .contentShape(Capsule())
                }
                .buttonStyle(SoftPressStyle())

                Button(action: onSkip) {
                    Text("跳过")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(RestPilotTheme.inkSecondary)
                        .padding(.horizontal, 9)
                        .frame(height: 28)
                        .contentShape(Capsule())
                }
                .buttonStyle(SoftPressStyle())
            }
        }
        .padding(.horizontal, 12)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(
            SoftSurface(
                cornerRadius: 16,
                shadowRadius: 14,
                fill: RestPilotTheme.cardElevated,
                stroke: RestPilotTheme.hairline,
                strokeWidth: 1
            )
        )
    }

    private var subtitleText: String {
        let base = "时长 \(formattedRestDebt(notice.breakDuration))"
        if notice.extendedBy > 0 {
            return "\(base) · 含补休 +\(formattedRestDebt(notice.extendedBy))"
        }
        return base
    }
}
