import Foundation

@MainActor
protocol ScheduleEngineDelegate: AnyObject {
    func scheduleEngineDidTick(_ engine: ScheduleEngine)
    func scheduleEngineDidChangeState(_ engine: ScheduleEngine)
    func scheduleEngine(_ engine: ScheduleEngine, didEnterBreak kind: BreakKind)
    func scheduleEngine(_ engine: ScheduleEngine, didEnterHabit habitID: String)
    func scheduleEngine(_ engine: ScheduleEngine, didEndBreak outcome: BreakOutcome)
}

@MainActor
final class ScheduleEngine {
    weak var delegate: ScheduleEngineDelegate?

    private(set) var settings: AppSettings
    private(set) var snapshot: ScheduleSnapshot
    private var timer: Timer?

    init(settings: AppSettings, snapshot: ScheduleSnapshot? = nil, now: Date = Date()) {
        self.settings = settings
        if let snapshot {
            self.snapshot = snapshot
        } else {
            self.snapshot = ScheduleSnapshot(
                phase: .working,
                phaseStartedAt: now,
                deadline: now.addingTimeInterval(TimeInterval(max(1, settings.workMinutes) * 60)),
                phaseDuration: TimeInterval(max(1, settings.workMinutes) * 60)
            )
        }
        normalizeRestoredSnapshot(referenceDate: snapshot?.phaseStartedAt ?? now)
    }

    func start() {
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.tick() }
        }
        tick()
    }

    func stop() {
        timer?.invalidate()
        timer = nil
    }

    func updateSettings(_ settings: AppSettings, now: Date = Date()) {
        let previous = self.settings
        self.settings = settings
        syncHabitStates(previous: previous, now: now)
        if case .working = snapshot.phase {
            snapshot.plannedBreakKind = chooseNextScheduledBreak()
        }
        delegate?.scheduleEngineDidChangeState(self)
    }

    func viewState(now: Date = Date(), calendar: Calendar = .current) -> ScheduleViewState {
        let reference = snapshot.pausedAt ?? now

        // When eye and stand are both disabled, let the main countdown follow
        // the earliest enabled habit reminder that still has goal remaining.
        if case .working = snapshot.phase, !settings.hasCadencePlan {
            if let nextHabit = earliestActiveHabit(now: reference, calendar: calendar) {
                return ScheduleViewState(
                    phase: .working,
                    remaining: max(0, nextHabit.nextAt.timeIntervalSince(reference)),
                    duration: nextHabit.config.interval,
                    pauseReasons: snapshot.pauseReasons,
                    content: nil,
                    primaryHabitID: nextHabit.config.id
                )
            }
            return ScheduleViewState(
                phase: .working,
                remaining: 0,
                duration: 0,
                pauseReasons: snapshot.pauseReasons,
                content: nil,
                primaryHabitID: nil
            )
        }

        let duration: TimeInterval
        switch snapshot.phase {
        case .stopped:
            duration = 0
        case .working, .snoozed:
            duration = snapshot.phaseDuration
        case .resting(let kind):
            duration = snapshot.phaseDuration > 0 ? snapshot.phaseDuration : settings.duration(for: kind)
        case .habitResting(let habitID):
            duration = snapshot.phaseDuration > 0
                ? snapshot.phaseDuration
                : (settings.habitConfig(id: habitID)?.overlayDuration ?? HabitReminderConfig.defaultWater.overlayDuration)
        }
        return ScheduleViewState(
            phase: snapshot.phase,
            remaining: max(0, snapshot.deadline.timeIntervalSince(reference)),
            duration: duration,
            pauseReasons: snapshot.pauseReasons,
            content: currentContent()
        )
    }

    func habitViewStates(now: Date = Date(), calendar: Calendar = .current) -> [HabitViewState] {
        let reference = snapshot.pausedAt ?? now
        return settings.habitReminders.map { config in
            let total = todayHabitTotal(for: config.id, now: now, calendar: calendar)
            let lastAmount = lastTodayHabitAmount(for: config.id, now: now, calendar: calendar)
            let goalMet = config.dailyGoal > 0 && total >= config.dailyGoal
            let runtime = snapshot.habitStates[config.id]
            let remaining: TimeInterval
            if let runtime, config.enabled, snapshot.phase != .stopped, !goalMet {
                remaining = max(0, runtime.nextAt.timeIntervalSince(reference))
            } else {
                remaining = 0
            }
            return HabitViewState(
                config: config,
                remaining: remaining,
                todayTotal: total,
                lastTodayAmount: lastAmount,
                isGoalMet: goalMet,
                isSnoozed: runtime?.isSnoozed ?? false,
                isPaused: !snapshot.pauseReasons.isEmpty,
                isStopped: snapshot.phase == .stopped
            )
        }
    }

    func todayHabitTotal(for habitID: String, now: Date = Date(), calendar: Calendar = .current) -> Int {
        snapshot.habitRecords.reduce(0) { total, record in
            guard record.habitID == habitID, calendar.isDate(record.completedAt, inSameDayAs: now) else {
                return total
            }
            return total + record.amount
        }
    }

    func lastTodayHabitAmount(for habitID: String, now: Date = Date(), calendar: Calendar = .current) -> Int? {
        snapshot.habitRecords.last {
            $0.habitID == habitID && calendar.isDate($0.completedAt, inSameDayAs: now)
        }?.amount
    }

    func isHabitGoalMet(_ habitID: String, now: Date = Date(), calendar: Calendar = .current) -> Bool {
        guard let config = settings.habitConfig(id: habitID), config.dailyGoal > 0 else { return false }
        return todayHabitTotal(for: habitID, now: now, calendar: calendar) >= config.dailyGoal
    }

    func isAttachedHabitCompleted(_ habitID: String) -> Bool {
        snapshot.completedAttachedHabitIDs.contains(habitID)
    }

    func nextScheduledBreakKind() -> BreakKind? {
        switch snapshot.phase {
        case .working:
            return snapshot.plannedBreakKind ?? chooseNextScheduledBreak()
        case .snoozed(let kind):
            return kind
        case .resting(let kind):
            return kind
        case .habitResting, .stopped:
            return chooseNextScheduledBreak()
        }
    }

    func activeBreakSession(now: Date = Date()) -> BreakSession? {
        guard case .resting(let kind) = snapshot.phase,
              let id = snapshot.currentBreakID else { return nil }
        let fallback = kind == .eye ? "看看远处，让眼睛放松一下" : "站起来活动一下"
        let attached = snapshot.attachedHabitIDs.compactMap { settings.habitConfig(id: $0) }
        return BreakSession(
            id: id,
            kind: kind,
            source: snapshot.currentBreakSource ?? .manual,
            startedAt: snapshot.phaseStartedAt,
            content: currentContent() ?? BreakContent(text: fallback),
            restDebt: restDebt(now: now),
            extendedBy: max(0, snapshot.phaseDuration - settings.duration(for: kind)),
            attachedHabits: attached
        )
    }

    func activeHabitSession(now: Date = Date(), calendar: Calendar = .current) -> HabitOverlaySession? {
        guard case .habitResting(let habitID) = snapshot.phase,
              let id = snapshot.currentBreakID,
              let config = settings.habitConfig(id: habitID) else { return nil }
        let fallback = config.contents.first?.text ?? config.title
        return HabitOverlaySession(
            id: id,
            config: config,
            source: snapshot.currentBreakSource ?? .manual,
            startedAt: snapshot.phaseStartedAt,
            content: currentContent() ?? BreakContent(text: fallback),
            todayTotal: todayHabitTotal(for: habitID, now: now, calendar: calendar)
        )
    }

    func remaining(for sessionID: UUID, now: Date = Date()) -> TimeInterval {
        guard snapshot.currentBreakID == sessionID,
              snapshot.phase.isOverlayActive else { return 0 }
        let reference = snapshot.pausedAt ?? now
        return max(0, snapshot.deadline.timeIntervalSince(reference))
    }

    func todaySummary(now: Date = Date(), calendar: Calendar = .current) -> BreakSummary {
        snapshot.recentBreaks.reduce(into: BreakSummary()) { summary, record in
            guard calendar.isDate(record.endedAt, inSameDayAs: now) else { return }
            switch record.outcome {
            case .completed: summary.completed += 1
            case .skipped: summary.skipped += 1
            case .snoozed: summary.snoozed += 1
            case .cancelled: break
            }
        }
    }

    /// Rest owed today, in seconds. Skipping adds the part of the break that
    /// was not shown; any rest actually taken (a finished or partial break, or
    /// a long spell away from the Mac) pays it down in order. The balance never
    /// goes negative, so rest taken with no debt is not banked.
    func restDebt(now: Date = Date(), calendar: Calendar = .current) -> TimeInterval {
        guard settings.strengthenSkipReminders else { return 0 }
        var events: [(at: Date, delta: TimeInterval)] = []
        for record in snapshot.recentBreaks where calendar.isDate(record.endedAt, inSameDayAs: now) {
            switch record.outcome {
            case .skipped:
                events.append((record.endedAt, record.plannedDuration - record.presentedDuration))
            case .completed, .cancelled:
                events.append((record.endedAt, -record.presentedDuration))
            case .snoozed:
                // The break comes back after the snooze; that record settles it.
                break
            }
        }
        for away in snapshot.awayPeriods where calendar.isDate(away.endedAt, inSameDayAs: now) {
            events.append((away.endedAt, -away.duration))
        }
        events.sort { $0.at < $1.at }
        return events.reduce(into: TimeInterval(0)) { debt, event in
            debt = max(0, debt + event.delta)
        }
    }

    func setPaused(_ paused: Bool, reason: PauseReason, now: Date = Date()) {
        if paused {
            guard snapshot.pauseReasons.insert(reason).inserted else { return }
            if snapshot.pauseReasons.count == 1 { snapshot.pausedAt = now }
            if reason != .manual, snapshot.awayStartedAt == nil { snapshot.awayStartedAt = now }
        } else {
            guard snapshot.pauseReasons.remove(reason) != nil else { return }
            if snapshot.pauseReasons.isEmpty, let pausedAt = snapshot.pausedAt {
                let delta = now.timeIntervalSince(pausedAt)
                snapshot.deadline = snapshot.deadline.addingTimeInterval(delta)
                shiftHabitDeadlines(by: delta)
                snapshot.pausedAt = nil
            }
            if snapshot.pauseReasons.allSatisfy({ $0 == .manual }) {
                recordAwayPeriod(endingAt: now)
            }
        }
        delegate?.scheduleEngineDidChangeState(self)
    }

    func toggleManualPause() {
        if snapshot.phase == .stopped {
            resetWork()
            return
        }
        setPaused(!snapshot.pauseReasons.contains(.manual), reason: .manual)
    }

    func clearTransientPauseReasons(now: Date = Date()) {
        for reason in [PauseReason.idle, .screenLocked, .systemSleeping] {
            setPaused(false, reason: reason, now: now)
        }
    }

    func resetWork(now: Date = Date()) {
        beginWork(now: now)
        resetAllHabitClocks(now: now)
        delegate?.scheduleEngineDidChangeState(self)
    }

    func stopSchedule(now: Date = Date()) {
        if case .resting = snapshot.phase {
            recordCurrentBreak(outcome: .cancelled, now: now)
            deferUncompletedAttachedHabits(now: now)
            delegate?.scheduleEngine(self, didEndBreak: .cancelled)
        } else if case .habitResting = snapshot.phase {
            delegate?.scheduleEngine(self, didEndBreak: .cancelled)
        }
        snapshot.phase = .stopped
        snapshot.phaseStartedAt = now
        snapshot.deadline = now
        snapshot.phaseDuration = 0
        resetPauseState()
        snapshot.currentContentID = nil
        snapshot.currentBreakID = nil
        snapshot.currentBreakSource = nil
        snapshot.plannedBreakKind = nil
        snapshot.attachedHabitIDs = []
        snapshot.completedAttachedHabitIDs = []
        snapshot.suspendedWorkRemaining = nil
        snapshot.suspendedWorkDuration = nil
        delegate?.scheduleEngineDidChangeState(self)
    }

    func startBreak(_ kind: BreakKind, now: Date = Date()) {
        beginBreak(kind, source: .manual, now: now)
    }

    func startHabitBreak(_ habitID: String, now: Date = Date()) {
        beginHabitBreak(habitID, source: .manual, now: now)
    }

    /// Logs one check-in amount for a habit and resets its independent cooldown clock.
    /// If the habit is currently showing as a standalone overlay, closes it;
    /// if attached to an active eye/stand break, marks it checked without ending the break.
    func recordHabitCompletion(_ habitID: String, amount: Int? = nil, now: Date = Date()) {
        guard let config = settings.habitConfig(id: habitID) else { return }
        let resolvedAmount = max(1, amount ?? config.defaultAmount)
        appendHabitRecord(habitID: habitID, amount: resolvedAmount, at: now)
        resetHabitClock(habitID: habitID, interval: config.interval, now: now)

        if snapshot.attachedHabitIDs.contains(habitID) {
            snapshot.completedAttachedHabitIDs.insert(habitID)
        }

        if case .habitResting(let activeHabitID) = snapshot.phase, activeHabitID == habitID {
            restoreWorkAfterHabitBreak(now: now)
            // Explicit check-in already gives visual feedback; use .cancelled
            // outcome to avoid playing an end-of-break alarm on button click.
            delegate?.scheduleEngine(self, didEndBreak: .cancelled)
        }

        delegate?.scheduleEngineDidChangeState(self)
    }

    /// Removes the most recent check-in today for the given habit.
    func undoLastHabitCompletion(_ habitID: String, now: Date = Date(), calendar: Calendar = .current) {
        guard let index = snapshot.habitRecords.lastIndex(where: {
            $0.habitID == habitID && calendar.isDate($0.completedAt, inSameDayAs: now)
        }) else { return }
        snapshot.habitRecords.remove(at: index)
        snapshot.completedAttachedHabitIDs.remove(habitID)
        delegate?.scheduleEngineDidChangeState(self)
    }

    func skipBreak(now: Date = Date()) {
        guard case .resting = snapshot.phase,
              snapshot.currentBreakSource != .manual else { return }
        finishBreak(outcome: .skipped, now: now)
    }

    func endManualBreak(now: Date = Date()) {
        guard case .resting = snapshot.phase,
              snapshot.currentBreakSource == .manual else { return }
        finishBreak(outcome: .cancelled, now: now)
    }

    func snoozeCurrentBreak(minutes: Int = 5, now: Date = Date()) {
        guard case .resting(let kind) = snapshot.phase,
              snapshot.currentBreakSource != .manual else { return }
        recordCurrentBreak(outcome: .snoozed, now: now)
        let duration = TimeInterval(max(1, minutes) * 60)
        // Push uncompleted attached habits slightly past the snooze so they
        // re-attach when the snoozed break returns instead of firing solo.
        for habitID in snapshot.attachedHabitIDs where !snapshot.completedAttachedHabitIDs.contains(habitID) {
            var state = snapshot.habitStates[habitID] ?? HabitReminderRuntimeState(nextAt: now)
            state.nextAt = max(state.nextAt, now.addingTimeInterval(duration))
            snapshot.habitStates[habitID] = state
        }
        snapshot.phase = .snoozed(kind)
        snapshot.phaseStartedAt = now
        snapshot.deadline = now.addingTimeInterval(duration)
        snapshot.phaseDuration = duration
        resetPauseState()
        snapshot.currentBreakID = nil
        snapshot.currentBreakSource = nil
        snapshot.plannedBreakKind = nil
        snapshot.attachedHabitIDs = []
        snapshot.completedAttachedHabitIDs = []
        delegate?.scheduleEngine(self, didEndBreak: .snoozed)
        delegate?.scheduleEngineDidChangeState(self)
    }

    func snoozeActiveHabitBreak(minutes: Int = HabitCoalescePolicy.snoozeMinutes, now: Date = Date()) {
        guard case .habitResting(let habitID) = snapshot.phase,
              snapshot.currentBreakSource != .manual else { return }
        let snoozeDuration = TimeInterval(max(1, minutes) * 60)
        var state = snapshot.habitStates[habitID] ?? HabitReminderRuntimeState(nextAt: now)
        state.nextAt = now.addingTimeInterval(snoozeDuration)
        state.isSnoozed = true
        snapshot.habitStates[habitID] = state
        restoreWorkAfterHabitBreak(now: now)
        delegate?.scheduleEngine(self, didEndBreak: .snoozed)
        delegate?.scheduleEngineDidChangeState(self)
    }

    func skipActiveHabitBreak(now: Date = Date()) {
        guard case .habitResting(let habitID) = snapshot.phase else { return }
        if snapshot.currentBreakSource != .manual,
           let config = settings.habitConfig(id: habitID) {
            resetHabitClock(habitID: habitID, interval: config.interval, now: now)
        }
        restoreWorkAfterHabitBreak(now: now)
        let outcome: BreakOutcome = snapshot.currentBreakSource == .manual ? .cancelled : .skipped
        delegate?.scheduleEngine(self, didEndBreak: outcome)
        delegate?.scheduleEngineDidChangeState(self)
    }

    func tick(now: Date = Date(), calendar: Calendar = .current) {
        guard snapshot.pauseReasons.isEmpty else {
            delegate?.scheduleEngineDidTick(self)
            return
        }
        guard snapshot.phase != .stopped else {
            delegate?.scheduleEngineDidTick(self)
            return
        }

        switch snapshot.phase {
        case .working:
            if settings.hasCadencePlan {
                if now >= snapshot.deadline {
                    if let kind = snapshot.plannedBreakKind ?? chooseNextScheduledBreak() {
                        beginBreak(kind, source: .scheduled, now: now, calendar: calendar)
                    } else {
                        stopSchedule(now: now)
                    }
                    return
                }
                if let dueHabitID = nextStandaloneDueHabit(now: now, calendar: calendar) {
                    beginHabitBreak(dueHabitID, source: .scheduled, now: now)
                    return
                }
            } else if settings.hasEnabledHabit {
                if let dueHabitID = nextStandaloneDueHabit(now: now, calendar: calendar) {
                    beginHabitBreak(dueHabitID, source: .scheduled, now: now)
                    return
                }
            } else if now >= snapshot.deadline {
                stopSchedule(now: now)
                return
            }
            delegate?.scheduleEngineDidTick(self)

        case .snoozed(let kind):
            if now >= snapshot.deadline {
                beginBreak(kind, source: .snoozed, now: now, calendar: calendar)
                return
            }
            delegate?.scheduleEngineDidTick(self)

        case .resting:
            if now >= snapshot.deadline {
                finishBreak(outcome: .completed, now: now)
                return
            }
            delegate?.scheduleEngineDidTick(self)

        case .habitResting(let habitID):
            if now >= snapshot.deadline {
                finishHabitBreakOnTimer(habitID: habitID, now: now)
                return
            }
            delegate?.scheduleEngineDidTick(self)

        case .stopped:
            break
        }
    }

    private func normalizeRestoredSnapshot(referenceDate: Date) {
        snapshot.scheduledEyeBreaksSinceStand = max(0, snapshot.scheduledEyeBreaksSinceStand)
        if snapshot.recentBreaks.count > 120 {
            snapshot.recentBreaks = Array(snapshot.recentBreaks.suffix(120))
        }
        if snapshot.awayPeriods.count > 60 {
            snapshot.awayPeriods = Array(snapshot.awayPeriods.suffix(60))
        }
        if snapshot.habitRecords.count > 240 {
            snapshot.habitRecords = Array(snapshot.habitRecords.suffix(240))
        }

        for config in settings.habitReminders where snapshot.habitStates[config.id] == nil {
            snapshot.habitStates[config.id] = HabitReminderRuntimeState(
                nextAt: referenceDate.addingTimeInterval(config.interval)
            )
        }

        switch snapshot.phase {
        case .working:
            if snapshot.plannedBreakKind == nil {
                snapshot.plannedBreakKind = chooseNextScheduledBreak()
            }
        case .resting(let kind):
            // Older snapshots did not persist a break identity or source. Treat
            // an already-visible legacy break as the scheduled break for this
            // cycle so relaunching cannot display the same kind a second time.
            if snapshot.currentBreakID == nil {
                snapshot.currentBreakID = UUID()
                snapshot.currentBreakSource = .scheduled
                advanceCadence(for: kind)
            }
            snapshot.plannedBreakKind = nil
        case .habitResting(let habitID):
            if settings.habitConfig(id: habitID) == nil {
                beginWork(now: referenceDate)
            } else if snapshot.currentBreakID == nil {
                snapshot.currentBreakID = UUID()
                snapshot.currentBreakSource = .scheduled
            }
            snapshot.plannedBreakKind = nil
        case .snoozed, .stopped:
            snapshot.plannedBreakKind = nil
        }
    }

    private func syncHabitStates(previous: AppSettings, now: Date) {
        let validIDs = Set(settings.habitReminders.map(\.id))
        snapshot.habitStates = snapshot.habitStates.filter { validIDs.contains($0.key) }

        for config in settings.habitReminders {
            let old = previous.habitConfig(id: config.id)
            if snapshot.habitStates[config.id] == nil {
                snapshot.habitStates[config.id] = HabitReminderRuntimeState(
                    nextAt: now.addingTimeInterval(config.interval)
                )
            } else if let old, (!old.enabled && config.enabled) || old.intervalMinutes != config.intervalMinutes {
                // Re-enabling or changing interval anchors from now so toggling
                // settings does not trigger an unexpected immediate popup.
                var state = snapshot.habitStates[config.id]!
                state.nextAt = now.addingTimeInterval(config.interval)
                state.isSnoozed = false
                snapshot.habitStates[config.id] = state
            }
        }
    }

    private func beginBreak(
        _ kind: BreakKind,
        source: BreakSource,
        now: Date,
        calendar: Calendar = .current
    ) {
        if snapshot.phase.isOverlayActive { return }
        if source == .scheduled {
            advanceCadence(for: kind)
        }
        var duration = settings.duration(for: kind)
        if source != .manual {
            duration += RestDebtPolicy.extraDuration(for: kind, debt: restDebt(now: now, calendar: calendar))
        }
        snapshot.phase = .resting(kind)
        snapshot.phaseStartedAt = now
        snapshot.deadline = now.addingTimeInterval(duration)
        snapshot.phaseDuration = duration
        resetPauseState()
        if source != .snoozed || snapshot.currentContentID == nil {
            snapshot.currentContentID = selectContent(for: kind)?.id
        }
        snapshot.currentBreakID = UUID()
        snapshot.currentBreakSource = source
        snapshot.plannedBreakKind = nil
        snapshot.completedAttachedHabitIDs = []
        snapshot.attachedHabitIDs = source == .manual
            ? []
            : habitsToCoalesce(at: now, calendar: calendar)
        delegate?.scheduleEngine(self, didEnterBreak: kind)
        delegate?.scheduleEngineDidChangeState(self)
    }

    private func beginHabitBreak(_ habitID: String, source: BreakSource, now: Date) {
        guard !snapshot.phase.isOverlayActive,
              let config = settings.habitConfig(id: habitID) else { return }

        // Preserve remaining focus time so a short standalone habit check-in
        // never wipes out a long in-progress work cycle.
        if case .working = snapshot.phase, settings.hasCadencePlan {
            let reference = snapshot.pausedAt ?? now
            snapshot.suspendedWorkRemaining = max(1, snapshot.deadline.timeIntervalSince(reference))
            snapshot.suspendedWorkDuration = snapshot.phaseDuration
        } else {
            snapshot.suspendedWorkRemaining = nil
            snapshot.suspendedWorkDuration = nil
        }

        let duration = config.overlayDuration
        let content = selectHabitContent(for: config)
        var state = snapshot.habitStates[habitID] ?? HabitReminderRuntimeState(nextAt: now.addingTimeInterval(config.interval))
        state.lastContentID = content?.id
        state.isSnoozed = false
        snapshot.habitStates[habitID] = state

        snapshot.phase = .habitResting(habitID)
        snapshot.phaseStartedAt = now
        snapshot.deadline = now.addingTimeInterval(duration)
        snapshot.phaseDuration = duration
        resetPauseState()
        snapshot.currentContentID = content?.id
        snapshot.currentBreakID = UUID()
        snapshot.currentBreakSource = source
        snapshot.attachedHabitIDs = []
        snapshot.completedAttachedHabitIDs = []
        delegate?.scheduleEngine(self, didEnterHabit: habitID)
        delegate?.scheduleEngineDidChangeState(self)
    }

    private func finishHabitBreakOnTimer(habitID: String, now: Date) {
        if let config = settings.habitConfig(id: habitID) {
            appendHabitRecord(habitID: habitID, amount: max(1, config.defaultAmount), at: now)
            resetHabitClock(habitID: habitID, interval: config.interval, now: now)
        }
        restoreWorkAfterHabitBreak(now: now)
        delegate?.scheduleEngine(self, didEndBreak: .completed)
        delegate?.scheduleEngineDidChangeState(self)
    }

    private func restoreWorkAfterHabitBreak(now: Date) {
        if settings.hasCadencePlan,
           let remaining = snapshot.suspendedWorkRemaining,
           let duration = snapshot.suspendedWorkDuration {
            snapshot.phase = .working
            snapshot.phaseStartedAt = now.addingTimeInterval(-(max(0, duration - remaining)))
            snapshot.deadline = now.addingTimeInterval(remaining)
            snapshot.phaseDuration = duration
            resetPauseState()
            snapshot.currentContentID = nil
            snapshot.currentBreakID = nil
            snapshot.currentBreakSource = nil
            snapshot.plannedBreakKind = snapshot.plannedBreakKind ?? chooseNextScheduledBreak()
        } else {
            beginWork(now: now)
        }
        snapshot.suspendedWorkRemaining = nil
        snapshot.suspendedWorkDuration = nil
    }

    private func finishBreak(outcome: BreakOutcome, now: Date) {
        recordCurrentBreak(outcome: outcome, now: now)
        deferUncompletedAttachedHabits(now: now)
        beginWork(now: now)
        delegate?.scheduleEngine(self, didEndBreak: outcome)
        delegate?.scheduleEngineDidChangeState(self)
    }

    private func deferUncompletedAttachedHabits(now: Date) {
        let snooze = TimeInterval(HabitCoalescePolicy.snoozeMinutes * 60)
        for habitID in snapshot.attachedHabitIDs where !snapshot.completedAttachedHabitIDs.contains(habitID) {
            var state = snapshot.habitStates[habitID] ?? HabitReminderRuntimeState(nextAt: now)
            state.nextAt = max(state.nextAt, now.addingTimeInterval(snooze))
            state.isSnoozed = true
            snapshot.habitStates[habitID] = state
        }
        snapshot.attachedHabitIDs = []
        snapshot.completedAttachedHabitIDs = []
    }

    private func beginWork(now: Date) {
        let duration = TimeInterval(max(1, settings.workMinutes) * 60)
        snapshot.phase = .working
        snapshot.phaseStartedAt = now
        snapshot.deadline = now.addingTimeInterval(duration)
        snapshot.phaseDuration = duration
        resetPauseState()
        snapshot.currentContentID = nil
        snapshot.currentBreakID = nil
        snapshot.currentBreakSource = nil
        snapshot.plannedBreakKind = chooseNextScheduledBreak()
        snapshot.attachedHabitIDs = []
        snapshot.completedAttachedHabitIDs = []
        snapshot.suspendedWorkRemaining = nil
        snapshot.suspendedWorkDuration = nil
    }

    private func habitsToCoalesce(at now: Date, calendar: Calendar) -> [String] {
        let cutoff = now.addingTimeInterval(HabitCoalescePolicy.leadWindow)
        return settings.habitReminders.compactMap { config in
            guard config.enabled,
                  !isHabitGoalMet(config.id, now: now, calendar: calendar),
                  let state = snapshot.habitStates[config.id],
                  state.nextAt <= cutoff else { return nil }
            return config.id
        }
    }

    private func nextStandaloneDueHabit(now: Date, calendar: Calendar) -> String? {
        // When eye/stand is active and the next break is close, defer standalone
        // habit popups so they coalesce into that break without back-to-back overlays.
        if settings.hasCadencePlan {
            let untilNextBreak = snapshot.deadline.timeIntervalSince(now)
            if untilNextBreak <= HabitCoalescePolicy.deferWindow {
                return nil
            }
        }
        return settings.habitReminders
            .compactMap { config -> (id: String, nextAt: Date)? in
                guard config.enabled,
                      !isHabitGoalMet(config.id, now: now, calendar: calendar),
                      let state = snapshot.habitStates[config.id],
                      state.nextAt <= now else { return nil }
                return (config.id, state.nextAt)
            }
            .min { $0.nextAt < $1.nextAt }?
            .id
    }

    private func earliestActiveHabit(
        now: Date,
        calendar: Calendar
    ) -> (config: HabitReminderConfig, nextAt: Date)? {
        settings.habitReminders
            .compactMap { config -> (config: HabitReminderConfig, nextAt: Date)? in
                guard config.enabled,
                      !isHabitGoalMet(config.id, now: now, calendar: calendar),
                      let state = snapshot.habitStates[config.id] else { return nil }
                return (config, state.nextAt)
            }
            .min { $0.nextAt < $1.nextAt }
    }

    private func appendHabitRecord(habitID: String, amount: Int, at now: Date) {
        snapshot.habitRecords.append(
            HabitRecord(id: UUID(), habitID: habitID, amount: amount, completedAt: now)
        )
        if snapshot.habitRecords.count > 240 {
            snapshot.habitRecords.removeFirst(snapshot.habitRecords.count - 240)
        }
    }

    private func resetHabitClock(habitID: String, interval: TimeInterval, now: Date) {
        var state = snapshot.habitStates[habitID] ?? HabitReminderRuntimeState(nextAt: now)
        state.nextAt = now.addingTimeInterval(interval)
        state.isSnoozed = false
        snapshot.habitStates[habitID] = state
    }

    private func resetAllHabitClocks(now: Date) {
        for config in settings.habitReminders {
            resetHabitClock(habitID: config.id, interval: config.interval, now: now)
        }
    }

    private func shiftHabitDeadlines(by delta: TimeInterval) {
        for key in Array(snapshot.habitStates.keys) {
            snapshot.habitStates[key]?.nextAt.addTimeInterval(delta)
        }
    }

    /// Drops any in-progress pause without crediting it: the schedule moved on
    /// (a break started or ended, or the schedule stopped) while paused.
    private func resetPauseState() {
        snapshot.pauseReasons = []
        snapshot.pausedAt = nil
        snapshot.awayStartedAt = nil
    }

    /// Closes the current away span. Only spans long enough to count as real
    /// rest are kept; shorter ones (a quick lock, a short idle) are dropped.
    private func recordAwayPeriod(endingAt now: Date) {
        guard let startedAt = snapshot.awayStartedAt else { return }
        snapshot.awayStartedAt = nil
        guard now.timeIntervalSince(startedAt) >= RestDebtPolicy.awayCreditThreshold else { return }
        snapshot.awayPeriods.append(AwayPeriod(startedAt: startedAt, endedAt: now))
        if snapshot.awayPeriods.count > 60 {
            snapshot.awayPeriods.removeFirst(snapshot.awayPeriods.count - 60)
        }
    }

    private func recordCurrentBreak(outcome: BreakOutcome, now: Date) {
        guard case .resting(let kind) = snapshot.phase,
              let id = snapshot.currentBreakID else { return }
        let elapsed = min(
            snapshot.phaseDuration,
            max(0, now.timeIntervalSince(snapshot.phaseStartedAt))
        )
        snapshot.recentBreaks.append(BreakRecord(
            id: id,
            kind: kind,
            source: snapshot.currentBreakSource ?? .manual,
            startedAt: snapshot.phaseStartedAt,
            endedAt: now,
            plannedDuration: snapshot.phaseDuration,
            presentedDuration: elapsed,
            outcome: outcome
        ))
        if snapshot.recentBreaks.count > 120 {
            snapshot.recentBreaks.removeFirst(snapshot.recentBreaks.count - 120)
        }
    }

    private func chooseNextScheduledBreak() -> BreakKind? {
        if !settings.eyeEnabled && !settings.standEnabled { return nil }
        guard settings.standEnabled else { return settings.eyeEnabled ? .eye : nil }
        guard settings.eyeEnabled else { return .stand }
        let threshold = max(1, settings.standAfterEyeBreaks)
        return snapshot.scheduledEyeBreaksSinceStand >= threshold ? .stand : .eye
    }

    private func advanceCadence(for kind: BreakKind) {
        switch kind {
        case .eye:
            snapshot.scheduledEyeBreaksSinceStand += 1
        case .stand:
            snapshot.scheduledEyeBreaksSinceStand = 0
        }
    }

    private func selectContent(for kind: BreakKind) -> BreakContent? {
        let values = settings.contents(for: kind)
        guard !values.isEmpty else { return nil }
        if values.count == 1 { return values[0] }
        let alternatives = values.filter { $0.id != snapshot.currentContentID }
        return alternatives.randomElement() ?? values.randomElement()
    }

    private func selectHabitContent(for config: HabitReminderConfig) -> BreakContent? {
        let values = config.enabledContents()
        guard !values.isEmpty else { return nil }
        if values.count == 1 { return values[0] }
        let previousID = snapshot.habitStates[config.id]?.lastContentID
        let alternatives = values.filter { $0.id != previousID }
        return alternatives.randomElement() ?? values.randomElement()
    }

    private func currentContent() -> BreakContent? {
        switch snapshot.phase {
        case .resting(let kind), .snoozed(let kind):
            let values = settings.contents(for: kind)
            return values.first { $0.id == snapshot.currentContentID } ?? values.first
        case .habitResting(let habitID):
            let values = settings.contents(for: .habit(habitID))
            return values.first { $0.id == snapshot.currentContentID } ?? values.first
        case .working, .stopped:
            return nil
        }
    }
}
