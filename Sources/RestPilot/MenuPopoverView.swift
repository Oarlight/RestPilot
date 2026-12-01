import AppKit
import SwiftUI

struct MenuPopoverView: View {
    @ObservedObject var engine: ScheduleEngine
    private let overrideSettings: AppSettings?
    let openSettings: () -> Void
    @State private var now = Date()
    @State private var showingCustomAmount = false
    @State private var customAmountText = ""

    init(engine: ScheduleEngine, settings: AppSettings? = nil, openSettings: @escaping () -> Void) {
        self.engine = engine
        self.overrideSettings = settings
        self.openSettings = openSettings
    }

    private var settings: AppSettings { overrideSettings ?? engine.settings }

    var body: some View {
        let state = engine.viewState(now: now)
        let summary = engine.todaySummary(now: now)
        let debt = engine.restDebt(now: now)
        let habits = engine.habitViewStates(now: now).filter(\.config.enabled)

        VStack(spacing: 10) {
            SoftCard(padding: 15, cornerRadius: 16) {
                VStack(alignment: .leading, spacing: 12) {
                    statusRow(state)
                    timerRow(state)
                    progressBar(state)
                    activitySummaryRow(summary, debt: debt)
                    if settings.hasAnyPlan && !state.isStopped {
                        timerActions(state)
                    }
                }
            }

            if let primaryHabit = habits.first {
                habitProgressCard(primaryHabit)
            }

            if settings.hasCadencePlan {
                quickBreakRow
            } else if !settings.hasAnyPlan {
                noPlanHint
            }

            footerRow
        }
        .padding(.horizontal, 12)
        .padding(.top, 12)
        .padding(.bottom, 6)
        .frame(width: MenuPopoverMetrics.width)
        .fixedSize(horizontal: false, vertical: true)
        .background(RestPilotTheme.canvas)
        .tint(RestPilotTheme.active)
        .onReceive(Timer.publish(every: 1, on: .main, in: .common).autoconnect()) { now = $0 }
    }

    private func statusRow(_ state: ScheduleViewState) -> some View {
        HStack(spacing: 8) {
            StatusPill(title: statusLabel(state), tint: statusColor(state))
            Spacer()
            if let cadenceTag = cadenceTag(state) {
                Text(cadenceTag)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(RestPilotTheme.inkTertiary)
                    .lineLimit(1)
            }
        }
    }

    private func timerRow(_ state: ScheduleViewState) -> some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(timerDisplayText(state))
                    .font(.system(size: 40, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .tracking(-0.8)
                    .foregroundStyle(RestPilotTheme.ink)
                Text(contextLine(state))
                    .font(.system(size: 12))
                    .foregroundStyle(RestPilotTheme.inkSecondary)
                    .lineLimit(1)
            }

            Spacer(minLength: 0)

            Button {
                engine.toggleManualPause()
                now = Date()
            } label: {
                Image(systemName: primaryActionIcon(state))
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(primaryActionColor(state))
                    .frame(width: 44, height: 44)
                    .background(primaryActionSurface(state), in: Circle())
                    .overlay(
                        Circle().stroke(primaryActionColor(state).opacity(0.18), lineWidth: 1)
                    )
                    .contentShape(Circle())
            }
            .buttonStyle(SoftPressStyle())
            .disabled(!settings.hasAnyPlan)
            .opacity(settings.hasAnyPlan ? 1 : 0.45)
            .help(primaryActionTitle(state))
            .accessibilityLabel(primaryActionTitle(state))
        }
    }

    private func progressBar(_ state: ScheduleViewState) -> some View {
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Capsule().fill(RestPilotTheme.fill)
                Capsule()
                    .fill(statusColor(state))
                    .frame(width: max(4, proxy.size.width * progress(state)))
                    .opacity(progress(state) > 0 ? 1 : 0)
            }
        }
        .frame(height: 5)
        .animation(.easeOut(duration: 0.3), value: progress(state))
    }

    private func activitySummaryRow(_ summary: BreakSummary, debt: TimeInterval) -> some View {
        HStack(spacing: 6) {
            metricChip("完成", value: "\(summary.completed)")
            metricChip("跳过", value: "\(summary.skipped)")
            if debt > 0 {
                metricChip("还欠", value: formattedRestDebt(debt), tint: RestPilotTheme.active)
            } else {
                metricChip("延后", value: "\(summary.snoozed)")
            }
        }
    }

    private func timerActions(_ state: ScheduleViewState) -> some View {
        let isManuallyPaused = state.pauseReasons.contains(.manual)
        return HStack(spacing: 6) {
            if settings.hasCadencePlan {
                Group {
                    timerAction("延后 5 分钟") { engine.snoozeUpcomingBreak(minutes: 5) }
                    timerAction("跳过") { engine.skipUpcomingBreak() }
                }
                .disabled(state.isPaused)
                .opacity(state.isPaused ? 0.45 : 1)
            }

            timerAction(isManuallyPaused ? "恢复计时" : "暂停 1 小时") {
                if isManuallyPaused {
                    engine.toggleManualPause()
                } else {
                    engine.pauseFor(minutes: 60)
                }
            }
        }
    }

    private func timerAction(_ title: String, action: @escaping () -> Void) -> some View {
        Button {
            action()
            now = Date()
        } label: {
            Text(title)
                .font(.system(size: 11, weight: .medium))
                .frame(maxWidth: .infinity)
                .frame(height: 26)
                .background(RestPilotTheme.fill, in: Capsule())
                .contentShape(Capsule())
        }
        .buttonStyle(SoftPressStyle())
        .foregroundStyle(RestPilotTheme.inkSecondary)
    }

    private func metricChip(_ label: String, value: String, tint: Color? = nil) -> some View {
        HStack(spacing: 4) {
            Text(label)
                .foregroundStyle(RestPilotTheme.inkTertiary)
            Text(value)
                .fontWeight(.semibold)
                .foregroundStyle(tint ?? RestPilotTheme.inkSecondary)
        }
        .font(.system(size: 11))
        .monospacedDigit()
        .lineLimit(1)
        .frame(maxWidth: .infinity)
        .frame(height: 24)
        .background(
            tint != nil ? RestPilotTheme.activeSurface : RestPilotTheme.fill,
            in: RoundedRectangle(cornerRadius: 7, style: .continuous)
        )
    }

    private func habitProgressCard(_ habit: HabitViewState) -> some View {
        let presets = habit.config.resolvedPresets
        let maxAmount = Double(presets.map(\.amount).max() ?? max(1, habit.config.defaultAmount))
        let defaultID = habit.config.defaultPreset.id

        return SoftCard(padding: 12, cornerRadius: 15) {
            VStack(alignment: .leading, spacing: 9) {
                HStack(spacing: 10) {
                    IconBadge(
                        systemImage: habit.config.icon,
                        tint: RestPilotTheme.water,
                        surface: RestPilotTheme.waterSurface,
                        size: 30,
                        iconSize: 13.5
                    )

                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 5) {
                            Text("今日饮水")
                                .font(.system(size: 12.5, weight: .semibold))
                                .foregroundStyle(RestPilotTheme.ink)
                            Text(habitTotalText(habit))
                                .font(.system(size: 12, weight: .semibold, design: .rounded))
                                .monospacedDigit()
                                .foregroundStyle(RestPilotTheme.water)
                        }
                        Text(habitSubtitle(habit))
                            .font(.system(size: 11))
                            .foregroundStyle(RestPilotTheme.inkSecondary)
                            .lineLimit(1)
                    }

                    Spacer(minLength: 4)

                    HStack(spacing: 5) {
                        if let lastAmount = habit.lastTodayAmount {
                            Button {
                                engine.undoLastHabitCompletion(habit.config.id)
                                now = Date()
                            } label: {
                                Image(systemName: "arrow.uturn.backward")
                                    .font(.system(size: 10, weight: .semibold))
                                    .foregroundStyle(RestPilotTheme.inkSecondary)
                                    .frame(width: 24, height: 24)
                                    .background(RestPilotTheme.fill, in: Circle())
                                    .contentShape(Circle())
                            }
                            .buttonStyle(SoftPressStyle())
                            .help("撤销上次 +\(lastAmount) \(habit.config.unit)")
                            .accessibilityLabel("撤销上次饮水记录")
                        }

                        Button {
                            withAnimation(.easeOut(duration: 0.16)) {
                                showingCustomAmount.toggle()
                                if showingCustomAmount && customAmountText.isEmpty {
                                    customAmountText = "\(habit.config.defaultAmount)"
                                }
                            }
                        } label: {
                            Image(systemName: showingCustomAmount ? "xmark" : "plus")
                                .font(.system(size: 10.5, weight: .semibold))
                                .foregroundStyle(showingCustomAmount ? RestPilotTheme.inkSecondary : RestPilotTheme.water)
                                .frame(width: 24, height: 24)
                                .background(
                                    showingCustomAmount ? RestPilotTheme.fill : RestPilotTheme.waterSurface,
                                    in: Circle()
                                )
                                .contentShape(Circle())
                        }
                        .buttonStyle(SoftPressStyle())
                        .help(showingCustomAmount ? "收起自定义输入" : "输入任意饮水量")
                        .accessibilityLabel(showingCustomAmount ? "收起自定义输入" : "自定义饮水量")
                    }
                }

                if habit.config.dailyGoal > 0 {
                    HydrationProgressTrack(
                        current: habit.todayTotal,
                        goal: habit.config.dailyGoal,
                        tint: RestPilotTheme.water,
                        track: RestPilotTheme.fill,
                        height: 5.5
                    )
                }

                if showingCustomAmount {
                    customAmountInputRow(habit)
                } else if presets.count <= 3 {
                    HStack(spacing: 6) {
                        ForEach(presets) { preset in
                            cupButton(
                                preset: preset,
                                unit: habit.config.unit,
                                isDefault: preset.id == defaultID,
                                fillRatio: Double(preset.amount) / max(1, maxAmount),
                                fillsWidth: true
                            ) {
                                engine.recordHabitCompletion(habit.config.id, amount: preset.amount)
                                now = Date()
                            }
                        }
                    }
                } else {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            ForEach(presets) { preset in
                                cupButton(
                                    preset: preset,
                                    unit: habit.config.unit,
                                    isDefault: preset.id == defaultID,
                                    fillRatio: Double(preset.amount) / max(1, maxAmount),
                                    fillsWidth: false
                                ) {
                                    engine.recordHabitCompletion(habit.config.id, amount: preset.amount)
                                    now = Date()
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    private func cupButton(
        preset: HabitMeasurePreset,
        unit: String,
        isDefault: Bool,
        fillRatio: Double,
        fillsWidth: Bool,
        action: @escaping () -> Void
    ) -> some View {
        let label = preset.name.trimmingCharacters(in: .whitespacesAndNewlines)
        return Button(action: action) {
            HStack(spacing: 6) {
                WaterCupGlyph(
                    fillFraction: fillRatio,
                    tint: RestPilotTheme.water,
                    stroke: isDefault ? RestPilotTheme.water : RestPilotTheme.inkTertiary,
                    width: 12,
                    height: 15
                )
                VStack(alignment: .leading, spacing: 0.5) {
                    if !label.isEmpty {
                        Text(label)
                            .font(.system(size: 10, weight: .medium))
                            .foregroundStyle(isDefault ? RestPilotTheme.water.opacity(0.85) : RestPilotTheme.inkSecondary)
                            .lineLimit(1)
                    }
                    Text("\(preset.amount) \(unit)")
                        .font(.system(size: 11, weight: isDefault ? .semibold : .medium, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(isDefault ? RestPilotTheme.water : RestPilotTheme.ink)
                        .lineLimit(1)
                }
            }
            .padding(.horizontal, 8)
            .frame(maxWidth: fillsWidth ? .infinity : nil)
            .frame(height: 36)
            .background(
                isDefault ? RestPilotTheme.waterSurface : RestPilotTheme.fill,
                in: RoundedRectangle(cornerRadius: 9, style: .continuous)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .stroke(isDefault ? RestPilotTheme.water.opacity(0.28) : .clear, lineWidth: 1)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(SoftPressStyle())
        .help("记录「\(label.isEmpty ? "水杯" : label)」+\(preset.amount) \(unit) 并重置倒计时")
        .accessibilityLabel("\(label) \(preset.amount) \(unit)")
    }

    private func customAmountInputRow(_ habit: HabitViewState) -> some View {
        let parsed = Int(customAmountText.trimmingCharacters(in: .whitespaces)) ?? 0
        let valid = parsed >= 1 && parsed <= 3000
        return HStack(spacing: 6) {
            HStack(spacing: 4) {
                TextField("输入毫升", text: $customAmountText)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12.5, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(RestPilotTheme.ink)
                    .onSubmit {
                        guard valid else { return }
                        engine.recordHabitCompletion(habit.config.id, amount: parsed)
                        showingCustomAmount = false
                        now = Date()
                    }
                Text(habit.config.unit)
                    .font(.system(size: 11.5))
                    .foregroundStyle(RestPilotTheme.inkSecondary)
            }
            .padding(.horizontal, 10)
            .frame(height: 36)
            .background(RestPilotTheme.fill, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .stroke(RestPilotTheme.water.opacity(0.35), lineWidth: 1)
            )

            Button {
                guard valid else { return }
                engine.recordHabitCompletion(habit.config.id, amount: parsed)
                showingCustomAmount = false
                now = Date()
            } label: {
                Text("记录")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 14)
                    .frame(height: 36)
                    .background(
                        valid ? RestPilotTheme.water : RestPilotTheme.inkTertiary.opacity(0.4),
                        in: RoundedRectangle(cornerRadius: 9, style: .continuous)
                    )
                    .contentShape(Rectangle())
            }
            .buttonStyle(SoftPressStyle())
            .disabled(!valid)
        }
    }

    private var quickBreakRow: some View {
        HStack(spacing: 7) {
            if settings.eyeEnabled {
                quickBreakButton(
                    "眼睛休息",
                    systemImage: "eye",
                    tint: RestPilotTheme.active,
                    surface: RestPilotTheme.activeSurface
                ) { engine.startBreak(.eye) }
            }
            if settings.standEnabled {
                quickBreakButton(
                    "站立休息",
                    systemImage: "figure.walk",
                    tint: RestPilotTheme.stand,
                    surface: RestPilotTheme.standSurface
                ) { engine.startBreak(.stand) }
            }
        }
    }

    /// Shown in place of the quick-break buttons when every plan is off.
    private var noPlanHint: some View {
        Button(action: openSettings) {
            Text("还没有启用休息或喝水计划，去设置里打开")
                .font(.system(size: 12))
                .foregroundStyle(RestPilotTheme.inkSecondary)
                .frame(maxWidth: .infinity)
                .frame(height: 42)
                .background(RestPilotTheme.fill, in: RoundedRectangle(cornerRadius: 13, style: .continuous))
                .contentShape(Rectangle())
        }
        .buttonStyle(SoftPressStyle())
    }

    private func quickBreakButton(
        _ title: String,
        systemImage: String,
        tint: Color,
        surface: Color,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: systemImage)
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(tint)
                    .frame(width: 22, height: 22)
                    .background(surface, in: RoundedRectangle(cornerRadius: 6.5, style: .continuous))
                Text(title)
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(RestPilotTheme.ink)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity)
            .frame(height: 40)
            .background(SoftSurface(cornerRadius: 13, shadowRadius: 8))
            .contentShape(Rectangle())
        }
        .buttonStyle(SoftPressStyle())
    }

    private var footerRow: some View {
        VStack(spacing: 4) {
            Rectangle()
                .fill(RestPilotTheme.hairline)
                .frame(height: 1)
                .padding(.horizontal, 2)
            HStack(spacing: 2) {
                footerButton("重新计时") {
                    engine.resetWork()
                    now = Date()
                }
                Spacer()
                footerIcon("gearshape", help: "设置", action: openSettings)
                footerIcon("power", help: "退出 RestPilot") { NSApplication.shared.terminate(nil) }
            }
            .foregroundStyle(RestPilotTheme.inkSecondary)
        }
    }

    private func footerButton(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 12, weight: .medium))
                .padding(.horizontal, 8)
                .frame(height: 32)
                .contentShape(Rectangle())
        }
        .buttonStyle(SoftPressStyle())
    }

    private func footerIcon(
        _ systemImage: String,
        help: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: 13, weight: .medium))
                .frame(width: 32, height: 32)
                .contentShape(Rectangle())
        }
        .buttonStyle(SoftPressStyle())
        .help(help)
        .accessibilityLabel(help)
    }

    private func timerDisplayText(_ state: ScheduleViewState) -> String {
        if state.isStopped { return "--:--" }
        if !settings.hasCadencePlan && state.primaryHabitID == nil { return "--:--" }
        return formattedCountdown(state.remaining)
    }

    private func cadenceTag(_ state: ScheduleViewState) -> String? {
        if state.isStopped { return nil }
        if state.primaryHabitID != nil { return "仅喝水模式" }
        if settings.eyeEnabled && settings.standEnabled {
            let current = min(settings.standAfterEyeBreaks, engine.snapshot.scheduledEyeBreaksSinceStand)
            return "站立前 \(current)/\(settings.standAfterEyeBreaks) 轮"
        }
        return nil
    }

    private func habitTotalText(_ habit: HabitViewState) -> String {
        if habit.config.dailyGoal > 0 {
            return "\(habit.todayTotal) / \(habit.config.dailyGoal) \(habit.config.unit)"
        }
        return "\(habit.todayTotal) \(habit.config.unit)"
    }

    private func habitSubtitle(_ habit: HabitViewState) -> String {
        if habit.isStopped { return "计时已停止" }
        if habit.isGoalMet { return "今日目标已达成" }
        if habit.isPaused { return "已暂停 · \(formattedShortRemaining(habit.remaining))后提醒" }
        if habit.remaining <= 0 { return "稍后独立提醒" }
        return "\(formattedShortRemaining(habit.remaining))后提醒"
    }

    private func contextLine(_ state: ScheduleViewState) -> String {
        if state.isStopped { return "计时已停止" }
        if case .resting = state.phase { return state.content?.text ?? "休息一下" }
        if case .habitResting(let id) = state.phase {
            return state.content?.text ?? settings.habitConfig(id: id)?.title ?? "喝水提醒"
        }
        if case .snoozed(let kind) = state.phase { return "后再次提醒\(kind.displayName)" }
        if let habitID = state.primaryHabitID, let config = settings.habitConfig(id: habitID) {
            return "后提醒\(config.title)"
        }
        guard let kind = engine.nextScheduledBreakKind() else {
            return settings.hasEnabledHabit ? "今日喝水目标已达成" : "未启用计划"
        }
        switch kind {
        case .eye: return "后休息眼睛 \(settings.eyeBreakSeconds) 秒"
        case .stand: return "后站起来活动 \(settings.standBreakMinutes) 分钟"
        }
    }

    private func progress(_ state: ScheduleViewState) -> Double {
        guard state.duration > 0 else { return 0 }
        return min(1, max(0, 1 - state.remaining / state.duration))
    }

    private func statusLabel(_ state: ScheduleViewState) -> String {
        if state.isStopped { return "已停止" }
        if let until = state.manualPauseUntil {
            let format = Date.VerbatimFormatStyle(
                format: "\(hour: .twoDigits(clock: .twentyFourHour, hourCycle: .zeroBased)):\(minute: .twoDigits)",
                timeZone: .current,
                calendar: .current
            )
            return "暂停至 \(until.formatted(format))"
        }
        if state.isPaused { return "已暂停" }
        if case .resting = state.phase { return "休息中" }
        if case .habitResting = state.phase { return "喝水中" }
        if case .snoozed = state.phase { return "等待提醒" }
        return "专注中"
    }

    private func statusColor(_ state: ScheduleViewState) -> Color {
        if state.isStopped || state.isPaused { return RestPilotTheme.inkTertiary }
        if case .habitResting = state.phase { return RestPilotTheme.water }
        if state.primaryHabitID != nil { return RestPilotTheme.water }
        if case .snoozed = state.phase { return RestPilotTheme.warning }
        return RestPilotTheme.active
    }

    private func primaryActionColor(_ state: ScheduleViewState) -> Color {
        state.primaryHabitID != nil ? RestPilotTheme.water : RestPilotTheme.active
    }

    private func primaryActionSurface(_ state: ScheduleViewState) -> Color {
        state.primaryHabitID != nil ? RestPilotTheme.waterSurface : RestPilotTheme.activeSurface
    }

    private func primaryActionTitle(_ state: ScheduleViewState) -> String {
        if state.isStopped { return "开始" }
        return state.pauseReasons.contains(.manual) ? "继续" : "暂停"
    }

    private func primaryActionIcon(_ state: ScheduleViewState) -> String {
        state.isStopped || state.pauseReasons.contains(.manual) ? "play.fill" : "pause.fill"
    }
}
