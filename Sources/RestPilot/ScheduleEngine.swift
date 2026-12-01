import Combine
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
final class ScheduleEngine: ObservableObject {
    weak var delegate: ScheduleEngineDelegate?

    @Published private(set) var settings: AppSettings
    @Published private(set) var snapshot: ScheduleSnapshot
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
        let reference: Date
        if case .resting = snapshot.phase {
            // System away does not freeze an active eye/stand break; only manual pause does.
            reference = snapshot.pauseReasons.contains(.manual) ? (snapshot.pausedAt ?? now) : now
        } else {
            reference = snapshot.pausedAt ?? now
        }

        // When eye and stand are both disabled, let the main countdown follow
        // the earliest enabled habit reminder that still has goal remaining.
        if case .working = snapshot.phase, !settings.hasCadencePlan {
            if let nextHabit = earliestActiveHabit(now: reference, calendar: calendar) {
                return ScheduleViewState(
                    phase: .working,
                    remaining: max(0, nextHabit.nextAt.timeIntervalSince(reference)),
                    duration: nextHabit.config.interval,
                    pauseReasons: snapshot.pauseReasons,
                    manualPauseUntil: snapshot.manualPauseUntil,
                    content: nil,
                    primaryHabitID: nextHabit.config.id
                )
            }
            return ScheduleViewState(
                phase: .working,
                remaining: 0,
                duration: 0,
                pauseReasons: snapshot.pauseReasons,
                manualPauseUntil: snapshot.manualPauseUntil,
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
        case .habitResting:
            duration = snapshot.phaseDuration > 0 ? snapshot.phaseDuration : HabitSpacingPolicy.unattendedTimeout
        }
        return ScheduleViewState(
            phase: snapshot.phase,
            remaining: max(0, snapshot.deadline.timeIntervalSince(reference)),
            duration: duration,
            pauseReasons: snapshot.pauseReasons,
            manualPauseUntil: snapshot.manualPauseUntil,
            content: currentContent()
        )
    }

    /// Returns the lightweight pre-break notice during the final lead window
    /// before an automatic or snoozed eye/stand break.
    func activePreBreakNotice(now: Date = Date(), calendar: Calendar = .current) -> PreBreakNotice? {
        guard settings.showPreBreakNotice,
              settings.hasCadencePlan,
              snapshot.pauseReasons.isEmpty else { return nil }

        let kind: BreakKind
        switch snapshot.phase {
        case .working:
            guard let next = nextScheduledBreakKind() else { return nil }
            kind = next
        case .snoozed(let snoozedKind):
            kind = snoozedKind
        case .resting, .habitResting, .stopped:
            return nil
        }

        let remaining = snapshot.deadline.timeIntervalSince(now)
        guard remaining > 0, remaining <= PreBreakNoticePolicy.leadSeconds else { return nil }

        let debt = restDebt(now: now, calendar: calendar)
        let extra = RestDebtPolicy.extraDuration(for: kind, debt: debt)
        let totalDuration = settings.duration(for: kind) + extra
        return PreBreakNotice(
            kind: kind,
            remaining: remaining,
            breakDuration: totalDuration,
            extendedBy: extra,
            restDebt: debt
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
        return BreakSession(
            id: id,
            kind: kind,
            source: snapshot.currentBreakSource ?? .manual,
            startedAt: snapshot.phaseStartedAt,
            content: currentContent() ?? BreakContent(text: fallback),
            restDebt: restDebt(now: now),
            extendedBy: max(0, snapshot.phaseDuration - settings.duration(for: kind))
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
        let reference: Date
        if case .resting = snapshot.phase {
            reference = snapshot.pauseReasons.contains(.manual) ? (snapshot.pausedAt ?? now) : now
        } else {
            reference = snapshot.pausedAt ?? now
        }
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

    private enum DebtEventKind {
        case delta(TimeInterval)
        case clear

        var tieBreakOrder: Int {
            switch self {
            case .delta: return 0
            case .clear: return 1
            }
        }
    }

    /// Rest owed today, in seconds. Skipping adds the unshown portion; finished
    /// or partial rest pays it down in chronological order; extended away spans
    /// (>= 30 min, e.g. lunch or nap) clear earlier debt. Never goes negative.
    func restDebt(now: Date = Date(), calendar: Calendar = .current) -> TimeInterval {
        guard settings.strengthenSkipReminders else { return 0 }
        var events: [(at: Date, kind: DebtEventKind)] = []
        for record in snapshot.recentBreaks where calendar.isDate(record.endedAt, inSameDayAs: now) {
            switch record.outcome {
            case .skipped:
                events.append((record.endedAt, .delta(record.plannedDuration - record.presentedDuration)))
            case .completed, .cancelled:
                events.append((record.endedAt, .delta(-record.presentedDuration)))
            case .snoozed:
                break
            }
        }
        for away in snapshot.awayPeriods
        where calendar.isDate(away.endedAt, inSameDayAs: now) && away.duration >= RestDebtPolicy.debtClearThreshold {
            events.append((away.endedAt, .clear))
        }
        events.sort { lhs, rhs in
            if lhs.at != rhs.at { return lhs.at < rhs.at }
            return lhs.kind.tieBreakOrder < rhs.kind.tieBreakOrder
        }
        return events.reduce(into: TimeInterval(0)) { debt, event in
            switch event.kind {
            case .delta(let delta):
                debt = max(0, debt + delta)
            case .clear:
                debt = 0
            }
        }
    }

    func setPaused(
        _ paused: Bool,
        reason: PauseReason,
        now: Date = Date(),
        idleElapsed: TimeInterval = 0
    ) {
        if reason == .manual {
            handleManualPause(paused, now: now)
            return
        }
        handleSystemAway(paused, reason: reason, now: now, idleElapsed: idleElapsed)
    }

    func pauseFor(minutes: Int, now: Date = Date()) {
        guard settings.hasAnyPlan else { return }
        if snapshot.phase == .stopped {
            beginWork(now: now)
            resetAllHabitClocks(now: now)
        }
        let duration = TimeInterval(max(1, minutes) * 60)
        if !snapshot.pauseReasons.contains(.manual) {
            snapshot.pauseReasons.insert(.manual)
            if snapshot.pausedAt == nil {
                snapshot.pausedAt = now
            }
        }
        snapshot.manualPauseUntil = now.addingTimeInterval(duration)
        delegate?.scheduleEngineDidChangeState(self)
    }

    func toggleManualPause(now: Date = Date()) {
        guard settings.hasAnyPlan else { return }
        if snapshot.phase == .stopped {
            resetWork(now: now)
            return
        }
        setPaused(!snapshot.pauseReasons.contains(.manual), reason: .manual, now: now)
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

    /// Delays the active or upcoming eye/stand break.
    func snoozeUpcomingBreak(minutes: Int = 5, now: Date = Date()) {
        switch snapshot.phase {
        case .resting:
            snoozeCurrentBreak(minutes: minutes, now: now)
        case .working, .snoozed:
            guard settings.hasCadencePlan,
                  snapshot.pauseReasons.isEmpty,
                  let kind = nextScheduledBreakKind() else { return }
            let extra = TimeInterval(max(1, minutes) * 60)
            let remaining = snapshot.deadline.timeIntervalSince(now)
            if remaining <= PreBreakNoticePolicy.leadSeconds {
                // Advance cadence once when transitioning an upcoming scheduled
                // work cycle into snoozed so repeated snoozes keep the same slot
                // and completing the snoozed break advances normally.
                if case .working = snapshot.phase {
                    advanceCadence(for: kind)
                }
                snapshot.phase = .snoozed(kind)
                snapshot.phaseStartedAt = now
                snapshot.deadline = now.addingTimeInterval(extra)
                snapshot.phaseDuration = extra
                resetPauseState()
                snapshot.plannedBreakKind = nil
            } else {
                snapshot.deadline = snapshot.deadline.addingTimeInterval(extra)
                snapshot.phaseDuration += extra
            }
            delegate?.scheduleEngineDidChangeState(self)
        case .habitResting, .stopped:
            break
        }
    }

    /// Skips the active or upcoming eye/stand break and logs its owed rest debt.
    func skipUpcomingBreak(now: Date = Date(), calendar: Calendar = .current) {
        switch snapshot.phase {
        case .resting:
            if snapshot.currentBreakSource == .manual {
                endManualBreak(now: now)
            } else {
                skipBreak(now: now)
            }
        case .working, .snoozed:
            guard settings.hasCadencePlan,
                  snapshot.pauseReasons.isEmpty,
                  let kind = nextScheduledBreakKind() else { return }
            let isInNoticeWindow = snapshot.deadline.timeIntervalSince(now) <= PreBreakNoticePolicy.leadSeconds
            let source: BreakSource = snapshot.phase == .working ? .scheduled : .snoozed
            if source == .scheduled {
                advanceCadence(for: kind)
            }
            let planned = settings.duration(for: kind)
                + RestDebtPolicy.extraDuration(for: kind, debt: restDebt(now: now, calendar: calendar))
            appendBreakRecord(BreakRecord(
                id: UUID(),
                kind: kind,
                source: source,
                startedAt: now,
                endedAt: now,
                plannedDuration: planned,
                presentedDuration: 0,
                outcome: .skipped
            ))
            if isInNoticeWindow {
                snapshot.lastRestEndedAt = now
                ensureHabitQuietGap(after: now, gap: effectiveGapAfterRest())
            }
            beginWork(now: now)
            delegate?.scheduleEngineDidChangeState(self)
        case .habitResting, .stopped:
            break
        }
    }

    /// Logs one check-in amount for a habit and resets its independent cooldown clock.
    /// When `sessionID` is provided (from a full-screen overlay), validates that
    /// the session is still active so rapid double-clicks during fade-out cannot
    /// double-log intake.
    func recordHabitCompletion(
        _ habitID: String,
        amount: Int? = nil,
        sessionID: UUID? = nil,
        now: Date = Date()
    ) {
        if let sessionID {
            guard case .habitResting(let activeHabitID) = snapshot.phase,
                  activeHabitID == habitID,
                  snapshot.currentBreakID == sessionID else { return }
        }
        guard let config = settings.habitConfig(id: habitID) else { return }
        let resolvedAmount = max(1, amount ?? config.defaultAmount)
        appendHabitRecord(habitID: habitID, amount: resolvedAmount, at: now)
        resetHabitClock(habitID: habitID, interval: config.interval, now: now)

        if case .habitResting(let activeHabitID) = snapshot.phase, activeHabitID == habitID {
            restoreWorkAfterHabitBreak(now: now, ensureBuffer: true)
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
        snapshot.phase = .snoozed(kind)
        snapshot.phaseStartedAt = now
        snapshot.deadline = now.addingTimeInterval(duration)
        snapshot.phaseDuration = duration
        resetPauseState()
        snapshot.currentBreakID = nil
        snapshot.currentBreakSource = nil
        snapshot.plannedBreakKind = nil
        delegate?.scheduleEngine(self, didEndBreak: .snoozed)
        delegate?.scheduleEngineDidChangeState(self)
    }

    func snoozeActiveHabitBreak(minutes: Int = HabitSpacingPolicy.snoozeMinutes, now: Date = Date()) {
        guard case .habitResting(let habitID) = snapshot.phase,
              snapshot.currentBreakSource != .manual else { return }
        let snoozeDuration = TimeInterval(max(1, minutes) * 60)
        var state = snapshot.habitStates[habitID] ?? HabitReminderRuntimeState(nextAt: now)
        state.nextAt = now.addingTimeInterval(snoozeDuration)
        state.isSnoozed = true
        snapshot.habitStates[habitID] = state
        restoreWorkAfterHabitBreak(now: now, ensureBuffer: true)
        delegate?.scheduleEngine(self, didEndBreak: .snoozed)
        delegate?.scheduleEngineDidChangeState(self)
    }

    func skipActiveHabitBreak(now: Date = Date()) {
        guard case .habitResting(let habitID) = snapshot.phase else { return }
        if snapshot.currentBreakSource != .manual,
           let config = settings.habitConfig(id: habitID) {
            resetHabitClock(habitID: habitID, interval: config.interval, now: now)
        }
        restoreWorkAfterHabitBreak(now: now, ensureBuffer: true)
        let outcome: BreakOutcome = snapshot.currentBreakSource == .manual ? .cancelled : .skipped
        delegate?.scheduleEngine(self, didEndBreak: outcome)
        delegate?.scheduleEngineDidChangeState(self)
    }

    func tick(now: Date = Date(), calendar: Calendar = .current) {
        if snapshot.pauseReasons.contains(.manual),
           let until = snapshot.manualPauseUntil,
           now >= until {
            snapshot.manualPauseUntil = nil
            // Resume at the scheduled `until` timestamp so relaunch downtime
            // past `until` is not erroneously added onto deadlines.
            handleManualPause(false, now: until)
        }

        guard snapshot.phase != .stopped else {
            delegate?.scheduleEngineDidTick(self)
            return
        }

        // Active eye/stand breaks keep counting down on wall time during system
        // away (lock/sleep/idle) and only pause on explicit manual pause.
        if case .resting = snapshot.phase {
            if snapshot.pauseReasons.contains(.manual) {
                delegate?.scheduleEngineDidTick(self)
                return
            }
            if now >= snapshot.deadline {
                completeRestAtDeadline(now: now)
                return
            }
            delegate?.scheduleEngineDidTick(self)
            return
        }

        guard snapshot.pauseReasons.isEmpty else {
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

        case .habitResting(let habitID):
            if now >= snapshot.deadline {
                dismissUnattendedHabitBreak(habitID: habitID, now: now)
                return
            }
            delegate?.scheduleEngineDidTick(self)

        case .resting, .stopped:
            break
        }
    }

    // MARK: - Pause & Away Semantics

    private var activeSystemAwayReasons: Set<PauseReason> {
        snapshot.pauseReasons.subtracting([.manual])
    }

    private var isRestingPhase: Bool {
        if case .resting = snapshot.phase { return true }
        return false
    }

    private func handleManualPause(_ paused: Bool, now: Date) {
        if paused {
            guard snapshot.pauseReasons.insert(.manual).inserted else { return }
            if snapshot.pausedAt == nil { snapshot.pausedAt = now }
        } else {
            snapshot.manualPauseUntil = nil
            guard snapshot.pauseReasons.remove(.manual) != nil else { return }
            if (snapshot.pauseReasons.isEmpty || isRestingPhase), let pausedAt = snapshot.pausedAt {
                let delta = max(0, now.timeIntervalSince(pausedAt))
                snapshot.deadline = snapshot.deadline.addingTimeInterval(delta)
                shiftHabitDeadlines(by: delta)
                snapshot.pausedAt = nil
            }
        }
        delegate?.scheduleEngineDidChangeState(self)
    }

    private func handleSystemAway(
        _ away: Bool,
        reason: PauseReason,
        now: Date,
        idleElapsed: TimeInterval
    ) {
        switch snapshot.phase {
        case .stopped:
            if !away {
                snapshot.pauseReasons.remove(reason)
            }
            return

        case .resting:
            handleAwayDuringRest(away, reason: reason, now: now, idleElapsed: idleElapsed)

        case .habitResting(let habitID):
            handleAwayDuringHabit(away, habitID: habitID, reason: reason, now: now, idleElapsed: idleElapsed)

        case .working, .snoozed:
            handleAwayDuringWork(away, reason: reason, now: now, idleElapsed: idleElapsed)
        }
    }

    /// Eye/stand breaks keep counting down on real wall time during lock, sleep
    /// or idle. Active system away reasons are preserved so if the break ends
    /// while the user is still away, the following work cycle stays paused until
    /// every away reason clears.
    private func handleAwayDuringRest(
        _ away: Bool,
        reason: PauseReason,
        now: Date,
        idleElapsed: TimeInterval
    ) {
        if away {
            guard snapshot.pauseReasons.insert(reason).inserted else { return }
            if snapshot.awayStartedAt == nil {
                snapshot.awayStartedAt = now.addingTimeInterval(-max(0, idleElapsed))
            }
            delegate?.scheduleEngineDidChangeState(self)
            return
        }

        guard snapshot.pauseReasons.remove(reason) != nil else { return }

        // If another system away reason (e.g. still locked after wake) remains,
        // wait until the user actually returns; settle the break into paused work
        // if it already elapsed in the meantime.
        if !activeSystemAwayReasons.isEmpty {
            if !snapshot.pauseReasons.contains(.manual), now >= snapshot.deadline {
                completeRestAtDeadline(now: now)
                return
            }
            delegate?.scheduleEngineDidChangeState(self)
            return
        }

        // All system away reasons have cleared.
        if !snapshot.pauseReasons.contains(.manual), now >= snapshot.deadline {
            let awayStart = snapshot.awayStartedAt
            let breakEndAt = snapshot.deadline
            recordCurrentBreak(outcome: .completed, now: breakEndAt)
            snapshot.lastRestEndedAt = now
            if let awayStart {
                let awayDuration = max(0, now.timeIntervalSince(awayStart))
                if awayDuration >= RestDebtPolicy.debtClearThreshold {
                    appendAwayPeriod(AwayPeriod(startedAt: awayStart, endedAt: now))
                    snapshot.scheduledEyeBreaksSinceStand = 0
                }
                if awayDuration >= RestDebtPolicy.workResetThreshold {
                    shiftHabitDeadlines(by: awayDuration)
                }
            }
            ensureHabitQuietGap(after: now, gap: effectiveGapAfterRest())
            beginWork(now: now)
            delegate?.scheduleEngine(self, didEndBreak: .cancelled)
            delegate?.scheduleEngineDidChangeState(self)
        } else {
            // Returned before the break ended (or manual pause held the break).
            snapshot.awayStartedAt = nil
            delegate?.scheduleEngineDidChangeState(self)
        }
    }

    /// Settles an active eye/stand break that has reached its deadline.
    /// When system away reasons are still active (e.g. Mac remained awake while
    /// locked), preserves those reasons and enters paused `.working` so the
    /// schedule does not tick behind the lock screen and unlock settles cleanly.
    private func completeRestAtDeadline(now: Date) {
        let carriedSystemAway = activeSystemAwayReasons
        if carriedSystemAway.isEmpty {
            finishBreak(outcome: .completed, now: now)
            return
        }

        let carriedAwayStart = snapshot.awayStartedAt
        let breakEndAt = snapshot.deadline
        recordCurrentBreak(outcome: .completed, now: breakEndAt)
        snapshot.lastRestEndedAt = breakEndAt
        ensureHabitQuietGap(after: breakEndAt, gap: effectiveGapAfterRest())
        beginWork(now: breakEndAt)
        snapshot.pauseReasons = carriedSystemAway
        snapshot.pausedAt = breakEndAt
        snapshot.awayStartedAt = carriedAwayStart ?? breakEndAt
        // Dismiss overlay silently without playing a chime behind the lock screen.
        delegate?.scheduleEngine(self, didEndBreak: .cancelled)
        delegate?.scheduleEngineDidChangeState(self)
    }

    /// Locking, sleeping or going idle during a standalone water overlay closes
    /// it quietly without logging intake so unconsumed water is never auto-logged.
    private func handleAwayDuringHabit(
        _ away: Bool,
        habitID: String,
        reason: PauseReason,
        now: Date,
        idleElapsed: TimeInterval
    ) {
        guard away else {
            snapshot.pauseReasons.remove(reason)
            return
        }
        if snapshot.currentBreakSource != .manual {
            let deferMinutes = reason == .idle
                ? HabitSpacingPolicy.snoozeMinutes
                : HabitSpacingPolicy.lockDeferMinutes
            var state = snapshot.habitStates[habitID] ?? HabitReminderRuntimeState(nextAt: now)
            state.nextAt = max(state.nextAt, now.addingTimeInterval(TimeInterval(deferMinutes * 60)))
            state.isSnoozed = true
            snapshot.habitStates[habitID] = state
        }

        restoreWorkAfterHabitBreak(now: now, ensureBuffer: false)
        delegate?.scheduleEngine(self, didEndBreak: .cancelled)

        snapshot.pauseReasons.insert(reason)
        if snapshot.pausedAt == nil {
            snapshot.pausedAt = now
        }
        if snapshot.awayStartedAt == nil {
            snapshot.awayStartedAt = now.addingTimeInterval(-max(0, idleElapsed))
        }
        delegate?.scheduleEngineDidChangeState(self)
    }

    private func handleAwayDuringWork(
        _ away: Bool,
        reason: PauseReason,
        now: Date,
        idleElapsed: TimeInterval
    ) {
        if away {
            guard snapshot.pauseReasons.insert(reason).inserted else { return }
            if snapshot.pausedAt == nil { snapshot.pausedAt = now }
            if snapshot.awayStartedAt == nil {
                snapshot.awayStartedAt = now.addingTimeInterval(-max(0, idleElapsed))
            }
            delegate?.scheduleEngineDidChangeState(self)
            return
        }

        guard snapshot.pauseReasons.remove(reason) != nil else { return }
        if activeSystemAwayReasons.isEmpty {
            let awayStart = snapshot.awayStartedAt
            snapshot.awayStartedAt = nil
            let awayDuration = awayStart.map { max(0, now.timeIntervalSince($0)) } ?? 0

            if awayDuration >= RestDebtPolicy.debtClearThreshold, let awayStart {
                appendAwayPeriod(AwayPeriod(startedAt: awayStart, endedAt: now))
                snapshot.scheduledEyeBreaksSinceStand = 0
                if snapshot.pauseReasons.isEmpty {
                    let shift = snapshot.pausedAt.map { max(0, now.timeIntervalSince($0)) } ?? awayDuration
                    shiftHabitDeadlines(by: shift)
                    ensureHabitQuietGap(after: now, gap: effectiveGapAfterRest())
                    beginWork(now: now)
                }
            } else if awayDuration >= RestDebtPolicy.workResetThreshold {
                // Short away (>= 5 min, < 30 min): natural rest resets the focus
                // countdown without clearing earlier rest debt.
                if snapshot.pauseReasons.isEmpty {
                    let shift = snapshot.pausedAt.map { max(0, now.timeIntervalSince($0)) } ?? awayDuration
                    shiftHabitDeadlines(by: shift)
                    ensureHabitQuietGap(after: now, gap: effectiveGapAfterRest())
                    beginWork(now: now)
                }
            } else if snapshot.pauseReasons.isEmpty, let pausedAt = snapshot.pausedAt {
                let delta = max(0, now.timeIntervalSince(pausedAt))
                snapshot.deadline = snapshot.deadline.addingTimeInterval(delta)
                shiftHabitDeadlines(by: delta)
                snapshot.pausedAt = nil
            }
        }
        delegate?.scheduleEngineDidChangeState(self)
    }

    // MARK: - Internal Transitions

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
            let chosen = selectNextContent(for: kind)
            snapshot.currentContentID = chosen?.id
            if let id = chosen?.id {
                snapshot.lastBreakContentIDs[kind.rawValue] = id
            }
        }
        snapshot.currentBreakID = UUID()
        snapshot.currentBreakSource = source
        snapshot.plannedBreakKind = nil
        delegate?.scheduleEngine(self, didEnterBreak: kind)
        delegate?.scheduleEngineDidChangeState(self)
    }

    private func beginHabitBreak(_ habitID: String, source: BreakSource, now: Date) {
        guard !snapshot.phase.isOverlayActive,
              let config = settings.habitConfig(id: habitID) else { return }

        if case .working = snapshot.phase, settings.hasCadencePlan {
            let reference = snapshot.pausedAt ?? now
            snapshot.suspendedWorkRemaining = max(1, snapshot.deadline.timeIntervalSince(reference))
            snapshot.suspendedWorkDuration = snapshot.phaseDuration
        } else {
            snapshot.suspendedWorkRemaining = nil
            snapshot.suspendedWorkDuration = nil
        }

        let timeout = HabitSpacingPolicy.unattendedTimeout
        let content = selectNextHabitContent(for: config)
        var state = snapshot.habitStates[habitID] ?? HabitReminderRuntimeState(nextAt: now.addingTimeInterval(config.interval))
        state.lastContentID = content?.id
        state.isSnoozed = false
        snapshot.habitStates[habitID] = state

        snapshot.phase = .habitResting(habitID)
        snapshot.phaseStartedAt = now
        snapshot.deadline = now.addingTimeInterval(timeout)
        snapshot.phaseDuration = timeout
        resetPauseState()
        snapshot.currentContentID = content?.id
        snapshot.currentBreakID = UUID()
        snapshot.currentBreakSource = source
        delegate?.scheduleEngine(self, didEnterHabit: habitID)
        delegate?.scheduleEngineDidChangeState(self)
    }

    /// Dismisses an unattended water overlay after timeout without logging intake.
    private func dismissUnattendedHabitBreak(habitID: String, now: Date) {
        if snapshot.currentBreakSource != .manual {
            var state = snapshot.habitStates[habitID] ?? HabitReminderRuntimeState(nextAt: now)
            state.nextAt = now.addingTimeInterval(TimeInterval(HabitSpacingPolicy.snoozeMinutes * 60))
            state.isSnoozed = true
            snapshot.habitStates[habitID] = state
        }
        restoreWorkAfterHabitBreak(now: now, ensureBuffer: true)
        delegate?.scheduleEngine(self, didEndBreak: .cancelled)
        delegate?.scheduleEngineDidChangeState(self)
    }

    private func restoreWorkAfterHabitBreak(now: Date, ensureBuffer: Bool) {
        if settings.hasCadencePlan,
           let remaining = snapshot.suspendedWorkRemaining,
           let duration = snapshot.suspendedWorkDuration {
            let buffer = effectivePostHabitWorkBuffer(forWorkDuration: duration)
            let adjustedRemaining = ensureBuffer ? max(remaining, buffer) : remaining
            let adjustedDuration = max(duration, adjustedRemaining)
            snapshot.phase = .working
            snapshot.phaseStartedAt = now.addingTimeInterval(-(max(0, adjustedDuration - adjustedRemaining)))
            snapshot.deadline = now.addingTimeInterval(adjustedRemaining)
            snapshot.phaseDuration = adjustedDuration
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
        snapshot.lastRestEndedAt = now
        ensureHabitQuietGap(after: now, gap: effectiveGapAfterRest())
        beginWork(now: now)
        delegate?.scheduleEngine(self, didEndBreak: outcome)
        delegate?.scheduleEngineDidChangeState(self)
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
        snapshot.suspendedWorkRemaining = nil
        snapshot.suspendedWorkDuration = nil
    }

    /// Adaptive spacing windows guarantee that short work intervals (<= 7 min)
    /// always retain a non-empty slot for standalone hydration overlays while
    /// standard work intervals (>= 8 min) keep the full 5 min / 2 min spacing.
    private func effectiveLeadBeforeRest() -> TimeInterval {
        let workDuration = TimeInterval(max(1, settings.workMinutes) * 60)
        return min(HabitSpacingPolicy.minLeadBeforeRest, workDuration * 0.25)
    }

    private func effectiveGapAfterRest() -> TimeInterval {
        let workDuration = TimeInterval(max(1, settings.workMinutes) * 60)
        let lead = effectiveLeadBeforeRest()
        let minimumWindow = min(60, workDuration * 0.5)
        return min(HabitSpacingPolicy.minGapAfterRest, max(0, workDuration - lead - minimumWindow))
    }

    private func effectivePostHabitWorkBuffer(forWorkDuration duration: TimeInterval) -> TimeInterval {
        min(HabitSpacingPolicy.postHabitWorkBuffer, max(15, duration * 0.25))
    }

    /// Finds the next standalone due habit while enforcing spacing around
    /// eye/stand breaks so hydration always opens as its own full-screen overlay
    /// without firing back-to-back against a rest break.
    private func nextStandaloneDueHabit(now: Date, calendar: Calendar) -> String? {
        if settings.hasCadencePlan {
            let gapAfterRest = effectiveGapAfterRest()
            if let lastRestEnd = snapshot.lastRestEndedAt {
                let earliestAllowed = lastRestEnd.addingTimeInterval(gapAfterRest)
                if now < earliestAllowed {
                    deferDueHabits(until: earliestAllowed, now: now, calendar: calendar)
                    return nil
                }
            }
            let untilNextBreak = snapshot.deadline.timeIntervalSince(now)
            if untilNextBreak <= effectiveLeadBeforeRest() {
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

    private func deferDueHabits(until target: Date, now: Date, calendar: Calendar) {
        for config in settings.habitReminders {
            guard config.enabled,
                  !isHabitGoalMet(config.id, now: now, calendar: calendar),
                  var state = snapshot.habitStates[config.id],
                  state.nextAt <= now else { continue }
            state.nextAt = max(state.nextAt, target)
            snapshot.habitStates[config.id] = state
        }
    }

    private func ensureHabitQuietGap(after now: Date, gap: TimeInterval) {
        let earliest = now.addingTimeInterval(gap)
        for config in settings.habitReminders where config.enabled {
            guard var state = snapshot.habitStates[config.id], state.nextAt < earliest else { continue }
            state.nextAt = earliest
            snapshot.habitStates[config.id] = state
        }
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

    private func resetPauseState() {
        snapshot.pauseReasons = []
        snapshot.pausedAt = nil
        snapshot.manualPauseUntil = nil
        snapshot.awayStartedAt = nil
    }

    private func appendAwayPeriod(_ period: AwayPeriod) {
        snapshot.awayPeriods.append(period)
        if snapshot.awayPeriods.count > 60 {
            snapshot.awayPeriods.removeFirst(snapshot.awayPeriods.count - 60)
        }
    }

    private func appendBreakRecord(_ record: BreakRecord) {
        snapshot.recentBreaks.append(record)
        if snapshot.recentBreaks.count > 120 {
            snapshot.recentBreaks.removeFirst(snapshot.recentBreaks.count - 120)
        }
    }

    private func recordCurrentBreak(outcome: BreakOutcome, now: Date) {
        guard case .resting(let kind) = snapshot.phase,
              let id = snapshot.currentBreakID else { return }
        let elapsed = min(
            snapshot.phaseDuration,
            max(0, now.timeIntervalSince(snapshot.phaseStartedAt))
        )
        appendBreakRecord(BreakRecord(
            id: id,
            kind: kind,
            source: snapshot.currentBreakSource ?? .manual,
            startedAt: snapshot.phaseStartedAt,
            endedAt: now,
            plannedDuration: snapshot.phaseDuration,
            presentedDuration: elapsed,
            outcome: outcome
        ))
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

    private func selectNextContent(for kind: BreakKind) -> BreakContent? {
        let values = settings.contents(for: kind)
        guard !values.isEmpty else { return nil }
        let previousID = snapshot.lastBreakContentIDs[kind.rawValue]
        if let previousID, let idx = values.firstIndex(where: { $0.id == previousID }) {
            return values[(idx + 1) % values.count]
        }
        return values[0]
    }

    private func selectNextHabitContent(for config: HabitReminderConfig) -> BreakContent? {
        let values = config.enabledContents()
        guard !values.isEmpty else { return nil }
        let previousID = snapshot.habitStates[config.id]?.lastContentID
        if let previousID, let idx = values.firstIndex(where: { $0.id == previousID }) {
            return values[(idx + 1) % values.count]
        }
        return values[0]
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
