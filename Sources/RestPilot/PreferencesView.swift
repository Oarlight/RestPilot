import AppKit
import ServiceManagement
import SwiftUI
import UniformTypeIdentifiers

/// Sizes shared by the settings window and its content. Every page has to
/// fit `minWidth`; the window must never be narrower than its content.
enum SettingsWindowMetrics {
    static let minWidth: CGFloat = 760
    static let minHeight: CGFloat = 520
    static let defaultSize = CGSize(width: 820, height: 590)
    static let maxSize = CGSize(width: 960, height: 760)
    static let sidebarWidth: CGFloat = 180
    static let pageMaxWidth: CGFloat = 720
}

enum SettingsSection: String, CaseIterable, Identifiable {
    case general = "通用"
    case plans = "休息计划"
    case content = "提示内容"
    case appearance = "显示与声音"

    var id: String { rawValue }
    var icon: String {
        switch self {
        case .general: return "gearshape"
        case .plans: return "timer"
        case .content: return "text.badge.plus"
        case .appearance: return "paintbrush"
        }
    }
}

struct PreferencesView: View {
    @State private var settings: AppSettings
    @State private var selection: SettingsSection?
    @State private var contentTarget: ReminderTarget = .break(.eye)
    @State private var selectedContentID: UUID?
    @State private var draggedContentID: UUID?
    @State private var launchError: String?
    let onSave: (AppSettings) -> Void
    let onPreview: (ReminderTarget, AppSettings) -> Void

    init(
        settings: AppSettings,
        initialSelection: SettingsSection = .general,
        onSave: @escaping (AppSettings) -> Void,
        onPreview: @escaping (ReminderTarget, AppSettings) -> Void
    ) {
        _settings = State(initialValue: settings)
        _selection = State(initialValue: initialSelection)
        self.onSave = onSave
        self.onPreview = onPreview
    }

    var body: some View {
        HStack(spacing: 0) {
            sidebar
            Rectangle()
                .fill(RestPilotTheme.hairline)
                .frame(width: 1)
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    pageHeader
                    pageContent
                }
                .padding(.horizontal, 28)
                .padding(.top, 14)
                .padding(.bottom, 32)
                .frame(maxWidth: SettingsWindowMetrics.pageMaxWidth, alignment: .topLeading)
                .frame(maxWidth: .infinity, alignment: .top)
            }
            // A permanent scroll bar would take 15pt from pages that scroll
            // and none from pages that do not, so cards would change width
            // from tab to tab.
            .scrollIndicators(.never)
            .layoutPriority(1)
        }
        .frame(minWidth: SettingsWindowMetrics.minWidth, minHeight: SettingsWindowMetrics.minHeight)
        .background(RestPilotTheme.canvas)
        .toggleStyle(SoftSwitchStyle())
        .controlSize(.small)
        .tint(RestPilotTheme.active)
        .onChange(of: settings) { onSave($0) }
        .alert("无法修改开机启动", isPresented: Binding(get: { launchError != nil }, set: { if !$0 { launchError = nil } })) {
            Button("好") { launchError = nil }
        } message: { Text(launchError ?? "") }
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 9) {
                appLogoView
                Text("RestPilot")
                    .font(.system(size: 14.5, weight: .semibold))
                    .foregroundStyle(RestPilotTheme.ink)
                    .lineLimit(1)
            }
            .padding(.horizontal, 10)
            .padding(.top, 6)
            .padding(.bottom, 12)

            ForEach(SettingsSection.allCases) { section in
                sidebarRow(section)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 12)
        .padding(.top, 8)
        .frame(width: SettingsWindowMetrics.sidebarWidth)
        .frame(maxHeight: .infinity)
        .background(RestPilotTheme.sidebar)
    }

    @ViewBuilder private var appLogoView: some View {
        if let icon = Self.brandAppIcon {
            Image(nsImage: icon)
                .resizable()
                .interpolation(.high)
                .scaledToFit()
                .frame(width: 28, height: 28)
        } else {
            IconBadge(
                systemImage: "bird.fill",
                tint: RestPilotTheme.active,
                surface: RestPilotTheme.activeSurface,
                size: 28,
                iconSize: 13
            )
        }
    }

    private static let brandAppIcon: NSImage? = {
        if let url = Bundle.main.url(forResource: "AppIcon", withExtension: "icns"),
           let image = NSImage(contentsOf: url) {
            return image
        }
        if let image = NSApp?.applicationIconImage, Bundle.main.bundleURL.pathExtension == "app" {
            return image
        }
        return nil
    }()

    private func sidebarRow(_ section: SettingsSection) -> some View {
        let selected = (selection ?? .general) == section
        return Button {
            selection = section
        } label: {
            HStack(spacing: 9) {
                Image(systemName: section.icon)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(selected ? RestPilotTheme.active : RestPilotTheme.inkSecondary)
                    .frame(width: 18)
                Text(section.rawValue)
                    .font(.system(size: 13, weight: selected ? .semibold : .regular))
                    .foregroundStyle(selected ? RestPilotTheme.ink : RestPilotTheme.inkSecondary)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 10)
            .frame(height: 35)
            .background(
                SoftSurface(
                    cornerRadius: 10,
                    shadowRadius: selected ? 6 : 0,
                    fill: selected ? RestPilotTheme.cardElevated : .clear,
                    stroke: selected ? RestPilotTheme.hairline : .clear
                )
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private var pageHeader: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(selection?.rawValue ?? "设置")
                .font(.system(size: 22, weight: .semibold))
                .foregroundStyle(RestPilotTheme.ink)
            Text(pageSubtitle)
                .font(.system(size: 12.5))
                .foregroundStyle(RestPilotTheme.inkSecondary)
        }
        .padding(.horizontal, 4)
    }

    @ViewBuilder private var pageContent: some View {
        switch selection ?? .general {
        case .general: generalPage
        case .plans: plansPage
        case .content: contentPage
        case .appearance: appearancePage
        }
    }

    private var pageSubtitle: String {
        switch selection ?? .general {
        case .general: return "控制 RestPilot 如何随系统运行，以及什么时候暂停计时。"
        case .plans: return "组合护眼、站立与喝水提醒，建立顺手不打断的工作节奏。"
        case .content: return "管理休息与喝水时展示的文字和图片，并随时预览效果。"
        case .appearance: return "调整休息画面、显示器、声音与菜单栏表现。"
        }
    }

    private var generalPage: some View {
        VStack(spacing: 22) {
            SettingsGroup(title: "启动") {
                SettingsRow(
                    title: "开机自动启动",
                    detail: "登录 Mac 后自动开始运行",
                    icon: ("power", RestPilotTheme.active, RestPilotTheme.activeSurface)
                ) {
                    Toggle("", isOn: $settings.launchAtLogin).labelsHidden()
                        .onChange(of: settings.launchAtLogin) { updateLaunchAtLogin($0) }
                }
            }
            SettingsGroup(title: "智能暂停") {
                SettingsRow(
                    title: "锁屏或睡眠时暂停",
                    detail: "工作中离开超过 5 分钟回来会重新计时；休息中锁屏继续走完",
                    icon: ("lock.fill", RestPilotTheme.stand, RestPilotTheme.standSurface)
                ) {
                    Toggle("", isOn: $settings.pauseWhenLocked).labelsHidden()
                }
                RowDivider()
                SettingsRow(
                    title: "长时间无操作时暂停",
                    detail: "避免离开电脑时仍累计工作与喝水间隔",
                    icon: ("moon.zzz.fill", RestPilotTheme.water, RestPilotTheme.waterSurface)
                ) {
                    Toggle("", isOn: $settings.pauseWhenIdle).labelsHidden()
                }
                if settings.pauseWhenIdle {
                    RowDivider()
                    SettingsRow(title: "无操作多久算离开") {
                        Picker("无操作阈值", selection: $settings.idleMinutes) {
                            ForEach([1, 3, 5, 10, 15, 30, 60], id: \.self) { Text("\($0) 分钟").tag($0) }
                        }
                        .labelsHidden()
                        .controlSize(.regular)
                        .frame(width: 105)
                    }
                }
            }
        }
    }

    private var plansPage: some View {
        VStack(spacing: 22) {
            planGroup(kind: .eye, enabled: $settings.eyeEnabled)
            planGroup(kind: .stand, enabled: $settings.standEnabled)
            waterPlanGroup
            SettingsGroup(title: "休息前预告") {
                SettingsRow(
                    title: "全屏前 15 秒顶部轻预告",
                    detail: "提前在屏幕顶部轻提示，不抢键盘焦点，可直接延后或跳过",
                    icon: ("bell.badge", RestPilotTheme.active, RestPilotTheme.activeSurface)
                ) {
                    Toggle("", isOn: $settings.showPreBreakNotice).labelsHidden()
                }
            }
            SettingsGroup(
                title: "休息欠账",
                footer: "仅针对眼睛与站立休息：完成或部分完成的休息按实际时长抵扣；离开电脑 30 分钟以上（如午休）自动清零旧欠账，隔天也会清零。"
            ) {
                SettingsRow(
                    title: "记录当天欠下的休息",
                    detail: "忙时跳过的时长会累计，不忙时下一次休息适度延长补足，随时可延后或跳过",
                    icon: ("clock.arrow.circlepath", RestPilotTheme.warning, RestPilotTheme.warningSurface)
                ) {
                    Toggle("", isOn: $settings.strengthenSkipReminders).labelsHidden()
                }
            }
            if !settings.hasAnyPlan {
                Label("至少启用一种休息或喝水计划，否则当前工作周期结束后会自动停止。", systemImage: "exclamationmark.triangle")
                    .font(.system(size: 12))
                    .foregroundStyle(RestPilotTheme.warning)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 11)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(
                        RestPilotTheme.warningSurface,
                        in: RoundedRectangle(cornerRadius: 12, style: .continuous)
                    )
            }
        }
    }

    private func planGroup(kind: BreakKind, enabled: Binding<Bool>) -> some View {
        let icon: (String, Color, Color) = kind == .eye
            ? ("eye", RestPilotTheme.active, RestPilotTheme.activeSurface)
            : ("figure.walk", RestPilotTheme.stand, RestPilotTheme.standSurface)

        return SettingsGroup(
            title: kind.displayName,
            footer: kind == .stand && enabled.wrappedValue
                ? "例如设为 2：眼睛休息、工作、眼睛休息、工作，然后站立休息。"
                : nil
        ) {
            SettingsRow(
                title: kind == .eye ? "提醒我看看远处" : "提醒我站起来活动",
                detail: kind == .eye ? "短暂离开屏幕，缓解眼部疲劳" : "定期起身，活动一下身体",
                icon: icon
            ) {
                Toggle("", isOn: enabled)
                    .labelsHidden()
                    .toggleStyle(SoftSwitchStyle(onColor: icon.1))
            }
            if enabled.wrappedValue {
                RowDivider()
                if kind == .eye {
                    numberRow("每专注多久休息一次", value: $settings.workMinutes, range: 1...180, unit: "分钟")
                    RowDivider()
                    numberRow("每次休息多久", value: $settings.eyeBreakSeconds, range: 5...600, unit: "秒", step: 5)
                } else {
                    numberRow("每几次眼睛休息后站立", value: $settings.standAfterEyeBreaks, range: 1...12, unit: "次")
                    RowDivider()
                    numberRow("每次休息多久", value: $settings.standBreakMinutes, range: 1...30, unit: "分钟")
                }
                RowDivider()
                SettingsRow(title: "看看效果") {
                    softButton("预览") { onPreview(.break(kind), settings) }
                }
            }
        }
    }

    private var waterPlanGroup: some View {
        let water = $settings.waterReminder
        let presets = settings.waterReminder.presets
        let maxAmount = Double(presets.map(\.amount).max() ?? 500)
        let defaultID = settings.waterReminder.defaultPreset.id

        return SettingsGroup(
            title: "喝水提醒",
            footer: water.wrappedValue.enabled
                ? "独立全屏提醒，自动与护眼/站立错峰避免连弹；点击水杯或按回车一步记账，不会倒计时自动记账。"
                : nil
        ) {
            SettingsRow(
                title: "定时提醒喝水",
                detail: "独立间隔计时，独立全屏提醒并按水杯记录饮水量",
                icon: ("drop.fill", RestPilotTheme.water, RestPilotTheme.waterSurface)
            ) {
                Toggle("", isOn: water.enabled)
                    .labelsHidden()
                    .toggleStyle(SoftSwitchStyle(onColor: RestPilotTheme.water))
            }
            if water.wrappedValue.enabled {
                RowDivider()
                numberRow("每隔多久提醒喝水", value: water.intervalMinutes, range: 10...180, unit: "分钟", step: 5)
                RowDivider()
                numberRow("每日饮水目标", value: water.dailyGoal, range: 500...5000, unit: "ml", step: 100)
                RowDivider()
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("我的水杯")
                                .font(.system(size: 13.5, weight: .medium))
                                .foregroundStyle(RestPilotTheme.ink)
                            Text("配置常用的水杯名称与容量，菜单栏也可点击 + 临时输入任意毫升")
                                .font(.system(size: 11.5))
                                .foregroundStyle(RestPilotTheme.inkSecondary)
                        }
                        Spacer(minLength: 8)
                        softButton("添加水杯") { addWaterCup() }
                    }

                    VStack(spacing: 8) {
                        ForEach(Array(presets.enumerated()), id: \.element.id) { index, preset in
                            let isDefault = preset.id == defaultID
                            let fillRatio = Double(preset.amount) / max(1, maxAmount)
                            HStack(spacing: 10) {
                                WaterCupGlyph(
                                    fillFraction: fillRatio,
                                    tint: RestPilotTheme.water,
                                    stroke: isDefault ? RestPilotTheme.water : RestPilotTheme.inkTertiary,
                                    width: 14,
                                    height: 17
                                )
                                TextField("水杯名称", text: waterCupNameBinding(index: index))
                                    .textFieldStyle(.plain)
                                    .font(.system(size: 13, weight: .medium))
                                    .foregroundStyle(RestPilotTheme.ink)
                                    .padding(.horizontal, 9)
                                    .frame(width: 96, height: 28)
                                    .background(RestPilotTheme.fill, in: RoundedRectangle(cornerRadius: 8, style: .continuous))

                                Spacer(minLength: 6)

                                StepperNumberField(
                                    title: "\(preset.name)容量",
                                    value: waterCupAmountBinding(index: index),
                                    range: 50...2000,
                                    unit: "ml",
                                    step: 50
                                )

                                Button {
                                    settings.waterReminder.defaultPresetID = preset.id
                                } label: {
                                    Text(isDefault ? "默认" : "设为默认")
                                        .font(.system(size: 11, weight: isDefault ? .semibold : .medium))
                                        .foregroundStyle(isDefault ? RestPilotTheme.water : RestPilotTheme.inkSecondary)
                                        .frame(width: 62, height: 26)
                                        .background(
                                            isDefault ? RestPilotTheme.waterSurface : RestPilotTheme.fill,
                                            in: Capsule()
                                        )
                                        .contentShape(Capsule())
                                }
                                .buttonStyle(SoftPressStyle())

                                Button {
                                    removeWaterCup(at: index)
                                } label: {
                                    Image(systemName: "trash")
                                        .font(.system(size: 11.5, weight: .medium))
                                        .foregroundStyle(presets.count > 1 ? RestPilotTheme.inkSecondary : RestPilotTheme.inkTertiary.opacity(0.35))
                                        .frame(width: 26, height: 26)
                                        .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .disabled(presets.count <= 1)
                                .help("删除水杯")
                                .accessibilityLabel("删除水杯")
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 7)
                            .background(
                                RestPilotTheme.canvas.opacity(0.65),
                                in: RoundedRectangle(cornerRadius: 11, style: .continuous)
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 11, style: .continuous)
                                    .stroke(isDefault ? RestPilotTheme.water.opacity(0.28) : RestPilotTheme.hairline, lineWidth: 1)
                            )
                        }
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 13)
                RowDivider()
                SettingsRow(title: "看看效果") {
                    softButton("预览") { onPreview(.habit(BuiltInHabitID.water), settings) }
                }
            }
        }
    }

    private func waterCupNameBinding(index: Int) -> Binding<String> {
        Binding(
            get: {
                let list = settings.waterReminder.presets
                return list.indices.contains(index) ? list[index].name : ""
            },
            set: { newValue in
                guard settings.waterReminder.presets.indices.contains(index) else { return }
                settings.waterReminder.presets[index].name = newValue
            }
        )
    }

    private func waterCupAmountBinding(index: Int) -> Binding<Int> {
        Binding(
            get: {
                let list = settings.waterReminder.presets
                return list.indices.contains(index) ? list[index].amount : 250
            },
            set: { newValue in
                guard settings.waterReminder.presets.indices.contains(index) else { return }
                settings.waterReminder.presets[index].amount = newValue
            }
        )
    }

    private func addWaterCup() {
        let nextIndex = settings.waterReminder.presets.count + 1
        let cup = HabitMeasurePreset(name: "水杯 \(nextIndex)", amount: 300)
        settings.waterReminder.presets.append(cup)
    }

    private func removeWaterCup(at index: Int) {
        guard settings.waterReminder.presets.count > 1,
              settings.waterReminder.presets.indices.contains(index) else { return }
        let removed = settings.waterReminder.presets.remove(at: index)
        if settings.waterReminder.defaultPresetID == removed.id {
            settings.waterReminder.defaultPresetID = settings.waterReminder.presets.first?.id
        }
    }

    private func numberRow(_ title: String, value: Binding<Int>, range: ClosedRange<Int>, unit: String, step: Int = 1) -> some View {
        SettingsRow(title: title) {
            StepperNumberField(title: title, value: value, range: range, unit: unit, step: step)
        }
    }

    /// Quiet pill button used for secondary actions inside cards.
    private func softButton(_ title: String, role: ButtonRole? = nil, action: @escaping () -> Void) -> some View {
        Button(role: role, action: action) {
            Text(title)
                .font(.system(size: 12.5, weight: .medium))
                .foregroundStyle(role == .destructive ? RestPilotTheme.danger : RestPilotTheme.ink)
                .padding(.horizontal, 13)
                .frame(height: 28)
                .background(RestPilotTheme.fill, in: Capsule())
                .contentShape(Capsule())
        }
        .buttonStyle(SoftPressStyle())
    }

    private var availableContentTargets: [ReminderTarget] {
        [.break(.eye), .break(.stand)] + settings.habitReminders.map { .habit($0.id) }
    }

    private var contentPage: some View {
        VStack(alignment: .leading, spacing: 16) {
            SoftSegmentedControl(
                options: availableContentTargets,
                selection: $contentTarget,
                label: { targetTitle($0) },
                icon: { targetIcon($0) },
                activeTint: { targetTint($0) }
            )
            .frame(maxWidth: 360)

            HStack(alignment: .top, spacing: 18) {
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Text("内容库")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(RestPilotTheme.inkSecondary)
                        Spacer()
                        Button { addContent() } label: {
                            Image(systemName: "plus")
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(RestPilotTheme.ink)
                                .frame(width: 28, height: 28)
                                .background(RestPilotTheme.fill, in: Circle())
                                .contentShape(Circle())
                        }
                        .buttonStyle(SoftPressStyle())
                        .help("添加内容")
                        .accessibilityLabel("添加内容")
                    }
                    .padding(.horizontal, 4)
                    contentCards
                    Text("拖动卡片排序，休息时会按当前顺序依次轮播；图片也可以直接拖到卡片中。")
                        .font(.system(size: 11.5))
                        .foregroundStyle(RestPilotTheme.inkTertiary)
                        .padding(.horizontal, 4)
                    HStack {
                        softButton("恢复默认") { restoreDefaultContents() }
                        Spacer()
                    }
                }
                .frame(minWidth: 240, maxWidth: 330)

                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Text("实时预览")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(RestPilotTheme.inkSecondary)
                        Spacer()
                        softButton("全屏预览") { onPreview(contentTarget, settings) }
                    }
                    .padding(.horizontal, 4)
                    InlineBreakPreview(target: contentTarget, content: selectedContent, settings: settings)
                }
                .frame(minWidth: 210, maxWidth: .infinity)
            }
        }
        .onChange(of: contentTarget) { _ in selectedContentID = nil }
    }

    private var activeContentsBinding: Binding<[BreakContent]> {
        switch contentTarget {
        case .break(.eye):
            return $settings.eyeContents
        case .break(.stand):
            return $settings.standContents
        case .habit(let id):
            return Binding(
                get: { settings.habitConfig(id: id)?.contents ?? [] },
                set: { updated in
                    var list = settings.habitReminders
                    if let index = list.firstIndex(where: { $0.id == id }) {
                        list[index].contents = updated
                        settings.habitReminders = list
                    }
                }
            )
        }
    }

    @ViewBuilder private var contentCards: some View {
        let binding = activeContentsBinding
        if binding.wrappedValue.isEmpty {
            SoftCard {
                VStack(spacing: 8) {
                    Image(systemName: "text.bubble")
                        .font(.system(size: 26))
                        .foregroundStyle(RestPilotTheme.inkTertiary)
                    Text("还没有提示内容")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(RestPilotTheme.ink)
                    Text("添加一条文字或图片提示。")
                        .font(.system(size: 11.5))
                        .foregroundStyle(RestPilotTheme.inkSecondary)
                }
                .frame(maxWidth: .infinity, minHeight: 160)
            }
        } else {
            VStack(spacing: 10) {
                ForEach(Array(binding.wrappedValue.enumerated()), id: \.element.id) { index, item in
                    contentCard(binding: binding, index: index, item: item)
                        .onDrag {
                            draggedContentID = item.id
                            return NSItemProvider(object: item.id.uuidString as NSString)
                        }
                        .onDrop(of: [UTType.text], delegate: ContentReorderDropDelegate(
                            targetID: item.id,
                            draggedID: $draggedContentID,
                            items: binding
                        ))
                }
            }
        }
    }

    private func contentCard(binding: Binding<[BreakContent]>, index: Int, item: BreakContent) -> some View {
        let selected = selectedContentID == item.id
        let tint = targetTint(contentTarget)
        return VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Image(systemName: "line.3.horizontal")
                    .font(.system(size: 11))
                    .foregroundStyle(RestPilotTheme.inkTertiary)
                Text(item.isEnabled ? "已启用" : "已停用")
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(item.isEnabled ? tint : RestPilotTheme.inkTertiary)
                Spacer()
                Toggle("启用这条提示", isOn: binding[index].isEnabled)
                    .labelsHidden()
                    .toggleStyle(SoftSwitchStyle(onColor: tint))
                Menu {
                    Button("复制") { duplicateContent(binding: binding, index: index) }
                    if item.imagePath != nil {
                        Button("移除图片") { binding.wrappedValue[index].imagePath = nil }
                    }
                    Button("删除", role: .destructive) { deleteContent(binding: binding, index: index) }
                } label: { Image(systemName: "ellipsis") }
                    .menuStyle(.borderlessButton)
                    .menuIndicator(.hidden)
                    .fixedSize()
                    .tint(RestPilotTheme.inkSecondary)
                    .accessibilityLabel("更多操作")
            }
            TextField("输入提示内容…", text: binding[index].text, axis: .vertical)
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(RestPilotTheme.ink)
                .textFieldStyle(.plain)
                .lineLimit(1...4)

            imageDropArea(binding: binding, index: index, item: item)

            HStack(spacing: 8) {
                softButton(item.imagePath == nil ? "添加图片" : "更换图片") { chooseImage(binding: binding, index: index) }
                Spacer()
                softButton("预览此条") {
                    selectedContentID = item.id
                    onPreview(contentTarget, settingsWithSelectedFirst(item))
                }
            }
        }
        .padding(14)
        .background(SoftSurface(
            stroke: selected ? tint.opacity(0.75) : RestPilotTheme.hairline,
            strokeWidth: selected ? 1.5 : 1
        ))
        .contentShape(Rectangle())
        .onTapGesture { selectedContentID = item.id }
    }

    @ViewBuilder private func imageDropArea(binding: Binding<[BreakContent]>, index: Int, item: BreakContent) -> some View {
        if let path = item.imagePath, let image = NSImage(contentsOfFile: path) {
            Image(nsImage: image)
                .resizable().scaledToFill().frame(maxWidth: .infinity, minHeight: 120, maxHeight: 150)
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                .onDrop(of: [UTType.fileURL], isTargeted: nil) { handleImageDrop($0, binding: binding, index: index) }
        } else {
            HStack(spacing: 8) {
                Image(systemName: "photo")
                    .font(.system(size: 13))
                Text("把图片拖到这里")
                    .font(.system(size: 11.5))
            }
            .foregroundStyle(RestPilotTheme.inkTertiary)
            .frame(maxWidth: .infinity, minHeight: 54)
            .background(RestPilotTheme.fill, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(style: StrokeStyle(lineWidth: 1, dash: [4, 4]))
                    .foregroundStyle(RestPilotTheme.hairline)
            )
            .onDrop(of: [UTType.fileURL], isTargeted: nil) { handleImageDrop($0, binding: binding, index: index) }
        }
    }

    private var appearancePage: some View {
        VStack(spacing: 22) {
            SettingsGroup(
                title: "休息画面背景",
                footer: backgroundFooter
            ) {
                SettingsRow(title: "展示方式") {
                    SoftSegmentedControl(
                        options: BackgroundMode.allCases,
                        selection: Binding(
                            get: { settings.backgroundMode },
                            set: { settings.backgroundMode = $0 }
                        ),
                        label: { $0.displayName }
                    )
                    .frame(width: 276)
                }

                if settings.backgroundMode != .none {
                    RowDivider()
                    VStack(alignment: .leading, spacing: 12) {
                        LazyVGrid(columns: [
                            GridItem(.flexible(), spacing: 10),
                            GridItem(.flexible(), spacing: 10),
                            GridItem(.flexible(), spacing: 10)
                        ], spacing: 12) {
                            ForEach(BuiltInBackground.allCases) { background in
                                backgroundTile(
                                    title: background.displayName,
                                    path: background.thumbnailPath,
                                    selected: settings.backgroundMode == .fixed && settings.selectedBackgroundID != "custom" && settings.selectedBackground == background
                                ) {
                                    settings.selectedBackground = background
                                    settings.backgroundMode = .fixed
                                }
                            }
                            if let customPath = settings.customBackgroundPath {
                                backgroundTile(
                                    title: "自定义背景",
                                    path: customPath,
                                    selected: settings.backgroundMode == .fixed && settings.selectedBackgroundID == "custom"
                                ) {
                                    settings.selectedBackgroundID = "custom"
                                    settings.backgroundMode = .fixed
                                }
                            }
                        }
                        HStack(spacing: 8) {
                            softButton(settings.customBackgroundPath == nil ? "导入自定义背景…" : "更换自定义背景…") {
                                chooseBackground()
                            }
                            if settings.customBackgroundPath != nil {
                                softButton("移除自定义", role: .destructive) {
                                    settings.customBackgroundPath = nil
                                    if settings.selectedBackgroundID == "custom" {
                                        settings.selectedBackground = .ambient
                                    }
                                }
                            }
                            Spacer()
                        }
                    }
                    .padding(16)
                    RowDivider()
                    sliderRow("背景暗化", value: Binding(
                        get: { settings.backgroundDim },
                        set: { settings.backgroundDim = $0 }
                    ), in: 0...0.45)
                }
            }
            SettingsGroup(title: "休息画面") {
                SettingsRow(title: "背景样式") {
                    SoftSegmentedControl(
                        options: OverlayStyle.allCases,
                        selection: $settings.overlayStyle,
                        label: { $0.displayName }
                    )
                    .frame(width: 276)
                }
                RowDivider()
                SettingsRow(title: "在所有显示器显示", detail: "每块屏幕都会同步显示休息内容") {
                    Toggle("", isOn: $settings.showOnAllDisplays).labelsHidden()
                }
                RowDivider()
                SettingsRow(title: "显示跳过按钮", detail: "允许提前结束当前休息") {
                    Toggle("", isOn: $settings.showSkipButton).labelsHidden()
                }
                RowDivider()
                SettingsRow(title: "柔和进入与退出", detail: "休息画面会平滑淡入和淡出") {
                    Toggle("", isOn: $settings.fadeInOverlay).labelsHidden()
                }
                RowDivider()
                SettingsRow(title: "显示倒计时", detail: "关闭后只展示休息内容") {
                    Toggle("", isOn: $settings.showCountdown).labelsHidden()
                }
                RowDivider()
                if settings.backgroundMode == .none {
                    sliderRow(settings.overlayStyle == .frosted ? "柔雾浓度" : "色彩浓度", value: $settings.overlayOpacity, in: 0.55...0.98)
                    RowDivider()
                }
                sliderRow("文字大小", value: $settings.textScale, in: 0.75...1.35)
                RowDivider()
                sliderRow("图片大小", value: $settings.imageScale, in: 0.6...1.4)
                RowDivider()
                SettingsRow(title: "看看效果") {
                    HStack(spacing: 8) {
                        softButton("预览休息") { onPreview(.break(.eye), settings) }
                        softButton("预览喝水") { onPreview(.habit(BuiltInHabitID.water), settings) }
                    }
                }
            }
            SettingsGroup(title: "菜单栏与声音") {
                SettingsRow(title: "显示剩余时间", detail: "在菜单栏图标旁显示倒计时") {
                    Toggle("", isOn: $settings.showTimeInMenuBar).labelsHidden()
                }
                RowDivider()
                SettingsRow(title: "休息结束播放声音", detail: "使用 macOS 内置提示音") {
                    Toggle("", isOn: $settings.playSoundWhenBreakEnds).labelsHidden()
                }
                if settings.playSoundWhenBreakEnds {
                    RowDivider()
                    SettingsRow(title: "提示音") {
                        HStack(spacing: 8) {
                            Picker("提示音", selection: $settings.endSoundName) {
                                ForEach(["Glass", "Hero", "Ping", "Pop", "Purr", "Submarine"], id: \.self) { Text($0).tag($0) }
                            }
                            .labelsHidden()
                            .controlSize(.regular)
                            .frame(width: 120)
                            softButton("试听") { NSSound(named: NSSound.Name(settings.endSoundName))?.play() }
                        }
                    }
                }
            }
        }
    }

    private var backgroundFooter: String? {
        switch settings.backgroundMode {
        case .none: return nil
        case .fixed: return "每块显示器会按自身比例独立裁切，不会拉伸图片。"
        case .random: return "每次休息会从内置背景和自定义背景中随机选择。"
        }
    }

    private func sliderRow(_ title: String, value: Binding<Double>, in range: ClosedRange<Double>) -> some View {
        SettingsRow(title: title) {
            HStack(spacing: 10) {
                Slider(value: value, in: range)
                    .frame(width: 190)
                    .accessibilityLabel(title)
                Text("\(Int((value.wrappedValue * 100).rounded()))%")
                    .font(.system(size: 12.5))
                    .monospacedDigit()
                    .foregroundStyle(RestPilotTheme.inkSecondary)
                    .frame(width: 38, alignment: .trailing)
            }
        }
    }

    private func backgroundTile(title: String, path: String?, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 6) {
                Group {
                    if let path, let image = NSImage(contentsOfFile: path) {
                        Image(nsImage: image).resizable().scaledToFill()
                    } else {
                        LinearGradient(
                            colors: [
                                Color(red: 1.0, green: 0.90, blue: 0.82),
                                Color(red: 0.87, green: 0.91, blue: 0.86)
                            ],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    }
                }
                .frame(maxWidth: .infinity, minHeight: 74, maxHeight: 74)
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .stroke(selected ? RestPilotTheme.active : RestPilotTheme.hairline, lineWidth: selected ? 2 : 1)
                )
                Text(title)
                    .font(.system(size: 11.5, weight: selected ? .medium : .regular))
                    .foregroundStyle(selected ? RestPilotTheme.ink : RestPilotTheme.inkSecondary)
                    .lineLimit(1)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func targetTitle(_ target: ReminderTarget) -> String {
        switch target {
        case .break(let kind): return kind.displayName
        case .habit(let id): return settings.habitConfig(id: id)?.title ?? "习惯提醒"
        }
    }

    private func targetIcon(_ target: ReminderTarget) -> String? {
        switch target {
        case .break(.eye): return "eye"
        case .break(.stand): return "figure.walk"
        case .habit(let id): return settings.habitConfig(id: id)?.icon ?? "drop.fill"
        }
    }

    private func targetTint(_ target: ReminderTarget) -> Color {
        switch target {
        case .break(.eye): return RestPilotTheme.active
        case .break(.stand): return RestPilotTheme.stand
        case .habit: return RestPilotTheme.water
        }
    }

    private func chooseBackground() {
        guard let path = ContentFileStore.chooseAndCopyBackground() else { return }
        settings.customBackgroundPath = path
        settings.selectedBackgroundID = "custom"
        settings.backgroundMode = .fixed
    }

    private func updateLaunchAtLogin(_ enabled: Bool) {
        do {
            if enabled { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
        } catch {
            settings.launchAtLogin.toggle()
            launchError = "请先把 RestPilot.app 放入“应用程序”文件夹，然后重试。\n\n\(error.localizedDescription)"
        }
    }

    private func addContent() {
        let placeholder: String
        switch contentTarget {
        case .break(.eye): placeholder = "看看远处，放松双眼"
        case .break(.stand): placeholder = "站起来活动一下"
        case .habit: placeholder = "喝几口温水，给身体补补水"
        }
        let item = BreakContent(text: placeholder)
        activeContentsBinding.wrappedValue.append(item)
        selectedContentID = item.id
    }

    private func restoreDefaultContents() {
        switch contentTarget {
        case .break(.eye):
            settings.eyeContents = AppSettings.default.eyeContents
        case .break(.stand):
            settings.standContents = AppSettings.default.standContents
        case .habit(let id):
            if id == BuiltInHabitID.water {
                settings.waterReminder.contents = HabitReminderConfig.defaultWater.contents
            }
        }
    }

    private func chooseImage(binding: Binding<[BreakContent]>, index: Int) {
        guard let path = ContentFileStore.chooseAndCopyImage() else { return }
        binding.wrappedValue[index].imagePath = path
    }

    private var selectedContent: BreakContent {
        let values = activeContentsBinding.wrappedValue
        return values.first { $0.id == selectedContentID } ?? values.first ?? BreakContent(text: "添加一条提示内容")
    }

    private func duplicateContent(binding: Binding<[BreakContent]>, index: Int) {
        var copy = binding.wrappedValue[index]
        copy.id = UUID()
        binding.wrappedValue.insert(copy, at: index + 1)
        selectedContentID = copy.id
    }

    private func deleteContent(binding: Binding<[BreakContent]>, index: Int) {
        let removedID = binding.wrappedValue[index].id
        binding.wrappedValue.remove(at: index)
        if selectedContentID == removedID { selectedContentID = binding.wrappedValue.first?.id }
    }

    private func settingsWithSelectedFirst(_ item: BreakContent) -> AppSettings {
        var copy = settings
        switch contentTarget {
        case .break(.eye):
            copy.eyeContents.removeAll { $0.id == item.id }
            copy.eyeContents.insert(item, at: 0)
        case .break(.stand):
            copy.standContents.removeAll { $0.id == item.id }
            copy.standContents.insert(item, at: 0)
        case .habit(let id):
            var list = copy.habitReminders
            if let index = list.firstIndex(where: { $0.id == id }) {
                list[index].contents.removeAll { $0.id == item.id }
                list[index].contents.insert(item, at: 0)
                copy.habitReminders = list
            }
        }
        return copy
    }

    private func handleImageDrop(_ providers: [NSItemProvider], binding: Binding<[BreakContent]>, index: Int) -> Bool {
        guard let provider = providers.first(where: { $0.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) }) else { return false }
        provider.loadDataRepresentation(forTypeIdentifier: UTType.fileURL.identifier) { data, _ in
            guard let data, let url = URL(dataRepresentation: data, relativeTo: nil) else { return }
            Task { @MainActor in
                if let path = ContentFileStore.copyImage(at: url), binding.wrappedValue.indices.contains(index) {
                    binding.wrappedValue[index].imagePath = path
                }
            }
        }
        return true
    }
}

private struct ContentReorderDropDelegate: DropDelegate {
    let targetID: UUID
    @Binding var draggedID: UUID?
    @Binding var items: [BreakContent]

    func dropEntered(info: DropInfo) {
        guard let draggedID, draggedID != targetID,
              let from = items.firstIndex(where: { $0.id == draggedID }),
              let to = items.firstIndex(where: { $0.id == targetID }) else { return }
        withAnimation(.easeInOut(duration: 0.18)) {
            items.move(fromOffsets: IndexSet(integer: from), toOffset: to > from ? to + 1 : to)
        }
    }

    func performDrop(info: DropInfo) -> Bool {
        draggedID = nil
        return true
    }
}

private struct InlineBreakPreview: View {
    let target: ReminderTarget
    let content: BreakContent
    let settings: AppSettings
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let backgroundPath = settings.resolvedBackgroundPath()
        let usesLightText = backgroundPath != nil || settings.overlayStyle == .dimmed || colorScheme == .dark
        let isHabit: Bool = {
            if case .habit = target { return true }
            return false
        }()
        let tone: OverlayTone = isHabit ? .aqua : .warm
        let accent = colorScheme == .dark ? tone.darkAccent : tone.lightAccent
        let chipTitle: String
        let chipIcon: String
        switch target {
        case .break(let kind):
            chipTitle = kind.displayName
            chipIcon = kind == .eye ? "eye" : "figure.walk"
        case .habit(let id):
            let config = settings.habitConfig(id: id) ?? .defaultWater
            chipTitle = config.title
            chipIcon = config.icon
        }

        return ZStack {
            OverlayBackground(settings: settings, backgroundPath: backgroundPath, tone: tone)
            BreakPresentationLayout {
                VStack(spacing: 0) {
                    BreakKindChip(
                        title: chipTitle,
                        usesLightText: usesLightText,
                        icon: chipIcon,
                        accent: accent,
                        scale: 0.85
                    )
                    Text(content.text)
                        .font(.system(size: 19 * settings.textScale, weight: .semibold))
                        .multilineTextAlignment(.center)
                        .lineLimit(2)
                        .shadow(color: .black.opacity(backgroundPath != nil ? 0.28 : 0), radius: 10, y: 2)
                        .padding(.top, 14)
                    if settings.showCountdown && !isHabit {
                        CountdownPill(
                            time: formattedCountdown(settings.duration(for: target)),
                            progress: 0.7,
                            usesLightText: usesLightText,
                            accent: accent,
                            scale: 0.7 * settings.textScale
                        )
                        .padding(.top, 18)
                    }
                    if isHabit {
                        let water = settings.waterReminder
                        if water.dailyGoal > 0 {
                            HydrationProgressTrack(
                                current: min(water.defaultAmount * 3, water.dailyGoal),
                                goal: water.dailyGoal,
                                tint: usesLightText ? Color.white.opacity(0.9) : accent,
                                track: usesLightText ? Color.white.opacity(0.24) : RestPilotTheme.overlayInk.opacity(0.10),
                                height: 5
                            )
                            .frame(maxWidth: 150)
                            .padding(.top, 14)
                        }
                        HStack(spacing: 6) {
                            ForEach(Array(water.presets.prefix(3).enumerated()), id: \.offset) { _, preset in
                                HStack(spacing: 4) {
                                    Image(systemName: "drop.fill").font(.system(size: 9))
                                    Text("\(preset.name) \(preset.amount)")
                                        .font(.system(size: 10.5, weight: .medium))
                                        .lineLimit(1)
                                }
                                .padding(.horizontal, 8)
                                .padding(.vertical, 4)
                                .background(Capsule().fill(usesLightText ? Color.white.opacity(0.18) : accent.opacity(0.14)))
                            }
                        }
                        .padding(.top, 12)
                    }
                    if let path = content.imagePath, let image = NSImage(contentsOfFile: path) {
                        Image(nsImage: image).resizable().scaledToFit()
                            .frame(maxWidth: 120 * settings.imageScale, maxHeight: 44 * settings.imageScale)
                            .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                            .padding(.top, 12)
                    }
                }
                .frame(maxWidth: .infinity)

                ViewThatFits(in: .horizontal) {
                    previewActions(usesLightText: usesLightText, isHabit: isHabit, stacksVertically: false)
                    previewActions(usesLightText: usesLightText, isHabit: isHabit, stacksVertically: true)
                }
                .allowsHitTesting(false)
            }
            .padding(.horizontal, 16)
        }
        .frame(maxWidth: .infinity)
        .frame(height: 344)
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(RestPilotTheme.hairline, lineWidth: 1)
        )
        .foregroundStyle(
            usesLightText
                ? Color.white.opacity(0.95)
                : RestPilotTheme.overlayInk
        )
    }

    private func previewActions(
        usesLightText: Bool,
        isHabit: Bool,
        stacksVertically: Bool
    ) -> some View {
        OverlayActionRow(
            usesLightText: usesLightText,
            controlSize: .compact,
            snoozeTitle: isHabit ? "延后 10 分钟" : "延后 5 分钟",
            snoozeAction: {},
            secondaryTitle: settings.showSkipButton ? "跳过" : nil,
            secondaryAction: settings.showSkipButton ? {} : nil,
            enablesEscapeShortcut: false,
            stacksVertically: stacksVertically
        )
    }
}
