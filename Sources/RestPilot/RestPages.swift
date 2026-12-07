import AppKit
import SwiftUI

// Full-screen rest pages. Every size is expressed in a layout unit `u`
// (1/100 of the width on a 16:10 baseline), so the same views render the
// real overlay and the small preview in Settings with identical proportions.

/// Largest layout unit for page content. Pure proportional scaling made the
/// glass, cards and type physically huge on 27-inch displays, so content stops
/// growing here and sits centred; backgrounds still fill the screen.
let restMaxUnit: CGFloat = 11

/// Layout unit for a page of the given size.
func restUnit(for size: CGSize, capped: Bool = true) -> CGFloat {
    let unit = max(1, min(size.width / 100, size.height / 62.5))
    return capped ? min(unit, restMaxUnit) : unit
}

private func hex(_ value: UInt32, _ opacity: Double = 1) -> Color {
    Color(
        .sRGB,
        red: Double((value >> 16) & 0xFF) / 255,
        green: Double((value >> 8) & 0xFF) / 255,
        blue: Double(value & 0xFF) / 255,
        opacity: opacity
    )
}

// MARK: - Actions

/// Buttons along the bottom of a rest page. Escape triggers the secondary
/// action while keyboard shortcuts are enabled.
struct RestPageActions {
    var snoozeTitle: String? = nil
    var snooze: (() -> Void)? = nil
    var secondaryTitle: String? = nil
    var secondary: (() -> Void)? = nil
    var enablesKeyboardShortcuts = true

    var isEmpty: Bool { snooze == nil && secondary == nil }
}

private enum RestActionStyle {
    /// Quiet text links for the dark eye page.
    case faint
    /// Raised pill plus a ghost link on the light pages.
    case pill(fill: Color, shadow: Color, ink: Color)
}

private struct RestActionBar: View {
    let actions: RestPageActions
    let style: RestActionStyle
    let u: CGFloat
    /// Suspends Escape while a text field owns the keyboard.
    var suppressesEscape = false

    var body: some View {
        HStack(spacing: faint ? 2.6 * u : 1.8 * u) {
            if let snooze = actions.snooze, let title = actions.snoozeTitle {
                Button(action: snooze) { snoozeLabel(title) }
                    .buttonStyle(SoftPressStyle())
            }
            if let secondary = actions.secondary, let title = actions.secondaryTitle {
                let escapes = actions.enablesKeyboardShortcuts && !suppressesEscape
                let button = Button(action: secondary) { secondaryLabel(title, showsEsc: escapes) }
                    .buttonStyle(SoftPressStyle())
                if escapes {
                    button.keyboardShortcut(.escape, modifiers: [])
                } else {
                    button
                }
            }
        }
        .font(.system(size: (faint ? 1.2 : 1.3) * u, weight: .regular))
    }

    private var faint: Bool {
        if case .faint = style { return true }
        return false
    }

    @ViewBuilder
    private func snoozeLabel(_ title: String) -> some View {
        switch style {
        case .faint:
            HoverFadeLabel(opacity: 0.38, hoverOpacity: 0.72) {
                Text(title).foregroundStyle(hex(0xECE4D8))
            }
        case .pill(let fill, let shadow, let ink):
            Text(title)
                .font(.system(size: 1.3 * u, weight: .medium))
                .foregroundStyle(ink)
                .padding(.horizontal, 2.2 * u)
                .padding(.vertical, 0.9 * u)
                .background(
                    Capsule()
                        .fill(fill)
                        .shadow(color: shadow, radius: 0.8 * u, y: 0.5 * u)
                )
                .contentShape(Capsule())
        }
    }

    @ViewBuilder
    private func secondaryLabel(_ title: String, showsEsc: Bool) -> some View {
        switch style {
        case .faint:
            HoverFadeLabel(opacity: 0.38, hoverOpacity: 0.72) {
                labelWithEsc(title, showsEsc: showsEsc, chip: hex(0xECE4D8, 0.12))
                    .foregroundStyle(hex(0xECE4D8))
            }
        case .pill(_, _, let ink):
            HoverFadeLabel(opacity: 0.55, hoverOpacity: 0.85) {
                labelWithEsc(title, showsEsc: showsEsc, chip: ink.opacity(0.14))
                    .foregroundStyle(ink)
            }
        }
    }

    private func labelWithEsc(_ title: String, showsEsc: Bool, chip: Color) -> some View {
        HStack(spacing: 0.4 * u) {
            Text(title)
            if showsEsc {
                Text("esc")
                    .font(.system(size: 1.0 * u, weight: .medium, design: .rounded))
                    .padding(.horizontal, 0.55 * u)
                    .padding(.vertical, 0.12 * u)
                    .background(chip, in: RoundedRectangle(cornerRadius: 0.6 * u, style: .continuous))
            }
        }
        .padding(.vertical, 0.9 * u)
        .contentShape(Rectangle())
    }
}

private struct HoverFadeLabel<Content: View>: View {
    let opacity: Double
    let hoverOpacity: Double
    @ViewBuilder let content: Content
    @State private var hovering = false

    var body: some View {
        content
            .opacity(hovering ? hoverOpacity : opacity)
            .animation(.easeOut(duration: 0.2), value: hovering)
            .onHover { hovering = $0 }
    }
}

// MARK: - Ambient background

/// Soft colour field that slowly drifts; stands in for a blurred blob.
private struct DriftingGlow: View {
    let color: Color
    let opacity: Double
    let diameter: CGFloat
    let center: CGPoint
    let drift: CGSize
    let scale: CGFloat
    let period: Double
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var moved = false

    var body: some View {
        Circle()
            .fill(
                RadialGradient(
                    colors: [color.opacity(opacity), color.opacity(opacity * 0.55), color.opacity(0)],
                    center: .center,
                    startRadius: 0,
                    endRadius: diameter / 2
                )
            )
            .frame(width: diameter, height: diameter)
            .scaleEffect(moved ? scale : 1)
            .position(
                x: center.x + (moved ? drift.width : 0),
                y: center.y + (moved ? drift.height : 0)
            )
            .onAppear {
                guard !reduceMotion else { return }
                withAnimation(.easeInOut(duration: period).repeatForever(autoreverses: true)) {
                    moved = true
                }
            }
    }
}

// MARK: - Eye

/// Eye break: dark and low-contrast so the gaze leaves the screen. The time
/// sits in a corner; near the end the page brightens and calls you back.
struct EyeRestBackground: View {
    var body: some View {
        GeometryReader { proxy in
            let u = restUnit(for: proxy.size, capped: false)
            ZStack {
                RadialGradient(
                    colors: [hex(0x1F1B17), hex(0x12100E), hex(0x0B0A09)],
                    center: UnitPoint(x: 0.5, y: 0.62),
                    startRadius: 0,
                    endRadius: max(proxy.size.width, proxy.size.height) * 0.75
                )
                DriftingGlow(
                    color: hex(0xD69660),
                    opacity: 0.16,
                    diameter: 64 * u,
                    center: CGPoint(x: proxy.size.width / 2, y: proxy.size.height * 0.55),
                    drift: CGSize(width: 7 * u, height: 5 * u),
                    scale: 1.12,
                    period: 14
                )
                .scaleEffect(x: 1, y: 0.66)
            }
        }
        .clipped()
    }
}

struct EyeRestContent: View {
    let message: String
    let remaining: TimeInterval
    let total: TimeInterval
    let showsCountdown: Bool
    let endsWithSound: Bool
    var note: String? = nil
    let actions: RestPageActions

    /// Seconds before the end at which the page brightens.
    nonisolated static let returnLeadTime: TimeInterval = 2

    nonisolated static func isReturning(remaining: TimeInterval, total: TimeInterval) -> Bool {
        total > 0 && remaining <= returnLeadTime
    }

    /// Splits "看向窗外，或房间里最远的地方" into a headline and a softer line.
    nonisolated static func split(_ message: String) -> (headline: String, detail: String?) {
        let text = message.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let comma = text.firstIndex(where: { $0 == "，" || $0 == "," }) else {
            return (text, nil)
        }
        let head = text[..<comma].trimmingCharacters(in: .whitespaces)
        let tail = text[text.index(after: comma)...].trimmingCharacters(in: .whitespaces)
        guard !head.isEmpty, !tail.isEmpty, head.count <= 14 else { return (text, nil) }
        return (head, tail)
    }

    var body: some View {
        GeometryReader { proxy in
            let u = restUnit(for: proxy.size)
            let returning = Self.isReturning(remaining: remaining, total: total)
            let parts = Self.split(message)
            ZStack {
                Text("眼睛休息")
                    .font(.system(size: 1.1 * u))
                    .tracking(0.3 * 1.1 * u)
                    .foregroundStyle(hex(0xECE4D8))
                    .opacity(returning ? 0 : 0.32)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    .padding(.leading, 5 * u)
                    .padding(.top, 4 * u)

                VStack(spacing: 0) {
                    Text(parts.headline)
                        .font(.system(size: 4.6 * u, weight: .light))
                        .tracking(0.06 * 4.6 * u)
                        .opacity(0.82)
                        .lineLimit(3)
                        .minimumScaleFactor(0.6)
                    if let detail = parts.detail {
                        Text(detail)
                            .font(.system(size: 2 * u, weight: .light))
                            .tracking(0.04 * 2 * u)
                            .opacity(0.46)
                            .padding(.top, 1.4 * u)
                    }
                    Text(endsWithSound ? "不用看屏幕，时间到了会响一声" : "不用看屏幕，时间到了画面会亮起来")
                        .font(.system(size: 1.15 * u))
                        .opacity(0.26)
                        .padding(.top, 4.5 * u)
                    if let note {
                        Text(note)
                            .font(.system(size: 1.1 * u))
                            .opacity(0.22)
                            .padding(.top, 0.8 * u)
                    }
                }
                .multilineTextAlignment(.center)
                .foregroundStyle(hex(0xECE4D8))
                .frame(maxWidth: 70 * u)
                .opacity(returning ? 0 : 1)

                // Warm wash and the call back.
                ZStack {
                    RadialGradient(
                        colors: [hex(0xF6EEE3), hex(0xE9DFD1)],
                        center: UnitPoint(x: 0.5, y: 0.55),
                        startRadius: 0,
                        endRadius: proxy.size.width * 0.6
                    )
                    Text("好了，回来吧")
                        .font(.system(size: 3.2 * u))
                        .tracking(0.08 * 3.2 * u)
                        .foregroundStyle(hex(0x2A251F))
                }
                .opacity(returning ? 1 : 0)
                .allowsHitTesting(false)

                if showsCountdown {
                    HStack(spacing: 0.8 * u) {
                        ProgressRing(
                            progress: total > 0 ? remaining / total : 1,
                            lineWidth: 0.19 * u,
                            tint: hex(0xECE4D8),
                            track: hex(0xECE4D8, 0.3)
                        )
                        .frame(width: 1.5 * u, height: 1.5 * u)
                        Text(formattedCountdown(remaining))
                            .font(.system(size: 1.2 * u))
                            .monospacedDigit()
                    }
                    .foregroundStyle(hex(0xECE4D8))
                    .opacity(returning ? 0 : 0.34)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
                    .padding(.trailing, 5 * u)
                    .padding(.bottom, 4 * u)
                }

                if !actions.isEmpty {
                    RestActionBar(actions: actions, style: .faint, u: u)
                        .opacity(returning ? 0 : 1)
                        .allowsHitTesting(!returning)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                        .padding(.bottom, 3.2 * u)
                }
            }
            .animation(.easeInOut(duration: 1.2), value: returning)
        }
    }
}

struct EyeRestPage: View {
    let message: String
    let remaining: TimeInterval
    let total: TimeInterval
    let showsCountdown: Bool
    let endsWithSound: Bool
    var note: String? = nil
    let actions: RestPageActions

    var body: some View {
        ZStack {
            EyeRestBackground()
            EyeRestContent(
                message: message,
                remaining: remaining,
                total: total,
                showsCountdown: showsCountdown,
                endsWithSound: endsWithSound,
                note: note,
                actions: actions
            )
        }
    }
}

// MARK: - Stand

/// Built-in steps for a stand break, lit up one after another.
enum StandRestSteps {
    static let all: [(title: String, detail: String)] = [
        ("站起来，走到窗边", "离开椅子就算开始"),
        ("双手上举，伸展 10 秒", "拉开肩背"),
        ("慢慢转动肩颈", "左右各 5 圈"),
        ("喝口水再回来", "顺便补个水")
    ]

    /// Step in progress: the break is split into equal slices, one per step.
    static func activeIndex(remaining: TimeInterval, total: TimeInterval) -> Int {
        guard total > 0 else { return 0 }
        let elapsed = min(1, max(0, 1 - remaining / total))
        return min(all.count - 1, Int(elapsed * Double(all.count)))
    }
}

private struct StandPalette {
    let ink: Color
    let accent: Color
    let stepFill: Color
    let stepActiveFill: Color
    let stepShadow: Color
    let numberFill: Color
    let track: Color
    let pillFill: Color
    let pillShadow: Color

    static func resolve(_ scheme: ColorScheme) -> StandPalette {
        scheme == .dark
            ? StandPalette(
                ink: hex(0xECE4D8),
                accent: hex(0xEE8350),
                stepFill: Color.white.opacity(0.05),
                stepActiveFill: Color.white.opacity(0.13),
                stepShadow: Color.black.opacity(0.28),
                numberFill: Color.white.opacity(0.08),
                track: Color.white.opacity(0.12),
                pillFill: Color.white.opacity(0.12),
                pillShadow: Color.black.opacity(0.22)
            )
            : StandPalette(
                ink: hex(0x24221F),
                accent: hex(0xDF6A34),
                stepFill: Color.white.opacity(0.30),
                stepActiveFill: Color.white.opacity(0.86),
                stepShadow: hex(0x78461E, 0.12),
                numberFill: hex(0x24221F, 0.06),
                track: hex(0x24221F, 0.10),
                pillFill: Color.white.opacity(0.70),
                pillShadow: hex(0x78461E, 0.10)
            )
    }
}

struct StandRestBackground: View {
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        GeometryReader { proxy in
            let u = restUnit(for: proxy.size, capped: false)
            let dark = colorScheme == .dark
            ZStack {
                LinearGradient(
                    stops: dark
                        ? [.init(color: hex(0x2B2622), location: 0), .init(color: hex(0x24201D), location: 0.55), .init(color: hex(0x1D1A18), location: 1)]
                        : [.init(color: hex(0xF6E7D8), location: 0), .init(color: hex(0xEEDCCB), location: 0.55), .init(color: hex(0xE4D7C6), location: 1)],
                    startPoint: UnitPoint(x: 0.33, y: 0),
                    endPoint: UnitPoint(x: 0.67, y: 1)
                )
                DriftingGlow(
                    color: dark ? hex(0x7A4D30) : hex(0xF4B593),
                    opacity: dark ? 0.5 : 0.62,
                    diameter: 64 * u,
                    center: CGPoint(x: 11 * u, y: 5 * u),
                    drift: CGSize(width: 7 * u, height: 5 * u),
                    scale: 1.12,
                    period: 17
                )
                DriftingGlow(
                    color: dark ? hex(0x36594A) : hex(0xBFD2B6),
                    opacity: dark ? 0.42 : 0.68,
                    diameter: 60 * u,
                    center: CGPoint(x: proxy.size.width - 11 * u, y: proxy.size.height - 1 * u),
                    drift: CGSize(width: -6 * u, height: -4 * u),
                    scale: 1.08,
                    period: 21
                )
            }
        }
        .clipped()
    }
}

struct StandRestContent: View {
    let title: String
    let remaining: TimeInterval
    let total: TimeInterval
    let showsCountdown: Bool
    let endsWithSound: Bool
    var note: String? = nil
    let actions: RestPageActions
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        GeometryReader { proxy in
            let u = restUnit(for: proxy.size)
            let palette = StandPalette.resolve(colorScheme)
            let active = StandRestSteps.activeIndex(remaining: remaining, total: total)
            ZStack {
                HStack(alignment: .center, spacing: 0) {
                    leftColumn(u: u, palette: palette)
                        .frame(width: 44 * u, alignment: .leading)
                    Spacer(minLength: 4 * u)
                    steps(active: active, u: u, palette: palette)
                        .frame(width: 34 * u)
                }
                .padding(.horizontal, 7 * u)
                .frame(maxWidth: .infinity, maxHeight: .infinity)

                if !actions.isEmpty {
                    RestActionBar(
                        actions: actions,
                        style: .pill(fill: palette.pillFill, shadow: palette.pillShadow, ink: palette.ink),
                        u: u
                    )
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
                    .padding(.leading, 7 * u)
                    .padding(.bottom, 4.5 * u)
                }
            }
            .frame(width: min(proxy.size.width, 100 * u))
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .foregroundStyle(palette.ink)
        }
    }

    private func leftColumn(u: CGFloat, palette: StandPalette) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 0.7 * u) {
                Circle().fill(palette.accent).frame(width: 0.7 * u, height: 0.7 * u)
                Text("站立休息")
            }
            .font(.system(size: 1.25 * u))
            .opacity(0.6)
            .padding(.bottom, 1.4 * u)

            Text(title)
                .font(.system(size: 3.4 * u, weight: .semibold))
                .lineLimit(2)
                .minimumScaleFactor(0.7)
                .padding(.bottom, 2.2 * u)

            if showsCountdown {
                Text(formattedCountdown(remaining))
                    .font(.system(size: 15 * u, weight: .ultraLight))
                    .tracking(-0.04 * 15 * u)
                    .monospacedDigit()
                    .lineLimit(1)
                    .fixedSize()

                ZStack(alignment: .leading) {
                    Capsule().fill(palette.track)
                    Capsule()
                        .fill(palette.accent)
                        .frame(width: 36 * u * max(0, min(1, total > 0 ? remaining / total : 1)))
                        .animation(.linear(duration: 1), value: remaining)
                }
                .frame(width: 36 * u, height: 0.7 * u)
                .padding(.top, 2.6 * u)
            }

            Text(noteText)
                .font(.system(size: 1.15 * u))
                .opacity(0.5)
                .padding(.top, 1.4 * u)
        }
    }

    private var noteText: String {
        let lead = endsWithSound ? "时间到会响一声，回来就能继续工作" : "时间到就能回来继续工作"
        guard let note else { return lead }
        return "\(lead) · \(note)"
    }

    private func steps(active: Int, u: CGFloat, palette: StandPalette) -> some View {
        VStack(spacing: 1.1 * u) {
            ForEach(Array(StandRestSteps.all.enumerated()), id: \.offset) { index, step in
                let isActive = index == active
                let isDone = index < active
                HStack(spacing: 1.4 * u) {
                    ZStack {
                        Circle().fill(
                            isActive ? palette.accent
                                : isDone ? palette.accent.opacity(0.16)
                                : palette.numberFill
                        )
                        if isDone {
                            Image(systemName: "checkmark")
                                .font(.system(size: 1.05 * u, weight: .bold))
                                .foregroundStyle(palette.accent)
                        } else {
                            Text("\(index + 1)")
                                .font(.system(size: 1.15 * u, weight: .semibold))
                                .foregroundStyle(isActive ? Color.white : palette.ink.opacity(0.45))
                        }
                    }
                    .frame(width: 2.6 * u, height: 2.6 * u)

                    VStack(alignment: .leading, spacing: 0.3 * u) {
                        Text(step.title).font(.system(size: 1.5 * u))
                        Text(step.detail).font(.system(size: 1.1 * u)).opacity(0.8)
                    }
                    .lineLimit(1)
                    Spacer(minLength: 0)
                }
                .foregroundStyle(palette.ink.opacity(isActive ? 1 : isDone ? 0.35 : 0.45))
                .padding(.vertical, 1.6 * u)
                .padding(.horizontal, 2 * u)
                .background(
                    RoundedRectangle(cornerRadius: 2.6 * u, style: .continuous)
                        .fill(isActive ? palette.stepActiveFill : palette.stepFill)
                        .shadow(color: isActive ? palette.stepShadow : .clear, radius: 1.4 * u, y: 0.8 * u)
                )
            }
        }
        .animation(.easeInOut(duration: 0.6), value: active)
    }
}

struct StandRestPage: View {
    let title: String
    let remaining: TimeInterval
    let total: TimeInterval
    let showsCountdown: Bool
    let endsWithSound: Bool
    var note: String? = nil
    let actions: RestPageActions

    var body: some View {
        ZStack {
            StandRestBackground()
            StandRestContent(
                title: title,
                remaining: remaining,
                total: total,
                showsCountdown: showsCountdown,
                endsWithSound: endsWithSound,
                note: note,
                actions: actions
            )
        }
    }
}

// MARK: - Water

private struct WaterPalette {
    let ink: Color
    let accent: Color
    let cardTop: Color
    let cardBottom: Color
    let cardHover: Color
    let cardShadow: Color
    let cardHoverShadow: Color
    let fieldFill: Color
    let pillFill: Color
    let pillShadow: Color
    /// Multiplier for the white glass highlights.
    let glassLight: Double

    static func resolve(_ scheme: ColorScheme) -> WaterPalette {
        scheme == .dark
            ? WaterPalette(
                ink: hex(0xE6EEF2),
                accent: hex(0x4DB2EA),
                cardTop: Color.white.opacity(0.10),
                cardBottom: Color.white.opacity(0.05),
                cardHover: Color.white.opacity(0.15),
                cardShadow: Color.black.opacity(0.22),
                cardHoverShadow: hex(0x4DB2EA, 0.22),
                fieldFill: Color.white.opacity(0.08),
                pillFill: Color.white.opacity(0.12),
                pillShadow: Color.black.opacity(0.22),
                glassLight: 0.42
            )
            : WaterPalette(
                ink: hex(0x24221F),
                accent: hex(0x0E86C7),
                cardTop: Color.white.opacity(0.88),
                cardBottom: Color.white.opacity(0.62),
                cardHover: Color.white,
                cardShadow: hex(0x1E5A82, 0.08),
                cardHoverShadow: hex(0x0E86C7, 0.18),
                fieldFill: Color.white.opacity(0.55),
                pillFill: Color.white.opacity(0.72),
                pillShadow: hex(0x1E5A82, 0.10),
                glassLight: 1
            )
    }
}

struct WaterRestBackground: View {
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        GeometryReader { proxy in
            let u = restUnit(for: proxy.size, capped: false)
            let dark = colorScheme == .dark
            ZStack {
                LinearGradient(
                    stops: dark
                        ? [.init(color: hex(0x1E2A33), location: 0), .init(color: hex(0x19242D), location: 0.6), .init(color: hex(0x141D25), location: 1)]
                        : [.init(color: hex(0xEAF2F5), location: 0), .init(color: hex(0xDDE9EE), location: 0.6), .init(color: hex(0xD4E3EA), location: 1)],
                    startPoint: UnitPoint(x: 0.37, y: 0),
                    endPoint: UnitPoint(x: 0.63, y: 1)
                )
                DriftingGlow(
                    color: dark ? hex(0x215F86) : hex(0xA9D6EE),
                    opacity: dark ? 0.48 : 0.62,
                    diameter: 62 * u,
                    center: CGPoint(x: proxy.size.width - 14 * u, y: 6 * u),
                    drift: CGSize(width: -6 * u, height: -4 * u),
                    scale: 1.08,
                    period: 18
                )
                DriftingGlow(
                    color: dark ? hex(0x1F5A52) : hex(0xBFE3D8),
                    opacity: dark ? 0.4 : 0.62,
                    diameter: 54 * u,
                    center: CGPoint(x: 8 * u, y: proxy.size.height),
                    drift: CGSize(width: 7 * u, height: 5 * u),
                    scale: 1.12,
                    period: 22
                )
            }
        }
        .clipped()
    }
}

/// How a preset is drawn: bigger amounts get bigger vessels.
enum CupArtKind: Equatable {
    case shortGlass
    case tallGlass
    case bottle

    init(amount: Int) {
        switch amount {
        case ..<200: self = .shortGlass
        case 200..<400: self = .tallGlass
        default: self = .bottle
        }
    }

    /// Drawn height in layout units.
    var height: CGFloat {
        switch self {
        case .shortGlass: 6
        case .tallGlass: 7.6
        case .bottle: 8.2
        }
    }

    /// Cropped drawing area in the 36×36 artwork space.
    var viewBox: CGRect {
        switch self {
        case .shortGlass: CGRect(x: 5, y: 8, width: 26, height: 26.5)
        case .tallGlass: CGRect(x: 5, y: 1.5, width: 26, height: 33)
        case .bottle: CGRect(x: 8, y: 0.5, width: 20, height: 35)
        }
    }
}

struct WaterRestContent: View {
    let title: String
    let message: String
    let total: Int
    let goal: Int
    let unit: String
    let presets: [HabitMeasurePreset]
    let defaultPresetID: UUID
    let onCommit: (Int) -> Void
    let actions: RestPageActions
    @Environment(\.colorScheme) private var colorScheme
    @State private var hoveredPresetID: UUID?
    @State private var isEditingCustom = false
    @State private var customAmountText = ""
    @FocusState private var isCustomFieldFocused: Bool

    static let customAmountRange = 1...3000

    private var parsedCustomAmount: Int {
        Int(customAmountText.trimmingCharacters(in: .whitespaces)) ?? 0
    }

    private var isCustomAmountValid: Bool {
        Self.customAmountRange.contains(parsedCustomAmount)
    }

    /// Amount being previewed: the cup under the pointer, otherwise a valid
    /// amount typed into the custom field.
    private var previewAmount: Int? {
        if let hovered = presets.first(where: { $0.id == hoveredPresetID }) {
            return hovered.amount
        }
        return isEditingCustom && isCustomAmountValid ? parsedCustomAmount : nil
    }

    var body: some View {
        GeometryReader { proxy in
            let u = restUnit(for: proxy.size)
            let palette = WaterPalette.resolve(colorScheme)
            ZStack {
                HStack(alignment: .center, spacing: 7 * u) {
                    vesselColumn(u: u, palette: palette)
                    panel(u: u, palette: palette, available: proxy.size.width - 30 * u)
                }
                .padding(.bottom, 4 * u)
                .frame(maxWidth: .infinity, maxHeight: .infinity)

                if !actions.isEmpty {
                    RestActionBar(
                        actions: actions,
                        style: .pill(fill: palette.pillFill, shadow: palette.pillShadow, ink: palette.ink),
                        u: u,
                        suppressesEscape: isCustomFieldFocused
                    )
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                    .padding(.bottom, 4.5 * u)
                }
            }
            .foregroundStyle(palette.ink)
        }
    }

    // MARK: Vessel and today's total

    private func vesselColumn(u: CGFloat, palette: WaterPalette) -> some View {
        let preview = previewAmount.map { total + $0 }
        return VStack(spacing: 0) {
            if goal > 0 {
                WaterVessel(
                    level: min(1, Double(total) / Double(goal)),
                    ghostLevel: min(1, Double(preview ?? total) / Double(goal)),
                    light: palette.glassLight
                )
                .frame(width: 15 * u, height: 15 * u * 250 / 140)
                .shadow(color: palette.accent.opacity(0.18), radius: 1.6 * u, y: 1.2 * u)
                .animation(.timingCurve(0.2, 0.8, 0.2, 1, duration: 1), value: total)
                .animation(.timingCurve(0.2, 0.8, 0.2, 1, duration: 0.6), value: preview)
                .padding(.bottom, 2 * u)
            }
            // Today's total sets the position; a preview keeps the ones digit
            // where it is and grows extra digits to the left. Equal-width
            // digits roll in place.
            Text(verbatim: "\(total)")
                .font(.system(size: 5 * u, weight: .light))
                .monospacedDigit()
                .fixedSize()
                .hidden()
                .overlay(alignment: .trailing) {
                    Text(verbatim: "\(preview ?? total)")
                        .font(.system(size: 5 * u, weight: .light))
                        .monospacedDigit()
                        .modifier(RollingDigits())
                        .foregroundStyle(palette.accent)
                        .opacity(preview == nil ? 1 : 0.55)
                        .fixedSize()
                }
            Text(verbatim: goal > 0 ? "/ \(goal) \(unit) · 今天已喝" : "\(unit) · 今天已喝")
                .font(.system(size: 1.2 * u))
                .opacity(0.5)
                .padding(.top, 0.5 * u)
                .fixedSize()
        }
        // A fixed column width keeps the glass and cards still while the
        // number gains or loses a digit.
        .frame(width: 20 * u)
        .animation(.easeInOut(duration: 0.35), value: preview)
    }

    // MARK: Panel

    private func panel(u: CGFloat, palette: WaterPalette, available: CGFloat) -> some View {
        let gap = 1.2 * u
        // Three cards fill the base width; more cards widen the panel, then scroll.
        let baseWidth = 46 * u
        let cardWidth = (baseWidth - 2 * gap) / 3
        let rowWidth = CGFloat(presets.count) * cardWidth + CGFloat(max(0, presets.count - 1)) * gap
        let width = min(max(baseWidth, rowWidth), 66 * u, max(baseWidth, available))
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 0.6 * u) {
                Circle().fill(palette.accent).frame(width: 0.7 * u, height: 0.7 * u)
                Text(title)
            }
            .font(.system(size: 1.25 * u))
            .opacity(0.6)
            .padding(.bottom, 1.2 * u)

            Text(message)
                .font(.system(size: 3.4 * u, weight: .semibold))
                .lineLimit(2)
                .minimumScaleFactor(0.7)
                .padding(.bottom, 0.8 * u)

            Text("喝完点一下就记下来")
                .font(.system(size: 1.3 * u))
                .opacity(0.5)
                .padding(.bottom, 2.6 * u)

            // Cards have a fixed width, so the row width is known up front;
            // comparing it directly avoids sub-point rounding in ViewThatFits.
            Group {
                if rowWidth <= width + 1 {
                    cupRow(u: u, gap: gap, cardWidth: cardWidth, palette: palette)
                } else {
                    ScrollView(.horizontal, showsIndicators: false) {
                        cupRow(u: u, gap: gap, cardWidth: cardWidth, palette: palette)
                            .padding(.vertical, 1.4 * u)
                            .padding(.horizontal, 0.4 * u)
                    }
                    .padding(.vertical, -1.4 * u)
                    .mask(
                        LinearGradient(
                            stops: [.init(color: .black, location: 0.9), .init(color: .clear, location: 1)],
                            startPoint: .leading,
                            endPoint: .trailing
                        )
                    )
                }
            }
            .frame(width: width, alignment: .leading)

            customAmount(u: u, palette: palette)
                .padding(.top, 1.6 * u)
        }
        .frame(width: width, alignment: .leading)
    }

    private func cupRow(u: CGFloat, gap: CGFloat, cardWidth: CGFloat, palette: WaterPalette) -> some View {
        HStack(spacing: gap) {
            ForEach(presets) { preset in
                let isDefault = preset.id == defaultPresetID
                let shortcut = isDefault && actions.enablesKeyboardShortcuts && !isCustomFieldFocused
                let card = Button { onCommit(preset.amount) } label: {
                    CupCard(
                        preset: preset,
                        unit: unit,
                        isHovered: hoveredPresetID == preset.id,
                        palette: palette,
                        u: u
                    )
                    .frame(width: cardWidth)
                }
                .buttonStyle(SoftPressStyle())
                .onHover { inside in
                    if inside { hoveredPresetID = preset.id }
                }
                if shortcut {
                    card.keyboardShortcut(.return, modifiers: [])
                } else {
                    card
                }
            }
        }
        .fixedSize()
        // Clear the preview only when the pointer leaves the whole row, so
        // moving between cards doesn't flash back to today's total.
        .onHover { inside in
            if !inside { hoveredPresetID = nil }
        }
    }

    @ViewBuilder
    private func customAmount(u: CGFloat, palette: WaterPalette) -> some View {
        HStack(spacing: 0.8 * u) {
            Text("别的量？").opacity(0.5)
            if isEditingCustom {
                HStack(spacing: 0.5 * u) {
                    TextField("毫升数", text: $customAmountText)
                        .textFieldStyle(.plain)
                        .font(.system(size: 1.3 * u, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                        .frame(width: 5.5 * u)
                        .focused($isCustomFieldFocused)
                        .onChange(of: customAmountText) { newValue in
                            let digits = String(newValue.filter(\.isNumber).prefix(4))
                            if digits != newValue { customAmountText = digits }
                        }
                        .onChange(of: isCustomFieldFocused) { focused in
                            if focused {
                                NSApp.activate(ignoringOtherApps: true)
                            } else if customAmountText.isEmpty {
                                isEditingCustom = false
                            }
                        }
                        .onSubmit(commitCustomAmount)
                        .onExitCommand {
                            customAmountText = ""
                            isCustomFieldFocused = false
                            isEditingCustom = false
                        }
                        .accessibilityLabel("自定义饮水量")
                    Text(unit).opacity(0.5)
                    Button(action: commitCustomAmount) {
                        Text("记录")
                            .font(.system(size: 1.15 * u, weight: .semibold))
                            .foregroundStyle(isCustomAmountValid ? Color.white : palette.ink.opacity(0.35))
                            .padding(.horizontal, 1 * u)
                            .padding(.vertical, 0.35 * u)
                            .background(
                                isCustomAmountValid ? palette.accent : palette.ink.opacity(0.06),
                                in: Capsule()
                            )
                            .contentShape(Capsule())
                    }
                    .buttonStyle(SoftPressStyle())
                    .disabled(!isCustomAmountValid)
                }
                .padding(.leading, 1.1 * u)
                .padding(.trailing, 0.4 * u)
                .padding(.vertical, 0.35 * u)
                .background(palette.fieldFill, in: Capsule())
                .overlay(Capsule().stroke(palette.accent.opacity(isCustomFieldFocused ? 0.6 : 0), lineWidth: 0.12 * u))
            } else {
                Button {
                    isEditingCustom = true
                    DispatchQueue.main.async { isCustomFieldFocused = true }
                } label: {
                    Text("输入毫升数")
                        .padding(.horizontal, 1 * u)
                        .padding(.vertical, 0.35 * u)
                        .background(palette.fieldFill, in: Capsule())
                        .contentShape(Capsule())
                }
                .buttonStyle(SoftPressStyle())
                .opacity(0.8)
            }
        }
        .font(.system(size: 1.2 * u))
    }

    private func commitCustomAmount() {
        guard isCustomAmountValid else { return }
        onCommit(parsedCustomAmount)
    }
}

/// Digits roll to the new value where the system supports it (macOS 14+).
private struct RollingDigits: ViewModifier {
    func body(content: Content) -> some View {
        if #available(macOS 14.0, *) {
            content.contentTransition(.numericText())
        } else {
            content
        }
    }
}

private struct CupCard: View {
    let preset: HabitMeasurePreset
    let unit: String
    let isHovered: Bool
    let palette: WaterPalette
    let u: CGFloat

    var body: some View {
        let kind = CupArtKind(amount: preset.amount)
        let name = preset.name.trimmingCharacters(in: .whitespacesAndNewlines)
        let shape = RoundedRectangle(cornerRadius: 2.8 * u, style: .continuous)
        VStack(spacing: 0) {
            ZStack(alignment: .bottom) {
                Ellipse()
                    .fill(RadialGradient(colors: [palette.accent.opacity(0.22), palette.accent.opacity(0)], center: .center, startRadius: 0, endRadius: 2.7 * u))
                    .frame(width: 5.4 * u, height: 0.8 * u)
                    .offset(y: 0.3 * u)
                CupArt(kind: kind, light: palette.glassLight)
                    .frame(
                        width: kind.height * u * kind.viewBox.width / kind.viewBox.height,
                        height: kind.height * u
                    )
                    .rotationEffect(.degrees(isHovered ? -3 : 0), anchor: .bottom)
                    .offset(y: isHovered ? -0.5 * u : 0)
            }
            .frame(maxWidth: .infinity)
            .frame(height: 8 * u, alignment: .bottom)
            .padding(.bottom, 1.3 * u)

            HStack(alignment: .firstTextBaseline, spacing: 0.6 * u) {
                if !name.isEmpty {
                    Text(name)
                        .font(.system(size: 1.2 * u))
                        .opacity(0.55)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
                Spacer(minLength: 0)
                HStack(alignment: .firstTextBaseline, spacing: 0.2 * u) {
                    Text(verbatim: "+\(preset.amount)")
                        .font(.system(size: 1.9 * u, weight: .semibold))
                        .monospacedDigit()
                    Text(unit)
                        .font(.system(size: 1.1 * u, weight: .medium))
                        .opacity(0.5)
                }
                .fixedSize()
                .layoutPriority(1)
            }
        }
        .padding(.vertical, 1.6 * u)
        .padding(.horizontal, 1.5 * u)
        .background(
            shape
                .fill(background)
                .shadow(
                    color: isHovered ? palette.cardHoverShadow : palette.cardShadow,
                    radius: (isHovered ? 1.6 : 1.2) * u,
                    y: (isHovered ? 1.2 : 0.6) * u
                )
        )
        .contentShape(shape)
        .offset(y: isHovered ? -0.4 * u : 0)
        .animation(.timingCurve(0.2, 0.8, 0.2, 1, duration: 0.3), value: isHovered)
    }

    private var background: AnyShapeStyle {
        if isHovered { return AnyShapeStyle(palette.cardHover) }
        return AnyShapeStyle(LinearGradient(colors: [palette.cardTop, palette.cardBottom], startPoint: .top, endPoint: .bottom))
    }
}

struct WaterRestPage: View {
    let title: String
    let message: String
    let total: Int
    let goal: Int
    let unit: String
    let presets: [HabitMeasurePreset]
    let defaultPresetID: UUID
    let onCommit: (Int) -> Void
    let actions: RestPageActions

    var body: some View {
        ZStack {
            WaterRestBackground()
            WaterRestContent(
                title: title,
                message: message,
                total: total,
                goal: goal,
                unit: unit,
                presets: presets,
                defaultPresetID: defaultPresetID,
                onCommit: onCommit,
                actions: actions
            )
        }
    }
}

// MARK: - Drawing

private let waterBlue = hex(0x0E86C7)
private let waterTop = hex(0x8ED8F8)
private let waterMid = hex(0x4DB2EA)
private let waterDeep = hex(0x1E8DD3)

/// Rounded glass showing today's level; the ghost level previews a cup.
private struct WaterVessel: View, Animatable {
    var level: Double
    var ghostLevel: Double
    let light: Double
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    nonisolated var animatableData: AnimatablePair<Double, Double> {
        get { AnimatablePair(level, ghostLevel) }
        set {
            level = newValue.first
            ghostLevel = newValue.second
        }
    }

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: reduceMotion)) { timeline in
            Canvas { context, size in
                let time = reduceMotion ? 0 : timeline.date.timeIntervalSinceReferenceDate
                context.scaleBy(x: size.width / 140, y: size.height / 250)
                drawVessel(in: &context, time: time)
            }
        }
    }

    private func drawVessel(in context: inout GraphicsContext, time: Double) {
        let outer = Path { p in
            p.move(to: CGPoint(x: 10, y: 16))
            p.addLine(to: CGPoint(x: 20, y: 198))
            p.addQuadCurve(to: CGPoint(x: 52, y: 230), control: CGPoint(x: 22, y: 230))
            p.addLine(to: CGPoint(x: 88, y: 230))
            p.addQuadCurve(to: CGPoint(x: 120, y: 198), control: CGPoint(x: 118, y: 230))
            p.addLine(to: CGPoint(x: 130, y: 16))
            p.closeSubpath()
        }
        let cavity = Path { p in
            p.move(to: CGPoint(x: 17, y: 22))
            p.addLine(to: CGPoint(x: 26.4, y: 194))
            p.addQuadCurve(to: CGPoint(x: 52, y: 214), control: CGPoint(x: 28, y: 214))
            p.addLine(to: CGPoint(x: 88, y: 214))
            p.addQuadCurve(to: CGPoint(x: 113.6, y: 194), control: CGPoint(x: 112, y: 214))
            p.addLine(to: CGPoint(x: 123, y: 22))
            p.closeSubpath()
        }

        context.fill(Path(ellipseIn: CGRect(x: 24, y: 235, width: 92, height: 10)), with: .color(waterBlue.opacity(0.14)))

        context.fill(
            outer,
            with: .linearGradient(
                Gradient(stops: [
                    .init(color: .white.opacity(0.82 * light), location: 0),
                    .init(color: .white.opacity(0.32 * light), location: 0.3),
                    .init(color: .white.opacity(0.22 * light), location: 0.7),
                    .init(color: .white.opacity(0.70 * light), location: 1)
                ]),
                startPoint: CGPoint(x: 10, y: 0),
                endPoint: CGPoint(x: 130, y: 0)
            )
        )
        context.stroke(outer, with: .color(waterBlue.opacity(0.22)), style: StrokeStyle(lineWidth: 3.2, lineJoin: .round))
        context.stroke(outer, with: .color(.white.opacity(light)), style: StrokeStyle(lineWidth: 1.4, lineJoin: .round))

        var inside = context
        inside.clip(to: cavity)

        let ghostY = 214 - 176 * ghostLevel
        if ghostLevel > level + 0.001 {
            inside.fill(Path(CGRect(x: 0, y: ghostY, width: 140, height: 250 - ghostY)), with: .color(waterBlue.opacity(0.13 + 0.09 * (1 - light))))
        }

        if level > 0.001 {
            let surface = 214 - 176 * level
            let back = wave(base: surface, shift: -(time / 7).truncatingRemainder(dividingBy: 1) * 140)
            let front = wave(base: surface + 3, shift: (time / 5).truncatingRemainder(dividingBy: 1) * 140)
            inside.fill(back, with: .color(hex(0xB7E7FB, light < 1 ? 0.7 : 1)))
            inside.fill(
                front,
                with: .linearGradient(
                    Gradient(stops: [
                        .init(color: waterTop, location: 0),
                        .init(color: waterMid, location: 0.55),
                        .init(color: waterDeep, location: 1)
                    ]),
                    startPoint: CGPoint(x: 0, y: surface),
                    endPoint: CGPoint(x: 0, y: 230)
                )
            )
            inside.fill(
                Path(CGRect(x: 0, y: surface, width: 140, height: 250 - surface)),
                with: .linearGradient(
                    Gradient(stops: [
                        .init(color: .white.opacity(0.28), location: 0),
                        .init(color: .white.opacity(0), location: 0.25),
                        .init(color: hex(0x05375A, 0), location: 0.8),
                        .init(color: hex(0x05375A, 0.16), location: 1)
                    ]),
                    startPoint: CGPoint(x: 17, y: 0),
                    endPoint: CGPoint(x: 123, y: 0)
                )
            )
            drawBubbles(in: &inside, surface: surface + 5, time: time)
        }

        var ticks = Path()
        for (x0, x1, y) in [(104.0, 111.0, 82.0), (106.5, 111.0, 126.0), (109.0, 112.0, 170.0)] {
            ticks.move(to: CGPoint(x: x0, y: y))
            ticks.addLine(to: CGPoint(x: x1, y: y))
        }
        context.stroke(ticks, with: .color(waterBlue.opacity(0.28)), style: StrokeStyle(lineWidth: 1.6, lineCap: .round))

        let rim = Path(ellipseIn: CGRect(x: 10, y: 10.5, width: 120, height: 11))
        context.fill(rim, with: .color(.white.opacity(0.45 * light)))
        context.stroke(rim, with: .color(waterBlue.opacity(0.22)), lineWidth: 3)
        context.stroke(rim, with: .color(.white.opacity(light)), lineWidth: 1.3)

        let round = StrokeStyle(lineWidth: 5, lineCap: .round)
        context.stroke(line(25, 40, 31.5, 180), with: .color(.white.opacity(0.75 * light)), style: round)
        context.stroke(line(35.5, 44, 37, 74), with: .color(.white.opacity(0.55 * light)), style: StrokeStyle(lineWidth: 2.4, lineCap: .round))
        let base = Path { p in
            p.move(to: CGPoint(x: 40, y: 223))
            p.addQuadCurve(to: CGPoint(x: 100, y: 223), control: CGPoint(x: 70, y: 228))
        }
        context.stroke(base, with: .color(.white.opacity(0.6 * light)), style: StrokeStyle(lineWidth: 2, lineCap: .round))
    }

    private func wave(base: Double, shift: Double) -> Path {
        Path { p in
            p.move(to: CGPoint(x: 0, y: 260))
            var x = 0.0
            while x <= 140 {
                p.addLine(to: CGPoint(x: x, y: base + 2.5 * sin((x + shift) / 70 * 2 * .pi)))
                x += 2
            }
            p.addLine(to: CGPoint(x: 140, y: 260))
            p.closeSubpath()
        }
    }

    private func drawBubbles(in context: inout GraphicsContext, surface: Double, time: Double) {
        let bubbles: [(x: Double, y: Double, r: Double, delay: Double)] = [
            (48, 206, 2.2, 0), (76, 208, 1.6, 1.2), (94, 204, 2.6, 2.3), (62, 209, 1.3, 3.4)
        ]
        for bubble in bubbles {
            let phase = ((time + 4.5 - bubble.delay) / 4.5).truncatingRemainder(dividingBy: 1)
            let y = bubble.y - 44 * phase * phase
            guard y - bubble.r > surface else { continue }
            let alpha = phase < 0.15 ? 0.75 * phase / 0.15 : 0.75 * (1 - (phase - 0.15) / 0.85)
            context.fill(
                Path(ellipseIn: CGRect(x: bubble.x - bubble.r, y: y - bubble.r, width: bubble.r * 2, height: bubble.r * 2)),
                with: .color(.white.opacity(alpha))
            )
        }
    }
}

private func line(_ x0: Double, _ y0: Double, _ x1: Double, _ y1: Double) -> Path {
    Path { p in
        p.move(to: CGPoint(x: x0, y: y0))
        p.addLine(to: CGPoint(x: x1, y: y1))
    }
}

/// Small glass or bottle on a cup card, drawn in a 36×36 artwork space.
private struct CupArt: View {
    let kind: CupArtKind
    let light: Double

    var body: some View {
        Canvas { context, size in
            let box = kind.viewBox
            context.scaleBy(x: size.width / box.width, y: size.height / box.height)
            context.translateBy(x: -box.minX, y: -box.minY)
            switch kind {
            case .shortGlass:
                drawGlass(
                    in: &context,
                    outer: [[7, 11], [8.8, 27.5], [9.6, 33, 15, 33], [21, 33], [26.4, 33, 27.2, 27.5], [29, 11]],
                    inner: [[8.5, 13], [10, 27], [10.6, 31, 14.6, 31], [21.4, 31], [25.4, 31, 26, 27], [27.5, 13]],
                    waterFrom: 23,
                    rim: CGRect(x: 7, y: 9, width: 22, height: 4),
                    highlight: line(11, 15, 12, 26)
                )
            case .tallGlass:
                drawGlass(
                    in: &context,
                    outer: [[6.5, 4.5], [9, 28.5], [9.8, 33.5, 15, 33.5], [21, 33.5], [26.2, 33.5, 27, 28.5], [29.5, 4.5]],
                    inner: [[8, 6.5], [10.3, 28], [10.8, 31.6, 14.6, 31.6], [21.4, 31.6], [25.2, 31.6, 25.7, 28], [28, 6.5]],
                    waterFrom: 14,
                    rim: CGRect(x: 6.5, y: 2.5, width: 23, height: 4),
                    highlight: line(10.6, 8.5, 12, 27)
                )
            case .bottle:
                drawBottle(in: &context)
            }
        }
    }

    /// Points are (x, y) for a line or (cx, cy, x, y) for a quadratic curve.
    private func path(_ points: [[Double]]) -> Path {
        Path { p in
            for (index, point) in points.enumerated() {
                if index == 0 {
                    p.move(to: CGPoint(x: point[0], y: point[1]))
                } else if point.count == 4 {
                    p.addQuadCurve(to: CGPoint(x: point[2], y: point[3]), control: CGPoint(x: point[0], y: point[1]))
                } else {
                    p.addLine(to: CGPoint(x: point[0], y: point[1]))
                }
            }
            p.closeSubpath()
        }
    }

    private func drawGlass(
        in context: inout GraphicsContext,
        outer: [[Double]],
        inner: [[Double]],
        waterFrom: Double,
        rim: CGRect,
        highlight: Path
    ) {
        let outerPath = path(outer)
        let innerPath = path(inner)
        context.fill(
            outerPath,
            with: .linearGradient(
                Gradient(stops: [
                    .init(color: .white.opacity(0.95 * light), location: 0),
                    .init(color: .white.opacity(0.55 * light), location: 0.5),
                    .init(color: .white.opacity(0.90 * light), location: 1)
                ]),
                startPoint: CGPoint(x: rim.minX, y: 0),
                endPoint: CGPoint(x: rim.maxX, y: 0)
            )
        )
        context.stroke(outerPath, with: .color(waterBlue.opacity(0.35)), style: StrokeStyle(lineWidth: 1.2, lineJoin: .round))
        var water = context
        water.clip(to: innerPath)
        water.fill(
            Path(CGRect(x: 0, y: waterFrom, width: 36, height: 36 - waterFrom)),
            with: .linearGradient(
                Gradient(colors: [waterTop, waterDeep]),
                startPoint: CGPoint(x: 0, y: waterFrom),
                endPoint: CGPoint(x: 0, y: 34)
            )
        )
        let rimPath = Path(ellipseIn: rim)
        context.fill(rimPath, with: .color(.white.opacity(light)))
        context.stroke(rimPath, with: .color(waterBlue.opacity(0.3)), lineWidth: 1)
        context.stroke(highlight, with: .color(.white.opacity(0.9 * light)), style: StrokeStyle(lineWidth: 1.8, lineCap: .round))
    }


    private func drawBottle(in context: inout GraphicsContext) {
        context.fill(
            Path(roundedRect: CGRect(x: 12, y: 1.5, width: 12, height: 6), cornerRadius: 3),
            with: .color(hex(0x1679B8))
        )
        let body = Path(roundedRect: CGRect(x: 9.5, y: 6, width: 17, height: 28.5), cornerRadius: 7, style: .continuous)
        context.fill(
            body,
            with: .linearGradient(
                Gradient(stops: [
                    .init(color: hex(0x5BBCEE), location: 0),
                    .init(color: hex(0x2496D6), location: 0.55),
                    .init(color: hex(0x1679B8), location: 1)
                ]),
                startPoint: CGPoint(x: 9.5, y: 0),
                endPoint: CGPoint(x: 26.5, y: 0)
            )
        )
        var band = context
        band.clip(to: body)
        band.fill(Path(CGRect(x: 9.5, y: 12, width: 17, height: 2)), with: .color(.white.opacity(0.35)))
        context.stroke(line(13.5, 17, 13.5, 29), with: .color(.white.opacity(0.6)), style: StrokeStyle(lineWidth: 2, lineCap: .round))
    }
}
