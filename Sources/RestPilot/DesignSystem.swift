import AppKit
import SwiftUI

extension Color {
    /// A colour that follows the light or dark appearance it is drawn in.
    init(light: NSColor, dark: NSColor) {
        self.init(nsColor: NSColor(name: nil) { appearance in
            appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light
        })
    }
}

private func rgb(_ hex: UInt32, alpha: CGFloat = 1) -> NSColor {
    NSColor(
        srgbRed: CGFloat((hex >> 16) & 0xFF) / 255,
        green: CGFloat((hex >> 8) & 0xFF) / 255,
        blue: CGFloat(hex & 0xFF) / 255,
        alpha: alpha
    )
}

/// Refined warm-paper palette with semantic accents for eye, stand and hydration.
enum RestPilotTheme {
    /// Main window and popover canvas.
    static let canvasNSColor = NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? rgb(0x191817) : rgb(0xF7F4EE)
    }
    static let canvas = Color(nsColor: canvasNSColor)
    /// Slightly grounded rail surface for the settings sidebar.
    static let sidebar = Color(light: rgb(0xEFECE4), dark: rgb(0x141312))
    /// Raised surfaces: cards, pills, selected controls.
    static let card = Color(light: rgb(0xFFFFFF), dark: rgb(0x252422))
    static let cardElevated = Color(light: rgb(0xFFFFFF), dark: rgb(0x2E2C2A))
    static let ink = Color(light: rgb(0x22201D), dark: rgb(0xF2EFE9))
    static let inkSecondary = Color(light: rgb(0x22201D, alpha: 0.60), dark: rgb(0xF2EFE9, alpha: 0.64))
    static let inkTertiary = Color(light: rgb(0x22201D, alpha: 0.38), dark: rgb(0xF2EFE9, alpha: 0.42))
    static let hairline = Color(light: rgb(0x22201D, alpha: 0.08), dark: rgb(0xFFFFFF, alpha: 0.09))
    /// Quiet fill for chips, tracks, segmented rails and pressed states.
    static let fill = Color(light: rgb(0x22201D, alpha: 0.055), dark: rgb(0xFFFFFF, alpha: 0.075))
    static let fillStrong = Color(light: rgb(0x22201D, alpha: 0.09), dark: rgb(0xFFFFFF, alpha: 0.12))
    static let cardShadow = Color(light: rgb(0x473824, alpha: 0.065), dark: rgb(0x000000, alpha: 0.34))

    /// Primary rest accent (warm terracotta).
    static let active = Color(light: rgb(0xDF6A34), dark: rgb(0xF28B57))
    static let activeSurface = Color(light: rgb(0xDF6A34, alpha: 0.12), dark: rgb(0xF28B57, alpha: 0.18))

    /// Stand break accent (calm sage).
    static let stand = Color(light: rgb(0x2E8B63), dark: rgb(0x58C493))
    static let standSurface = Color(light: rgb(0x2E8B63, alpha: 0.12), dark: rgb(0x58C493, alpha: 0.18))

    /// Hydration accent (fresh cerulean).
    static let water = Color(light: rgb(0x0E86C7), dark: rgb(0x48B6F2))
    static let waterSurface = Color(light: rgb(0x0E86C7, alpha: 0.12), dark: rgb(0x48B6F2, alpha: 0.18))

    /// Destructive actions such as removing an image.
    static let danger = Color(light: rgb(0xC0392B), dark: rgb(0xF0887A))
    static let warning = Color(light: rgb(0xB7791F), dark: rgb(0xE0B15A))
    static let warningSurface = Color(light: rgb(0xB7791F, alpha: 0.12), dark: rgb(0xE0B15A, alpha: 0.16))

    /// Fixed tones for the always-light full-screen overlay.
    static let overlayInk = Color(nsColor: rgb(0x24221F))
    static let overlayAccent = Color(nsColor: rgb(0xDF6A34))
    static let overlayWaterAccent = Color(nsColor: rgb(0x0E86C7))
}

enum MenuPopoverMetrics {
    static let width: CGFloat = 316
    static let height: CGFloat = 422
}

/// Elevated rounded surface that groups related rows on the canvas.
struct SoftCard<Content: View>: View {
    var padding: CGFloat = 0
    var cornerRadius: CGFloat = 15
    @ViewBuilder let content: Content

    var body: some View {
        content
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(SoftSurface(cornerRadius: cornerRadius))
    }
}

/// Card fill with crisp hairline border and layered subtle shadow.
struct SoftSurface: View {
    var cornerRadius: CGFloat = 15
    var shadowRadius: CGFloat = 10
    var fill: Color = RestPilotTheme.card
    var stroke: Color = RestPilotTheme.hairline
    var strokeWidth: CGFloat = 1

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        shape
            .fill(fill)
            .shadow(color: RestPilotTheme.cardShadow, radius: shadowRadius, y: shadowRadius * 0.35)
            .overlay(shape.stroke(stroke, lineWidth: strokeWidth))
    }
}

/// Tinted rounded-square icon badge for cards, plans and popover rows.
struct IconBadge: View {
    let systemImage: String
    let tint: Color
    let surface: Color
    var size: CGFloat = 28
    var iconSize: CGFloat = 13

    var body: some View {
        Image(systemName: systemImage)
            .font(.system(size: iconSize, weight: .semibold))
            .foregroundStyle(tint)
            .frame(width: size, height: size)
            .background(surface, in: RoundedRectangle(cornerRadius: size * 0.30, style: .continuous))
    }
}

/// Compact capsule status indicator with dot and label.
struct StatusPill: View {
    let title: String
    let tint: Color
    var surface: Color? = nil

    var body: some View {
        HStack(spacing: 5.5) {
            Circle()
                .fill(tint)
                .frame(width: 6, height: 6)
            Text(title)
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(tint)
        }
        .padding(.horizontal, 9)
        .frame(height: 22)
        .background(surface ?? tint.opacity(0.12), in: Capsule())
    }
}

/// Smooth hydration volume progress bar (e.g. 750 / 2000 ml).
struct HydrationProgressTrack: View {
    let current: Int
    let goal: Int
    var tint: Color = RestPilotTheme.water
    var track: Color = RestPilotTheme.fill
    var height: CGFloat = 6

    var body: some View {
        let ratio = goal > 0 ? min(1, max(0, Double(current) / Double(goal))) : 0
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Capsule().fill(track)
                if ratio > 0 {
                    Capsule()
                        .fill(
                            LinearGradient(
                                colors: [tint.opacity(0.84), tint],
                                startPoint: .leading,
                                endPoint: .trailing
                            )
                        )
                        .frame(width: max(height, proxy.size.width * ratio))
                }
            }
        }
        .frame(height: height)
        .animation(.easeOut(duration: 0.25), value: current)
    }
}

/// Minimalist tapered water glass icon with proportional liquid fill level.
struct WaterCupGlyph: View {
    /// Fill fraction from 0.15 to 1.0 representing cup volume.
    let fillFraction: Double
    let tint: Color
    var stroke: Color = RestPilotTheme.inkTertiary
    var width: CGFloat = 15
    var height: CGFloat = 18

    var body: some View {
        ZStack(alignment: .bottom) {
            CupShape()
                .fill(tint.opacity(0.10))
            CupShape()
                .fill(tint.opacity(0.78))
                .mask(alignment: .bottom) {
                    Rectangle()
                        .frame(height: height * min(0.92, max(0.18, fillFraction)))
                }
            CupShape()
                .stroke(stroke, style: StrokeStyle(lineWidth: 1.35, lineJoin: .round))
        }
        .frame(width: width, height: height)
    }
}

private struct CupShape: Shape {
    func path(in rect: CGRect) -> Path {
        let inset = rect.width * 0.14
        let r: CGFloat = 2.2
        var path = Path()
        path.move(to: CGPoint(x: rect.minX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX - inset, y: rect.maxY - r))
        path.addQuadCurve(
            to: CGPoint(x: rect.maxX - inset - r, y: rect.maxY),
            control: CGPoint(x: rect.maxX - inset, y: rect.maxY)
        )
        path.addLine(to: CGPoint(x: rect.minX + inset + r, y: rect.maxY))
        path.addQuadCurve(
            to: CGPoint(x: rect.minX + inset, y: rect.maxY - r),
            control: CGPoint(x: rect.minX + inset, y: rect.maxY)
        )
        path.closeSubpath()
        return path
    }
}

/// Modern rounded pill segmented control replacing legacy AppKit segmented chrome.
struct SoftSegmentedControl<Option: Hashable & Identifiable>: View {
    let options: [Option]
    @Binding var selection: Option
    let label: (Option) -> String
    var icon: ((Option) -> String?)? = nil
    var activeTint: ((Option) -> Color)? = nil

    var body: some View {
        HStack(spacing: 3) {
            ForEach(options) { option in
                let isSelected = option == selection
                let tint = activeTint?(option) ?? RestPilotTheme.active
                Button {
                    withAnimation(.easeOut(duration: 0.16)) {
                        selection = option
                    }
                } label: {
                    HStack(spacing: 5) {
                        if let symbol = icon?(option) {
                            Image(systemName: symbol)
                                .font(.system(size: 11.5, weight: .semibold))
                                .foregroundStyle(isSelected ? tint : RestPilotTheme.inkSecondary)
                        }
                        Text(label(option))
                            .font(.system(size: 12.5, weight: isSelected ? .semibold : .regular))
                            .foregroundStyle(isSelected ? RestPilotTheme.ink : RestPilotTheme.inkSecondary)
                            .lineLimit(1)
                    }
                    .padding(.horizontal, 12)
                    .frame(height: 28)
                    .frame(maxWidth: .infinity)
                    .background {
                        if isSelected {
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .fill(RestPilotTheme.cardElevated)
                                .shadow(color: RestPilotTheme.cardShadow, radius: 4, y: 1.5)
                                .overlay(
                                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                                        .stroke(RestPilotTheme.hairline, lineWidth: 1)
                                )
                        }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(isSelected ? .isSelected : [])
            }
        }
        .padding(3)
        .background(RestPilotTheme.fill, in: RoundedRectangle(cornerRadius: 10.5, style: .continuous))
    }
}

/// Tactile stepper + editable numeric field in a unified pill.
struct StepperNumberField: View {
    let title: String
    @Binding var value: Int
    let range: ClosedRange<Int>
    let unit: String
    var step: Int = 1

    var body: some View {
        HStack(spacing: 8) {
            HStack(spacing: 0) {
                stepButton("minus", enabled: value > range.lowerBound) {
                    value = max(range.lowerBound, value - step)
                }
                Rectangle()
                    .fill(RestPilotTheme.hairline)
                    .frame(width: 1, height: 14)
                TextField("", value: $value, format: .number)
                    .textFieldStyle(.plain)
                    .multilineTextAlignment(.center)
                    .font(.system(size: 13, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(RestPilotTheme.ink)
                    .frame(width: 50, height: 28)
                    .onChange(of: value) { value = min(range.upperBound, max(range.lowerBound, $0)) }
                    .accessibilityLabel(title)
                Rectangle()
                    .fill(RestPilotTheme.hairline)
                    .frame(width: 1, height: 14)
                stepButton("plus", enabled: value < range.upperBound) {
                    value = min(range.upperBound, value + step)
                }
            }
            .background(RestPilotTheme.fill, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .stroke(RestPilotTheme.hairline, lineWidth: 1)
            )

            Text(unit)
                .font(.system(size: 12.5))
                .foregroundStyle(RestPilotTheme.inkSecondary)
                .frame(width: 28, alignment: .leading)
        }
    }

    private func stepButton(_ symbol: String, enabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(enabled ? RestPilotTheme.inkSecondary : RestPilotTheme.inkTertiary.opacity(0.45))
                .frame(width: 26, height: 28)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
    }
}

/// Thin countdown ring. `progress` is the share still remaining.
struct ProgressRing: View {
    let progress: Double
    var lineWidth: CGFloat = 3
    var tint: Color = RestPilotTheme.active
    var track: Color = RestPilotTheme.fill

    var body: some View {
        ZStack {
            Circle().stroke(track, lineWidth: lineWidth)
            Circle()
                .trim(from: 0, to: min(1, max(0, progress)))
                .stroke(tint, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                .rotationEffect(.degrees(-90))
        }
        .padding(lineWidth / 2)
    }
}

/// Pressed feedback shared by the custom soft buttons.
struct SoftPressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .opacity(configuration.isPressed ? 0.68 : 1)
            .scaleEffect(configuration.isPressed ? 0.975 : 1)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

/// Switch drawn in the theme's own colours, so it reads the same whether or
/// not the window is active.
struct SoftSwitchStyle: ToggleStyle {
    var onColor: Color = RestPilotTheme.active

    func makeBody(configuration: Configuration) -> some View {
        Button {
            configuration.isOn.toggle()
        } label: {
            Capsule()
                .fill(configuration.isOn ? onColor : RestPilotTheme.inkTertiary.opacity(0.42))
                .frame(width: 36, height: 21)
                .overlay(alignment: configuration.isOn ? .trailing : .leading) {
                    Circle()
                        .fill(Color.white)
                        .shadow(color: .black.opacity(0.16), radius: 1.5, y: 1)
                        .padding(2)
                }
                .animation(.easeOut(duration: 0.16), value: configuration.isOn)
                .padding(.vertical, 6)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityRepresentation {
            Toggle(isOn: configuration.$isOn) { configuration.label }
        }
    }
}

/// Section of the settings window: a small heading over a white card.
struct SettingsGroup<Content: View>: View {
    let title: String
    var footer: String? = nil
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(RestPilotTheme.inkSecondary)
                .padding(.horizontal, 4)
            SoftCard {
                VStack(alignment: .leading, spacing: 0) { content }
            }
            if let footer {
                Text(footer)
                    .font(.system(size: 11.5))
                    .foregroundStyle(RestPilotTheme.inkTertiary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 4)
                    .padding(.top, 2)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// One row inside a `SettingsGroup` card: optional icon badge, title, detail, control.
struct SettingsRow<Accessory: View>: View {
    let title: String
    var detail: String? = nil
    var icon: (symbol: String, tint: Color, surface: Color)? = nil
    @ViewBuilder let accessory: Accessory

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            if let icon {
                IconBadge(systemImage: icon.symbol, tint: icon.tint, surface: icon.surface)
            }
            VStack(alignment: .leading, spacing: 2.5) {
                Text(title)
                    .font(.system(size: 13.5, weight: .medium))
                    .foregroundStyle(RestPilotTheme.ink)
                if let detail {
                    Text(detail)
                        .font(.system(size: 11.5))
                        .foregroundStyle(RestPilotTheme.inkSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 12)
            accessory
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .frame(minHeight: 48)
    }
}

/// Inset hairline between rows of a card.
struct RowDivider: View {
    var body: some View {
        Rectangle()
            .fill(RestPilotTheme.hairline)
            .frame(height: 1)
            .padding(.leading, 16)
    }
}
