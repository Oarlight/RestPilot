import Foundation
import AppKit
import SwiftUI
import Testing
@testable import RestPilot

@MainActor
@Test func pauseExtendsDeadlineByPausedDuration() {
    let start = Date(timeIntervalSince1970: 1_000)
    let engine = ScheduleEngine(settings: .default, now: start)
    let originalDeadline = engine.snapshot.deadline

    engine.setPaused(true, reason: .manual, now: start.addingTimeInterval(10))
    engine.setPaused(false, reason: .manual, now: start.addingTimeInterval(40))

    #expect(engine.snapshot.deadline == originalDeadline.addingTimeInterval(30))
}

@MainActor
@Test func overlappingPauseReasonsResumeOnlyAfterAllClear() {
    let start = Date(timeIntervalSince1970: 2_000)
    let engine = ScheduleEngine(settings: .default, now: start)

    engine.setPaused(true, reason: .idle, now: start.addingTimeInterval(10))
    engine.setPaused(true, reason: .screenLocked, now: start.addingTimeInterval(20))
    engine.setPaused(false, reason: .idle, now: start.addingTimeInterval(30))
    #expect(engine.snapshot.pausedAt != nil)
    engine.setPaused(false, reason: .screenLocked, now: start.addingTimeInterval(50))

    #expect(engine.snapshot.pausedAt == nil)
    #expect(engine.snapshot.pauseReasons.isEmpty)
    #expect(engine.snapshot.deadline == start.addingTimeInterval(20 * 60 + 40))
}

@MainActor
@Test func workDeadlineStartsEyeBreak() {
    var settings = AppSettings.default
    settings.workMinutes = 1
    let start = Date(timeIntervalSince1970: 3_000)
    let engine = ScheduleEngine(settings: settings, now: start)

    engine.tick(now: start.addingTimeInterval(61))

    #expect(engine.snapshot.phase == .resting(.eye))
}

@MainActor
@Test func standBreakAfterConfiguredEyeBreakCount() {
    var settings = AppSettings.default
    settings.standAfterEyeBreaks = 1
    settings.eyeBreakSeconds = 5
    let start = Date(timeIntervalSince1970: 4_000)
    let engine = ScheduleEngine(settings: settings, now: start)

    engine.tick(now: engine.snapshot.deadline.addingTimeInterval(1))
    #expect(engine.snapshot.phase == .resting(.eye))
    engine.tick(now: engine.snapshot.deadline.addingTimeInterval(1))
    engine.tick(now: engine.snapshot.deadline.addingTimeInterval(1))

    #expect(engine.snapshot.phase == .resting(.stand))
}

@MainActor
@Test func standBreakResetsScheduledEyeBreakCadence() {
    var settings = AppSettings.default
    settings.standAfterEyeBreaks = 1
    settings.eyeBreakSeconds = 5
    settings.standBreakMinutes = 1
    let start = Date(timeIntervalSince1970: 5_000)
    let engine = ScheduleEngine(settings: settings, now: start)

    engine.tick(now: engine.snapshot.deadline.addingTimeInterval(1))
    engine.tick(now: engine.snapshot.deadline.addingTimeInterval(1))
    engine.tick(now: engine.snapshot.deadline.addingTimeInterval(1))
    #expect(engine.snapshot.phase == .resting(.stand))
    engine.tick(now: engine.snapshot.deadline.addingTimeInterval(1))

    #expect(engine.snapshot.phase == .working)
    #expect(engine.snapshot.scheduledEyeBreaksSinceStand == 0)
    #expect(engine.nextScheduledBreakKind() == .eye)
}

@MainActor
@Test func configuredTwoEyeBreaksProducesEyeEyeStandWithoutExtraEyeBreak() {
    var settings = AppSettings.default
    settings.workMinutes = 1
    settings.eyeBreakSeconds = 5
    settings.standAfterEyeBreaks = 2
    settings.standBreakMinutes = 1
    let engine = ScheduleEngine(settings: settings, now: Date(timeIntervalSince1970: 5_500))
    var observed: [BreakKind] = []

    for _ in 0..<3 {
        engine.tick(now: engine.snapshot.deadline.addingTimeInterval(1))
        guard case .resting(let kind) = engine.snapshot.phase else {
            Issue.record("工作周期结束后没有进入休息")
            return
        }
        observed.append(kind)
        engine.tick(now: engine.snapshot.deadline.addingTimeInterval(1))
        #expect(engine.snapshot.phase == .working)
    }

    #expect(observed == [.eye, .eye, .stand])
}

@MainActor
@Test func plannedStandBreakSurvivesRelaunchAfterSecondEyeBreak() throws {
    var settings = AppSettings.default
    settings.workMinutes = 1
    settings.eyeBreakSeconds = 5
    settings.standAfterEyeBreaks = 2
    let engine = ScheduleEngine(settings: settings, now: Date(timeIntervalSince1970: 5_600))

    for _ in 0..<2 {
        engine.tick(now: engine.snapshot.deadline.addingTimeInterval(1))
        #expect(engine.snapshot.phase == .resting(.eye))
        engine.tick(now: engine.snapshot.deadline.addingTimeInterval(1))
    }
    #expect(engine.nextScheduledBreakKind() == .stand)

    let data = try JSONEncoder().encode(engine.snapshot)
    let restoredSnapshot = try JSONDecoder().decode(ScheduleSnapshot.self, from: data)
    let restored = ScheduleEngine(settings: settings, snapshot: restoredSnapshot)
    restored.tick(now: restored.snapshot.deadline.addingTimeInterval(1))

    #expect(restored.snapshot.phase == .resting(.stand))
}

@MainActor
@Test func skippedBreakIsRecordedButStillAdvancesScheduledCadence() {
    var settings = AppSettings.default
    settings.workMinutes = 1
    settings.eyeBreakSeconds = 20
    settings.standAfterEyeBreaks = 2
    let start = Date(timeIntervalSince1970: 5_700)
    let engine = ScheduleEngine(settings: settings, now: start)

    engine.tick(now: engine.snapshot.deadline.addingTimeInterval(1))
    let firstSkipAt = engine.snapshot.phaseStartedAt.addingTimeInterval(2)
    engine.skipBreak(now: firstSkipAt)
    #expect(engine.restDebt(now: firstSkipAt) == 18)
    #expect(engine.nextScheduledBreakKind() == .eye)

    engine.tick(now: engine.snapshot.deadline.addingTimeInterval(1))
    let secondSkipAt = engine.snapshot.phaseStartedAt.addingTimeInterval(2)
    engine.skipBreak(now: secondSkipAt)

    #expect(engine.restDebt(now: secondSkipAt) == 36)
    #expect(engine.nextScheduledBreakKind() == .stand)
    #expect(engine.todaySummary(now: secondSkipAt).skipped == 2)

    engine.tick(now: engine.snapshot.deadline.addingTimeInterval(1))
    #expect(engine.snapshot.phase == .resting(.stand))
}

@MainActor
@Test func manualBreakDoesNotAdvanceAutomaticStandCadence() {
    var settings = AppSettings.default
    settings.standAfterEyeBreaks = 1
    settings.eyeBreakSeconds = 5
    let start = Date(timeIntervalSince1970: 5_900)
    let engine = ScheduleEngine(settings: settings, now: start)

    engine.startBreak(.eye, now: start)
    engine.tick(now: engine.snapshot.deadline.addingTimeInterval(1))

    #expect(engine.snapshot.scheduledEyeBreaksSinceStand == 0)
    #expect(engine.nextScheduledBreakKind() == .eye)
    #expect(engine.snapshot.recentBreaks.last?.source == .manual)
}

@MainActor
@Test func snoozedBreakReturnsAsSameKindWithoutAdvancingCadenceTwice() {
    var settings = AppSettings.default
    settings.workMinutes = 1
    settings.eyeBreakSeconds = 5
    settings.standAfterEyeBreaks = 2
    settings.strengthenSkipReminders = false
    let engine = ScheduleEngine(settings: settings, now: Date(timeIntervalSince1970: 6_100))

    engine.tick(now: engine.snapshot.deadline.addingTimeInterval(1))
    #expect(engine.snapshot.scheduledEyeBreaksSinceStand == 1)
    #expect(engine.activeBreakSession()?.allowsSnooze == true)
    #expect(engine.restDebt(now: engine.snapshot.phaseStartedAt) == 0)
    let snoozeAt = engine.snapshot.phaseStartedAt.addingTimeInterval(1)
    engine.snoozeCurrentBreak(minutes: 5, now: snoozeAt)

    #expect(engine.snapshot.phase == .snoozed(.eye))
    #expect(engine.snapshot.deadline == snoozeAt.addingTimeInterval(5 * 60))
    #expect(engine.snapshot.recentBreaks.last?.outcome == .snoozed)
    let repeatedBreakAt = engine.snapshot.deadline.addingTimeInterval(1)
    engine.tick(now: repeatedBreakAt)

    #expect(engine.snapshot.phase == .resting(.eye))
    #expect(engine.snapshot.currentBreakSource == .snoozed)
    #expect(engine.snapshot.scheduledEyeBreaksSinceStand == 1)
    let completedAt = engine.snapshot.deadline.addingTimeInterval(1)
    engine.tick(now: completedAt)

    #expect(engine.snapshot.phase == .working)
    #expect(engine.snapshot.phaseStartedAt == completedAt)
    #expect(engine.snapshot.deadline == completedAt.addingTimeInterval(60))
    #expect(engine.nextScheduledBreakKind() == .eye)
}

/// A skipped 5-minute stand break shown for 90 seconds owes the remaining
/// 210 seconds; the partial rest is credited automatically.
@MainActor
@Test func partialStandBreakOwesOnlyTheUnshownRemainder() {
    var settings = AppSettings.default
    settings.workMinutes = 1
    settings.eyeEnabled = false
    settings.standBreakMinutes = 5
    let engine = ScheduleEngine(settings: settings, now: Date(timeIntervalSince1970: 6_300))

    engine.tick(now: engine.snapshot.deadline.addingTimeInterval(1))
    #expect(engine.snapshot.phase == .resting(.stand))
    let skippedAt = engine.snapshot.phaseStartedAt.addingTimeInterval(90)
    engine.skipBreak(now: skippedAt)

    #expect(engine.restDebt(now: skippedAt) == 210)
}

/// Completing a short eye break pays the debt down by its length instead of
/// clearing a much larger skipped stand break. Just under five minutes owed
/// already earns the first 20-second extension, which is paid back too.
@MainActor
@Test func completedBreakPaysDebtWithoutClearingIt() {
    var settings = AppSettings.default
    settings.workMinutes = 1
    settings.eyeBreakSeconds = 20
    settings.standAfterEyeBreaks = 1
    settings.standBreakMinutes = 5
    let engine = ScheduleEngine(
        settings: settings,
        snapshot: ScheduleSnapshot(
            phase: .working,
            phaseStartedAt: Date(timeIntervalSince1970: 6_400),
            deadline: Date(timeIntervalSince1970: 6_460),
            phaseDuration: 60,
            scheduledEyeBreaksSinceStand: 1
        )
    )

    engine.tick(now: engine.snapshot.deadline.addingTimeInterval(1))
    #expect(engine.snapshot.phase == .resting(.stand))
    let skippedAt = engine.snapshot.phaseStartedAt.addingTimeInterval(2)
    engine.skipBreak(now: skippedAt)
    #expect(engine.restDebt(now: skippedAt) == 298)

    engine.tick(now: engine.snapshot.deadline.addingTimeInterval(1))
    #expect(engine.snapshot.phase == .resting(.eye))
    #expect(engine.snapshot.phaseDuration == 40)
    let completedAt = engine.snapshot.deadline.addingTimeInterval(1)
    engine.tick(now: completedAt)

    #expect(engine.restDebt(now: completedAt) == 258)
}

@MainActor
@Test func restTakenWithoutDebtIsNotBanked() {
    var settings = AppSettings.default
    settings.workMinutes = 1
    settings.eyeBreakSeconds = 20
    let engine = ScheduleEngine(settings: settings, now: Date(timeIntervalSince1970: 6_500))

    engine.tick(now: engine.snapshot.deadline.addingTimeInterval(1))
    engine.tick(now: engine.snapshot.deadline.addingTimeInterval(1))
    #expect(engine.restDebt(now: engine.snapshot.phaseStartedAt) == 0)

    engine.tick(now: engine.snapshot.deadline.addingTimeInterval(1))
    let skippedAt = engine.snapshot.phaseStartedAt.addingTimeInterval(2)
    engine.skipBreak(now: skippedAt)

    #expect(engine.restDebt(now: skippedAt) == 18)
}

@MainActor
@Test func longAwayPeriodPaysDebtButShortOrManualPauseDoesNot() {
    var settings = AppSettings.default
    settings.workMinutes = 1
    settings.eyeEnabled = false
    settings.standBreakMinutes = 5
    let engine = ScheduleEngine(settings: settings, now: Date(timeIntervalSince1970: 6_600))

    engine.tick(now: engine.snapshot.deadline.addingTimeInterval(1))
    let skippedAt = engine.snapshot.phaseStartedAt.addingTimeInterval(2)
    engine.skipBreak(now: skippedAt)
    #expect(engine.restDebt(now: skippedAt) == 298)

    let shortAwayAt = skippedAt.addingTimeInterval(10)
    engine.setPaused(true, reason: .screenLocked, now: shortAwayAt)
    engine.setPaused(false, reason: .screenLocked, now: shortAwayAt.addingTimeInterval(10 * 60))
    #expect(engine.snapshot.awayPeriods.isEmpty)
    #expect(engine.snapshot.phase == .working)
    #expect(engine.snapshot.phaseDuration == 60)
    #expect(engine.restDebt(now: shortAwayAt.addingTimeInterval(10 * 60)) == 298)

    let manualPauseAt = shortAwayAt.addingTimeInterval(11 * 60)
    engine.setPaused(true, reason: .manual, now: manualPauseAt)
    engine.setPaused(false, reason: .manual, now: manualPauseAt.addingTimeInterval(35 * 60))
    #expect(engine.snapshot.awayPeriods.isEmpty)
    #expect(engine.restDebt(now: manualPauseAt.addingTimeInterval(35 * 60)) == 298)

    let longAwayAt = manualPauseAt.addingTimeInterval(36 * 60)
    engine.setPaused(true, reason: .idle, now: longAwayAt)
    let backAt = longAwayAt.addingTimeInterval(35 * 60)
    engine.setPaused(false, reason: .idle, now: backAt)

    #expect(engine.snapshot.awayPeriods == [AwayPeriod(startedAt: longAwayAt, endedAt: backAt)])
    #expect(engine.snapshot.phaseDuration == 60)
    #expect(engine.restDebt(now: backAt) == 0)
}

@MainActor
@Test func debtExtendsAutomaticBreaksWithinCapsButNotManualOnes() {
    var settings = AppSettings.default
    settings.workMinutes = 1
    settings.eyeBreakSeconds = 20
    settings.standAfterEyeBreaks = 1
    settings.standBreakMinutes = 5
    let start = Date(timeIntervalSince1970: 7_100)
    // Two skipped stand breaks earlier today: about ten minutes owed.
    let skipped = (0..<2).map { index in
        BreakRecord(
            id: UUID(),
            kind: .stand,
            source: .scheduled,
            startedAt: start.addingTimeInterval(Double(index) * 600 - 1_300),
            endedAt: start.addingTimeInterval(Double(index) * 600 - 1_298),
            plannedDuration: 300,
            presentedDuration: 2,
            outcome: .skipped
        )
    }
    let engine = ScheduleEngine(
        settings: settings,
        snapshot: ScheduleSnapshot(
            phase: .working,
            phaseStartedAt: start,
            deadline: start.addingTimeInterval(60),
            phaseDuration: 60,
            recentBreaks: skipped
        )
    )
    #expect(engine.restDebt(now: start) == 596)

    engine.tick(now: engine.snapshot.deadline.addingTimeInterval(1))
    #expect(engine.snapshot.phase == .resting(.eye))
    #expect(engine.snapshot.phaseDuration == 20 + 20)
    let session = engine.activeBreakSession(now: engine.snapshot.phaseStartedAt)
    #expect(session?.restDebt == 596)
    #expect(session?.extendedBy == 20)
    engine.tick(now: engine.snapshot.deadline.addingTimeInterval(1))
    #expect(engine.restDebt(now: engine.snapshot.phaseStartedAt) == 556)

    engine.startBreak(.stand, now: engine.snapshot.phaseStartedAt.addingTimeInterval(5))
    #expect(engine.snapshot.phaseDuration == 300)
    #expect(engine.activeBreakSession()?.extendedBy == 0)
}

@MainActor
@Test func disablingRestDebtRemovesExtensionAndReminder() {
    var settings = AppSettings.default
    settings.workMinutes = 1
    settings.eyeBreakSeconds = 20
    settings.strengthenSkipReminders = false
    let start = Date(timeIntervalSince1970: 7_200)
    let engine = ScheduleEngine(
        settings: settings,
        snapshot: ScheduleSnapshot(
            phase: .working,
            phaseStartedAt: start,
            deadline: start.addingTimeInterval(60),
            phaseDuration: 60,
            recentBreaks: [BreakRecord(
                id: UUID(),
                kind: .stand,
                source: .scheduled,
                startedAt: start.addingTimeInterval(-700),
                endedAt: start.addingTimeInterval(-698),
                plannedDuration: 300,
                presentedDuration: 2,
                outcome: .skipped
            )]
        )
    )

    #expect(engine.restDebt(now: start) == 0)
    engine.tick(now: engine.snapshot.deadline.addingTimeInterval(1))

    #expect(engine.snapshot.phaseDuration == 20)
    #expect(engine.activeBreakSession()?.extendedBy == 0)
}

@Test func restDebtPolicyStepsAreCapped() {
    #expect(RestDebtPolicy.extraDuration(for: .eye, debt: 2 * 60) == 0)
    #expect(RestDebtPolicy.extraDuration(for: .eye, debt: 3 * 60) == 20)
    #expect(RestDebtPolicy.extraDuration(for: .eye, debt: 45 * 60) == 40)
    #expect(RestDebtPolicy.extraDuration(for: .stand, debt: 9 * 60) == 0)
    #expect(RestDebtPolicy.extraDuration(for: .stand, debt: 10 * 60) == 60)
    #expect(RestDebtPolicy.extraDuration(for: .stand, debt: 60 * 60) == 120)
    #expect(formattedRestDebt(18) == "18 秒")
    #expect(formattedRestDebt(59.4) == "59 秒")
    #expect(formattedRestDebt(59.6) == "1 分钟")
    #expect(formattedRestDebt(298) == "5 分钟")
    #expect(formattedRestDebt(23 * 60 + 40) == "24 分钟")
}

@MainActor
@Test func snoozeDoesNotChangeDebtAndLaterSkipAddsToIt() {
    var settings = AppSettings.default
    settings.workMinutes = 1
    settings.eyeBreakSeconds = 5
    settings.standAfterEyeBreaks = 10
    let start = Date(timeIntervalSince1970: 100_000)
    let engine = ScheduleEngine(settings: settings, now: start)

    for _ in 0..<2 {
        engine.tick(now: engine.snapshot.deadline.addingTimeInterval(1))
        engine.skipBreak(now: engine.snapshot.phaseStartedAt.addingTimeInterval(1))
    }
    let secondSkipAt = engine.snapshot.phaseStartedAt
    #expect(engine.restDebt(now: secondSkipAt) == 8)

    engine.tick(now: engine.snapshot.deadline.addingTimeInterval(1))
    let snoozedAt = engine.snapshot.phaseStartedAt.addingTimeInterval(1)
    engine.snoozeCurrentBreak(minutes: 5, now: snoozedAt)
    #expect(engine.restDebt(now: snoozedAt) == 8)

    engine.tick(now: engine.snapshot.deadline.addingTimeInterval(1))
    let thirdSkipAt = engine.snapshot.phaseStartedAt.addingTimeInterval(1)
    engine.skipBreak(now: thirdSkipAt)
    #expect(engine.restDebt(now: thirdSkipAt) == 12)
}

@MainActor
@Test func restDebtDoesNotCarryIntoNextDay() {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(secondsFromGMT: 0)!
    var settings = AppSettings.default
    settings.workMinutes = 1
    settings.eyeBreakSeconds = 5
    settings.standAfterEyeBreaks = 10
    let firstDay = Date(timeIntervalSince1970: 100_000)
    let secondDay = firstDay.addingTimeInterval(24 * 60 * 60)
    let engine = ScheduleEngine(settings: settings, now: firstDay)

    for _ in 0..<2 {
        engine.tick(now: engine.snapshot.deadline.addingTimeInterval(1))
        engine.skipBreak(now: engine.snapshot.phaseStartedAt.addingTimeInterval(1))
    }
    let firstDayCheckAt = engine.snapshot.phaseStartedAt

    #expect(engine.restDebt(now: firstDayCheckAt, calendar: calendar) == 8)
    #expect(engine.restDebt(now: secondDay, calendar: calendar) == 0)

    let secondDayEngine = ScheduleEngine(
        settings: settings,
        snapshot: ScheduleSnapshot(
            phase: .working,
            phaseStartedAt: secondDay,
            deadline: secondDay.addingTimeInterval(60),
            phaseDuration: 60,
            scheduledEyeBreaksSinceStand: engine.snapshot.scheduledEyeBreaksSinceStand,
            recentBreaks: engine.snapshot.recentBreaks
        )
    )
    secondDayEngine.tick(now: secondDayEngine.snapshot.deadline.addingTimeInterval(1))
    let secondDaySkipAt = secondDayEngine.snapshot.phaseStartedAt.addingTimeInterval(1)
    secondDayEngine.skipBreak(now: secondDaySkipAt)
    #expect(secondDayEngine.restDebt(now: secondDaySkipAt, calendar: calendar) == 4)
}

@MainActor
@Test func manualBreakCanOnlyEndAndItsRestPaysDebt() {
    let start = Date(timeIntervalSince1970: 200_000)
    let engine = ScheduleEngine(settings: .default, now: start)

    engine.startBreak(.eye, now: start)
    #expect(engine.activeBreakSession()?.allowsSnooze == false)

    engine.snoozeCurrentBreak(minutes: 5, now: start.addingTimeInterval(1))
    #expect(engine.snapshot.phase == .resting(.eye))
    #expect(engine.snapshot.recentBreaks.isEmpty)

    engine.skipBreak(now: start.addingTimeInterval(2))
    #expect(engine.snapshot.phase == .resting(.eye))
    #expect(engine.snapshot.recentBreaks.isEmpty)

    engine.endManualBreak(now: start.addingTimeInterval(3))
    #expect(engine.snapshot.phase == .working)
    #expect(engine.snapshot.recentBreaks.last?.source == .manual)
    #expect(engine.snapshot.recentBreaks.last?.outcome == .cancelled)
    #expect(engine.restDebt(now: start.addingTimeInterval(3)) == 0)
}

@MainActor
@Test func manualRestPaysDownExistingDebt() {
    var settings = AppSettings.default
    settings.workMinutes = 1
    settings.eyeEnabled = false
    settings.standBreakMinutes = 5
    let engine = ScheduleEngine(settings: settings, now: Date(timeIntervalSince1970: 210_000))

    engine.tick(now: engine.snapshot.deadline.addingTimeInterval(1))
    let skippedAt = engine.snapshot.phaseStartedAt.addingTimeInterval(2)
    engine.skipBreak(now: skippedAt)
    #expect(engine.restDebt(now: skippedAt) == 298)

    engine.startBreak(.stand, now: skippedAt.addingTimeInterval(60))
    let endedAt = skippedAt.addingTimeInterval(60 + 100)
    engine.endManualBreak(now: endedAt)

    #expect(engine.restDebt(now: endedAt) == 198)
}

@Test func overlayActionLayoutStaysSeparatedOnConnectedDisplays() throws {
    for height: CGFloat in [1_080, 1_117, 1_152] {
        let positions = BreakPresentationLayout.positions(
            containerHeight: height,
            contentHeight: 631,
            actionHeight: OverlayActionControlSize.regular.height
        )
        let actionCenter = try #require(positions.actionCenterY)
        let halfAction = OverlayActionControlSize.regular.height / 2
        let visibleGap = actionCenter - halfAction - (positions.contentCenterY + 315.5)

        #expect(visibleGap >= 64)
        #expect(actionCenter + halfAction <= height - 72)
    }
}

@Test func compactOverlayPreviewUsesExplicitLegibleControlMetrics() throws {
    let positions = BreakPresentationLayout.positions(
        containerHeight: 360,
        contentHeight: 188,
        actionHeight: OverlayActionControlSize.compact.height
    )
    let actionCenter = try #require(positions.actionCenterY)
    let visibleGap = actionCenter
        - OverlayActionControlSize.compact.height / 2
        - (positions.contentCenterY + 94)

    #expect(visibleGap >= 32)
    #expect(OverlayActionControlSize.compact.fontSize == 13)
    #expect(OverlayActionControlSize.regular.fontSize == 15)
    #expect(OverlayActionControlSize.regular.height == 44)
}

@MainActor
@Test func overlayRendersAtConnectedDisplaySizes() throws {
    let displaySizes: [(name: String, size: CGSize)] = [
        ("laptop", CGSize(width: 1_728, height: 1_117)),
        ("external-1080p", CGSize(width: 1_920, height: 1_080)),
        ("external-2k", CGSize(width: 2_048, height: 1_152))
    ]
    let outputDirectory = ProcessInfo.processInfo.environment[
        "RESTPILOT_VISUAL_OUTPUT_DIR"
    ]

    if let outputDirectory {
        try FileManager.default.createDirectory(
            atPath: outputDirectory,
            withIntermediateDirectories: true
        )
    }

    for display in displaySizes {
        let settings = AppSettings.default
        // One display also shows the rest-debt line so that state is covered.
        let owesRest = display.name == "laptop"
        let view = ZStack {
            OverlayBackground(settings: settings, backgroundPath: nil)
            BreakPresentation(
                eyebrow: "眼睛休息",
                time: owesRest ? "00:26" : "00:20",
                progress: owesRest ? 0.65 : 1,
                content: BreakContent(text: "看看远处，让眼睛放松一下"),
                settings: settings,
                hasBackgroundImage: false,
                reminderMessage: owesRest ? "今天还欠 23 分钟休息 · 这次延长 20 秒" : nil,
                snoozeAction: {},
                secondaryTitle: "跳过",
                secondaryAction: {}
            )
        }
        .frame(width: display.size.width, height: display.size.height)

        let image = try renderAppKitSnapshot(view, size: display.size)

        #expect(image.size == display.size)

        if let outputDirectory {
            let output = URL(fileURLWithPath: outputDirectory)
                .appendingPathComponent("\(display.name).png")
            try writePNG(image, to: output)
        }
    }

    // Photo backgrounds switch the whole presentation to light text. Bundle
    // resources are missing under `swift test`, so read the repo copy.
    let photo = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent()
        .deletingLastPathComponent()
        .deletingLastPathComponent()
        .appendingPathComponent("Resources/Backgrounds/lake.jpg")
    if FileManager.default.fileExists(atPath: photo.path) {
        var settings = AppSettings.default
        settings.backgroundMode = .fixed
        let size = CGSize(width: 1_728, height: 1_117)
        let view = ZStack {
            OverlayBackground(settings: settings, backgroundPath: photo.path)
            BreakPresentation(
                eyebrow: "站立休息",
                time: "04:12",
                progress: 0.84,
                content: BreakContent(text: "站起来走一走"),
                settings: settings,
                hasBackgroundImage: true,
                reminderMessage: nil,
                snoozeAction: {},
                secondaryTitle: "跳过",
                secondaryAction: {}
            )
        }
        .frame(width: size.width, height: size.height)

        let image = try renderAppKitSnapshot(view, size: size)
        #expect(image.size == size)

        if let outputDirectory {
            try writePNG(
                image,
                to: URL(fileURLWithPath: outputDirectory).appendingPathComponent("photo-background.png")
            )
        }
    }
}

@MainActor
@Test func settingsSemanticStatesRenderInLightAndDarkModes() throws {
    let outputDirectory = ProcessInfo.processInfo.environment[
        "RESTPILOT_VISUAL_OUTPUT_DIR"
    ]

    if let outputDirectory {
        try FileManager.default.createDirectory(
            atPath: outputDirectory,
            withIntermediateDirectories: true
        )
    }

    var disabledPlans = AppSettings.default
    disabledPlans.eyeEnabled = false
    disabledPlans.standEnabled = false
    disabledPlans.waterReminder.enabled = false
    disabledPlans.strengthenSkipReminders = false

    var mixedAppearance = AppSettings.default
    mixedAppearance.backgroundMode = .none
    mixedAppearance.showOnAllDisplays = true
    mixedAppearance.showSkipButton = false
    mixedAppearance.fadeInOverlay = true
    mixedAppearance.showCountdown = false
    mixedAppearance.showTimeInMenuBar = true
    mixedAppearance.playSoundWhenBreakEnds = false

    var mixedGeneral = AppSettings.default
    mixedGeneral.launchAtLogin = false
    mixedGeneral.pauseWhenLocked = true
    mixedGeneral.pauseWhenIdle = false

    var mixedContent = AppSettings.default
    mixedContent.eyeContents = [
        BreakContent(text: "看看远处，让眼睛放松一下"),
        BreakContent(text: "闭上眼睛，做三次缓慢呼吸", isEnabled: false)
    ]

    var waterFocused = AppSettings.default
    waterFocused.eyeEnabled = false
    waterFocused.standEnabled = false
    waterFocused.waterReminder.enabled = true

    let variants: [(
        name: String,
        settings: AppSettings,
        selection: SettingsSection,
        colorScheme: ColorScheme,
        size: CGSize
    )] = [
        (
            "settings-plans-enabled-light",
            .default,
            .plans,
            .light,
            SettingsWindowMetrics.defaultSize
        ),
        (
            "settings-water-cups-light",
            waterFocused,
            .plans,
            .light,
            CGSize(width: 820, height: 680)
        ),
        (
            "settings-plans-disabled-dark",
            disabledPlans,
            .plans,
            .dark,
            CGSize(width: 940, height: 720)
        ),
        (
            "settings-general-mixed-light",
            mixedGeneral,
            .general,
            .light,
            CGSize(width: 800, height: 560)
        ),
        (
            "settings-appearance-mixed-dark",
            mixedAppearance,
            .appearance,
            .dark,
            CGSize(width: 800, height: 560)
        ),
        (
            "settings-content-mixed-light",
            mixedContent,
            .content,
            .light,
            SettingsWindowMetrics.defaultSize
        )
    ]

    for variant in variants {
        let view = PreferencesView(
            settings: variant.settings,
            initialSelection: variant.selection,
            onSave: { _ in },
            onPreview: { _, _ in }
        )
        .environment(\.colorScheme, variant.colorScheme)
        .frame(width: variant.size.width, height: variant.size.height)

        let image = try renderAppKitSnapshot(view, size: variant.size)

        #expect(image.size == variant.size)

        if let outputDirectory {
            let output = URL(fileURLWithPath: outputDirectory)
                .appendingPathComponent("\(variant.name).png")
            try writePNG(image, to: output)
        }
    }
}

/// Content wider than the window is centred by SwiftUI, which pushes the
/// sidebar past the left edge and the page past the right one. At the
/// narrowest window both edges must show nothing but the window ground.
@MainActor
@Test func settingsPagesStayInsideTheNarrowestWindow() throws {
    var rich = AppSettings.default
    rich.backgroundMode = .fixed
    rich.pauseWhenIdle = true
    rich.eyeContents = [
        BreakContent(text: "看看二十英尺外的东西，慢慢眨几次眼睛，让睫状肌彻底放松下来再回来"),
        BreakContent(text: "闭上眼睛，做三次缓慢呼吸", isEnabled: false)
    ]
    let size = CGSize(
        width: SettingsWindowMetrics.minWidth,
        height: SettingsWindowMetrics.minHeight
    )

    for section in SettingsSection.allCases {
        let view = PreferencesView(
            settings: rich,
            initialSelection: section,
            onSave: { _ in },
            onPreview: { _, _ in }
        )
        .environment(\.colorScheme, .light)
        .frame(width: size.width, height: size.height)
        let image = try renderAppKitSnapshot(view, size: size)
        let bitmap = try #require(image.representations.first as? NSBitmapImageRep)

        #expect(
            edgeStripIsUniform(bitmap, leading: true),
            "\(section.rawValue) is clipped at the left edge"
        )
        #expect(
            edgeStripIsUniform(bitmap, leading: false),
            "\(section.rawValue) is clipped at the right edge"
        )
    }
}

/// True when the outermost 4pt column on one side has a single colour.
private func edgeStripIsUniform(_ bitmap: NSBitmapImageRep, leading: Bool) -> Bool {
    let scale = max(1, bitmap.pixelsWide / Int(bitmap.size.width))
    let strip = 4 * scale
    let columns = leading
        ? Array(0..<strip)
        : Array((bitmap.pixelsWide - strip)..<bitmap.pixelsWide)
    guard let reference = bitmap.colorAt(x: columns[0], y: 0)?.usingColorSpace(.sRGB) else {
        return false
    }
    for y in stride(from: 0, to: bitmap.pixelsHigh, by: 2) {
        for x in columns {
            guard let color = bitmap.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) else { return false }
            let distance = abs(color.redComponent - reference.redComponent)
                + abs(color.greenComponent - reference.greenComponent)
                + abs(color.blueComponent - reference.blueComponent)
            if distance > 0.03 { return false }
        }
    }
    return true
}

@MainActor
@Test func menuPopoverSemanticStatusesRender() throws {
    let outputDirectory = ProcessInfo.processInfo.environment[
        "RESTPILOT_VISUAL_OUTPUT_DIR"
    ]
    if let outputDirectory {
        try FileManager.default.createDirectory(
            atPath: outputDirectory,
            withIntermediateDirectories: true
        )
    }

    let now = Date()
    let running = ScheduleEngine(
        settings: .default,
        now: now.addingTimeInterval(-5 * 60)
    )
    running.recordHabitCompletion(BuiltInHabitID.water, amount: 150, now: now.addingTimeInterval(-12 * 60))
    running.recordHabitCompletion(BuiltInHabitID.water, amount: 250, now: now.addingTimeInterval(-6 * 60))
    running.recordHabitCompletion(BuiltInHabitID.water, amount: 350, now: now.addingTimeInterval(-2 * 60))
    let paused = ScheduleEngine(settings: .default, now: now)
    paused.setPaused(true, reason: .manual, now: now)

    var shortCycle = AppSettings.default
    shortCycle.workMinutes = 1
    let snoozed = ScheduleEngine(
        settings: shortCycle,
        now: now.addingTimeInterval(-61)
    )
    snoozed.tick(now: now)
    snoozed.snoozeCurrentBreak(minutes: 5, now: now)

    let stopped = ScheduleEngine(settings: .default, now: now)
    stopped.stopSchedule(now: now)

    let variants: [(name: String, engine: ScheduleEngine)] = [
        ("menu-running", running),
        ("menu-paused", paused),
        ("menu-snoozed", snoozed),
        ("menu-stopped", stopped)
    ]

    var measuredHeights: [String: CGFloat] = [:]
    for variant in variants {
        let content = MenuPopoverView(
            engine: variant.engine,
            settings: variant.engine.settings,
            openSettings: {}
        )
        .environment(\.colorScheme, .light)

        let measureHost = NSHostingView(rootView: content)
        measureHost.layoutSubtreeIfNeeded()
        let fitted = measureHost.fittingSize
        let size = CGSize(
            width: MenuPopoverMetrics.width,
            height: max(200, ceil(fitted.height))
        )
        measuredHeights[variant.name] = size.height

        let view = content.frame(width: size.width, height: size.height)
        let image = try renderAppKitSnapshot(view, size: size)
        #expect(image.size == size)

        if let outputDirectory {
            let output = URL(fileURLWithPath: outputDirectory)
                .appendingPathComponent("\(variant.name).png")
            try writePNG(image, to: output)
        }
    }

    #expect((measuredHeights["menu-running"] ?? 0) > (measuredHeights["menu-stopped"] ?? 0))
}

@MainActor
@Test func disablingAllPlansStopsAtDeadline() {
    var settings = AppSettings.default
    settings.eyeEnabled = false
    settings.standEnabled = false
    settings.waterReminder.enabled = false
    settings.workMinutes = 1
    let start = Date(timeIntervalSince1970: 6_000)
    let engine = ScheduleEngine(settings: settings, now: start)

    engine.tick(now: start.addingTimeInterval(61))

    #expect(engine.snapshot.phase == .stopped)
}

@MainActor
@Test func startingFromStoppedBeginsFreshWorkCycle() {
    let start = Date(timeIntervalSince1970: 7_000)
    let engine = ScheduleEngine(settings: .default, now: start)
    engine.stopSchedule(now: start)

    engine.toggleManualPause()

    #expect(engine.snapshot.phase == .working)
    #expect(engine.snapshot.phaseDuration == 20 * 60)
}

@MainActor
@Test func currentCycleKeepsOriginalDurationAfterSettingsChange() {
    let start = Date(timeIntervalSince1970: 8_000)
    let engine = ScheduleEngine(settings: .default, now: start)
    var changed = AppSettings.default
    changed.workMinutes = 45

    engine.updateSettings(changed)

    #expect(engine.viewState(now: start).duration == 20 * 60)
    #expect(engine.snapshot.deadline == start.addingTimeInterval(20 * 60))
}

@Test func defaultPresentationUsesCalmLightIntegratedLayout() {
    let settings = AppSettings.default

    #expect(settings.backgroundMode == .none)
    #expect(settings.resolvedBackgroundPath() == nil)
    #expect(settings.overlayLayout == .minimal)
    #expect(settings.fadeInOverlay)
    #expect(settings.strengthenSkipReminders)
}

@Test func legacySnapshotMigratesCompletedEyeBreakCountIntoScheduledCadence() throws {
    let original = ScheduleSnapshot(scheduledEyeBreaksSinceStand: 2)
    let encoded = try JSONEncoder().encode(original)
    var object = try #require(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
    object.removeValue(forKey: "scheduledEyeBreaksSinceStand")
    object["completedEyeBreaks"] = 2
    let legacyData = try JSONSerialization.data(withJSONObject: object)

    let migrated = try JSONDecoder().decode(ScheduleSnapshot.self, from: legacyData)

    #expect(migrated.scheduledEyeBreaksSinceStand == 2)
}

@Test func snapshotWithoutAwayPeriodsDecodesAndRoundTripsThem() throws {
    let original = ScheduleSnapshot()
    let encoded = try JSONEncoder().encode(original)
    var object = try #require(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
    object.removeValue(forKey: "awayPeriods")
    object.removeValue(forKey: "awayStartedAt")
    let legacyData = try JSONSerialization.data(withJSONObject: object)
    let legacy = try JSONDecoder().decode(ScheduleSnapshot.self, from: legacyData)
    #expect(legacy.awayPeriods.isEmpty)
    #expect(legacy.awayStartedAt == nil)

    let away = AwayPeriod(
        startedAt: Date(timeIntervalSince1970: 300_000),
        endedAt: Date(timeIntervalSince1970: 301_000)
    )
    let withAway = ScheduleSnapshot(awayPeriods: [away], awayStartedAt: Date(timeIntervalSince1970: 302_000))
    let restored = try JSONDecoder().decode(ScheduleSnapshot.self, from: JSONEncoder().encode(withAway))
    #expect(restored.awayPeriods == [away])
    #expect(restored.awayStartedAt == Date(timeIntervalSince1970: 302_000))
}

@Test func legacyExplicitBackgroundSelectionRemainsFixed() {
    var settings = AppSettings.default
    settings.selectedBackgroundID = BuiltInBackground.lake.rawValue

    #expect(settings.backgroundMode == .fixed)
    #expect(settings.selectedBackground == .lake)
}

@Test func countdownFormattingRoundsUpWithoutGoingNegative() {
    #expect(formattedCountdown(20) == "00:20")
    #expect(formattedCountdown(19.01) == "00:20")
    #expect(formattedCountdown(19) == "00:19")
    #expect(formattedCountdown(-1) == "00:00")
}

@MainActor
@Test func overlayPanelsAcceptInteractionWithoutBecomingMainWindows() {
    let panel = InteractiveOverlayPanel(
        contentRect: NSRect(x: 0, y: 0, width: 100, height: 100),
        styleMask: [.borderless, .nonactivatingPanel],
        backing: .buffered,
        defer: false
    )
    let hostingView = OverlayHostingView(rootView: AnyView(EmptyView()))

    #expect(panel.canBecomeKey)
    #expect(!panel.canBecomeMain)
    #expect(hostingView.acceptsFirstMouse(for: nil))
}

@MainActor
@Test func waterOnlyModeKeepsRunningAndTriggersStandaloneOverlay() {
    var settings = AppSettings.default
    settings.eyeEnabled = false
    settings.standEnabled = false
    settings.waterReminder.enabled = true
    settings.waterReminder.intervalMinutes = 45
    settings.waterReminder.overlayDurationSeconds = 15
    let customCup = HabitMeasurePreset(name: "保温杯", amount: 420)
    settings.waterReminder.presets = [customCup]
    settings.waterReminder.defaultPresetID = customCup.id
    let start = Date(timeIntervalSince1970: 400_000)
    let engine = ScheduleEngine(settings: settings, now: start)

    let state = engine.viewState(now: start.addingTimeInterval(5 * 60))
    #expect(state.primaryHabitID == BuiltInHabitID.water)
    #expect(state.remaining == 40 * 60)

    let dueAt = start.addingTimeInterval(45 * 60)
    engine.tick(now: dueAt)
    #expect(engine.snapshot.phase == .habitResting(BuiltInHabitID.water))
    #expect(engine.activeHabitSession(now: dueAt)?.config.id == BuiltInHabitID.water)

    let finishedAt = dueAt.addingTimeInterval(HabitSpacingPolicy.unattendedTimeout)
    engine.tick(now: finishedAt)
    #expect(engine.snapshot.phase == .working)
    #expect(engine.todayHabitTotal(for: BuiltInHabitID.water, now: finishedAt) == 0)
    #expect(engine.snapshot.habitStates[BuiltInHabitID.water]?.nextAt == finishedAt.addingTimeInterval(10 * 60))

    let checkedInAt = finishedAt.addingTimeInterval(1)
    engine.recordHabitCompletion(BuiltInHabitID.water, amount: 420, now: checkedInAt)
    #expect(engine.todayHabitTotal(for: BuiltInHabitID.water, now: checkedInAt) == 420)
    #expect(engine.snapshot.habitStates[BuiltInHabitID.water]?.nextAt == checkedInAt.addingTimeInterval(45 * 60))
}

@MainActor
@Test func awayDuringWorkUsesThreeMinuteResumeAndTenMinuteResetSemantics() {
    var settings = AppSettings.default
    settings.workMinutes = 20
    settings.eyeEnabled = false
    settings.standBreakMinutes = 5
    let start = Date(timeIntervalSince1970: 410_000)
    let engine = ScheduleEngine(settings: settings, snapshot: ScheduleSnapshot(
        phase: .working,
        phaseStartedAt: start,
        deadline: start.addingTimeInterval(20 * 60),
        phaseDuration: 20 * 60,
        recentBreaks: [BreakRecord(
            id: UUID(), kind: .stand, source: .scheduled,
            startedAt: start.addingTimeInterval(-400), endedAt: start.addingTimeInterval(-398),
            plannedDuration: 300, presentedDuration: 2, outcome: .skipped
        )]
    ))
    let debt = engine.restDebt(now: start)

    let shortAwayAt = start.addingTimeInterval(5 * 60)
    engine.setPaused(true, reason: .screenLocked, now: shortAwayAt)
    engine.setPaused(false, reason: .screenLocked, now: shortAwayAt.addingTimeInterval(3 * 60))
    #expect(engine.snapshot.deadline == start.addingTimeInterval(23 * 60))
    #expect(engine.restDebt(now: shortAwayAt.addingTimeInterval(3 * 60)) == debt)

    let mediumAwayAt = shortAwayAt.addingTimeInterval(4 * 60)
    engine.setPaused(true, reason: .screenLocked, now: mediumAwayAt)
    let mediumReturn = mediumAwayAt.addingTimeInterval(10 * 60)
    engine.setPaused(false, reason: .screenLocked, now: mediumReturn)
    #expect(engine.snapshot.phase == .working)
    #expect(engine.snapshot.phaseDuration == 20 * 60)
    #expect(engine.snapshot.deadline == mediumReturn.addingTimeInterval(20 * 60))
    #expect(engine.restDebt(now: mediumReturn) == debt)
}

@MainActor
@Test func longAwayClearsDebtResetsCadenceAndNewSkipsAccumulateAgain() {
    var settings = AppSettings.default
    settings.workMinutes = 1
    settings.eyeEnabled = false
    settings.standBreakMinutes = 5
    let start = Date(timeIntervalSince1970: 420_000)
    let engine = ScheduleEngine(settings: settings, snapshot: ScheduleSnapshot(
        phase: .working,
        phaseStartedAt: start,
        deadline: start.addingTimeInterval(60),
        phaseDuration: 60,
        scheduledEyeBreaksSinceStand: 2,
        recentBreaks: [BreakRecord(
            id: UUID(), kind: .stand, source: .scheduled,
            startedAt: start.addingTimeInterval(-400), endedAt: start.addingTimeInterval(-398),
            plannedDuration: 300, presentedDuration: 2, outcome: .skipped
        )]
    ))
    #expect(engine.restDebt(now: start) == 298)

    let awayAt = start.addingTimeInterval(30)
    engine.setPaused(true, reason: .idle, now: awayAt)
    let backAt = awayAt.addingTimeInterval(35 * 60)
    engine.setPaused(false, reason: .idle, now: backAt)
    #expect(engine.snapshot.awayPeriods == [AwayPeriod(startedAt: awayAt, endedAt: backAt)])
    #expect(engine.snapshot.scheduledEyeBreaksSinceStand == 0)
    #expect(engine.restDebt(now: backAt) == 0)
    #expect(engine.snapshot.deadline == backAt.addingTimeInterval(60))

    engine.tick(now: engine.snapshot.deadline.addingTimeInterval(1))
    #expect(engine.snapshot.phase == .resting(.stand))
    engine.skipBreak(now: engine.snapshot.phaseStartedAt.addingTimeInterval(2))
    #expect(engine.restDebt(now: engine.snapshot.phaseStartedAt.addingTimeInterval(2)) == 298)
}

@MainActor
@Test func standaloneWaterOverlayPreservesLongFocusCountdown() {
    var settings = AppSettings.default
    settings.workMinutes = 60
    settings.waterReminder.enabled = true
    settings.waterReminder.intervalMinutes = 30
    let start = Date(timeIntervalSince1970: 430_000)
    let engine = ScheduleEngine(settings: settings, now: start)

    // At 30m, eye break is 30m away (> 2m lead window): standalone water overlay triggers.
    let waterAt = start.addingTimeInterval(30 * 60)
    engine.tick(now: waterAt)
    #expect(engine.snapshot.phase == .habitResting(BuiltInHabitID.water))

    let doneAt = waterAt.addingTimeInterval(5)
    engine.recordHabitCompletion(BuiltInHabitID.water, amount: 500, now: doneAt)
    #expect(engine.snapshot.phase == .working)
    #expect(engine.todayHabitTotal(for: BuiltInHabitID.water, now: doneAt) == 500)
    #expect(engine.viewState(now: doneAt).remaining == 30 * 60)
}

@MainActor
@Test func idleElapsedCountsTowardWorkResetThreshold() {
    var settings = AppSettings.default
    settings.workMinutes = 20
    settings.eyeEnabled = false
    let start = Date(timeIntervalSince1970: 440_000)
    let engine = ScheduleEngine(settings: settings, now: start)
    let awayAt = start.addingTimeInterval(10 * 60)
    engine.setPaused(true, reason: .idle, now: awayAt, idleElapsed: 5 * 60)
    let backAt = awayAt.addingTimeInterval(60)
    engine.setPaused(false, reason: .idle, now: backAt)
    #expect(engine.snapshot.phaseDuration == 20 * 60)
    #expect(engine.snapshot.deadline == backAt.addingTimeInterval(20 * 60))
}

@MainActor
@Test func screenLockDoesNotPauseRestCountdownAndSettlesAtDeadline() {
    func restingEngine(start: Date) -> ScheduleEngine {
        var settings = AppSettings.default
        settings.workMinutes = 1
        settings.eyeEnabled = false
        settings.standBreakMinutes = 5
        let engine = ScheduleEngine(settings: settings, now: start)
        engine.tick(now: start.addingTimeInterval(61))
        #expect(engine.snapshot.phase == .resting(.stand))
        return engine
    }

    let firstStart = Date(timeIntervalSince1970: 445_000)
    let first = restingEngine(start: firstStart)
    let firstLock = first.snapshot.phaseStartedAt
    first.setPaused(true, reason: .screenLocked, now: firstLock)
    first.setPaused(false, reason: .screenLocked, now: firstLock.addingTimeInterval(60))
    #expect(first.snapshot.phase == .resting(.stand))
    #expect(first.viewState(now: firstLock.addingTimeInterval(60)).remaining == 4 * 60)

    let secondStart = Date(timeIntervalSince1970: 446_000)
    let skipped = BreakRecord(
        id: UUID(), kind: .stand, source: .scheduled,
        startedAt: secondStart.addingTimeInterval(-600),
        endedAt: secondStart.addingTimeInterval(-598),
        plannedDuration: 300, presentedDuration: 2, outcome: .skipped
    )
    let secondBreakStart = secondStart.addingTimeInterval(61)
    let second = ScheduleEngine(settings: {
        var value = AppSettings.default
        value.workMinutes = 1
        value.eyeEnabled = false
        value.standBreakMinutes = 5
        return value
    }(), snapshot: ScheduleSnapshot(
        phase: .resting(.stand),
        phaseStartedAt: secondBreakStart,
        deadline: secondBreakStart.addingTimeInterval(5 * 60),
        phaseDuration: 5 * 60,
        currentBreakID: UUID(),
        currentBreakSource: .scheduled,
        recentBreaks: [skipped]
    ))
    let secondLock = second.snapshot.phaseStartedAt.addingTimeInterval(10)
    second.setPaused(true, reason: .screenLocked, now: secondLock)
    let returnAt = secondLock.addingTimeInterval(6 * 60)
    second.setPaused(false, reason: .screenLocked, now: returnAt)
    #expect(second.snapshot.phase == .working)
    #expect(second.snapshot.recentBreaks.last?.outcome == .completed)
    #expect(second.restDebt(now: returnAt) == 0)
    #expect(second.snapshot.deadline == returnAt.addingTimeInterval(60))
}

@MainActor
@Test func standaloneHabitSpacingKeepsWaterIndependentFromRestBreaks() {
    var settings = AppSettings.default
    settings.workMinutes = 10
    settings.eyeBreakSeconds = 1
    settings.waterReminder.enabled = true
    settings.waterReminder.intervalMinutes = 8
    let start = Date(timeIntervalSince1970: 447_000)
    let engine = ScheduleEngine(settings: settings, now: start)

    let breakAt = start.addingTimeInterval(10 * 60)
    engine.tick(now: start.addingTimeInterval(8 * 60))
    #expect(engine.snapshot.phase == .working)
    engine.tick(now: breakAt)
    #expect(engine.snapshot.phase == .resting(.eye))
    #expect(engine.activeBreakSession(now: breakAt) != nil)
    let breakEnd = breakAt.addingTimeInterval(1)
    engine.tick(now: breakEnd)
    #expect(engine.snapshot.phase == .working)
    #expect(engine.snapshot.habitStates[BuiltInHabitID.water]?.nextAt == breakEnd.addingTimeInterval(5 * 60))
    engine.tick(now: breakEnd.addingTimeInterval(5 * 60 - 1))
    #expect(engine.snapshot.phase == .working)
    engine.tick(now: breakEnd.addingTimeInterval(5 * 60))
    #expect(engine.snapshot.phase == .habitResting(BuiltInHabitID.water))
    #expect(engine.activeBreakSession(now: breakEnd.addingTimeInterval(5 * 60)) == nil)

    var standSettings = AppSettings.default
    standSettings.workMinutes = 10
    standSettings.eyeEnabled = false
    standSettings.standEnabled = true
    standSettings.standAfterEyeBreaks = 1
    standSettings.standBreakMinutes = 1
    standSettings.waterReminder.enabled = true
    standSettings.waterReminder.intervalMinutes = 8
    let standStart = start.addingTimeInterval(2 * 60 * 60)
    let standEngine = ScheduleEngine(settings: standSettings, now: standStart)
    let standAt = standStart.addingTimeInterval(10 * 60)
    standEngine.tick(now: standStart.addingTimeInterval(8 * 60))
    #expect(standEngine.snapshot.phase == .working)
    standEngine.tick(now: standAt)
    #expect(standEngine.snapshot.phase == .resting(.stand))
    let standEnd = standAt.addingTimeInterval(60)
    standEngine.tick(now: standEnd)
    #expect(standEngine.snapshot.habitStates[BuiltInHabitID.water]?.nextAt == standEnd.addingTimeInterval(5 * 60))
    standEngine.tick(now: standEnd.addingTimeInterval(5 * 60))
    #expect(standEngine.snapshot.phase == .habitResting(BuiltInHabitID.water))
}

@MainActor
@Test func dueWaterWaitsForRestWhenBreakIsWithinTwoMinutes() {
    var settings = AppSettings.default
    settings.workMinutes = 10
    settings.eyeBreakSeconds = 1
    settings.waterReminder.enabled = true
    settings.waterReminder.intervalMinutes = 9
    let start = Date(timeIntervalSince1970: 448_000)
    let engine = ScheduleEngine(settings: settings, now: start)

    engine.tick(now: start.addingTimeInterval(9 * 60))
    #expect(engine.snapshot.phase == .working)
    let breakAt = start.addingTimeInterval(10 * 60)
    engine.tick(now: breakAt)
    #expect(engine.snapshot.phase == .resting(.eye))
    let breakEnd = breakAt.addingTimeInterval(1)
    engine.tick(now: breakEnd)
    #expect(engine.snapshot.habitStates[BuiltInHabitID.water]?.nextAt == breakEnd.addingTimeInterval(5 * 60))
    engine.tick(now: breakEnd.addingTimeInterval(5 * 60))
    #expect(engine.snapshot.phase == .habitResting(BuiltInHabitID.water))
}

@MainActor
@Test func unattendedHabitOverlayRestoresFocusWithTwoMinuteBuffer() {
    var settings = AppSettings.default
    settings.workMinutes = 13
    settings.waterReminder.enabled = true
    settings.waterReminder.intervalMinutes = 10
    let start = Date(timeIntervalSince1970: 449_000)
    let engine = ScheduleEngine(settings: settings, snapshot: ScheduleSnapshot(
        phase: .habitResting(BuiltInHabitID.water),
        phaseStartedAt: start,
        deadline: start.addingTimeInterval(HabitSpacingPolicy.unattendedTimeout),
        phaseDuration: HabitSpacingPolicy.unattendedTimeout,
        currentBreakID: UUID(),
        currentBreakSource: .scheduled,
        habitStates: [BuiltInHabitID.water: HabitReminderRuntimeState(nextAt: start)],
        suspendedWorkRemaining: 90,
        suspendedWorkDuration: 13 * 60
    ))
    #expect(engine.snapshot.phase == .habitResting(BuiltInHabitID.water))

    let closedAt = start.addingTimeInterval(HabitSpacingPolicy.unattendedTimeout)
    engine.tick(now: closedAt)
    #expect(engine.snapshot.phase == .working)
    #expect(engine.snapshot.deadline == closedAt.addingTimeInterval(HabitSpacingPolicy.postHabitWorkBuffer))
    #expect(engine.todayHabitTotal(for: BuiltInHabitID.water, now: closedAt) == 0)
}

@MainActor
@Test func lockingDuringHabitOverlayClosesWithoutLoggingAndDefersFiveMinutes() {
    var settings = AppSettings.default
    settings.eyeEnabled = false
    settings.standEnabled = false
    settings.waterReminder.enabled = true
    settings.waterReminder.intervalMinutes = 1
    let start = Date(timeIntervalSince1970: 449_500)
    let engine = ScheduleEngine(settings: settings, now: start)
    let dueAt = start.addingTimeInterval(60)
    engine.tick(now: dueAt)
    #expect(engine.snapshot.phase == .habitResting(BuiltInHabitID.water))

    engine.setPaused(true, reason: .screenLocked, now: dueAt.addingTimeInterval(10))
    #expect(engine.snapshot.phase == .working)
    #expect(engine.todayHabitTotal(for: BuiltInHabitID.water, now: dueAt.addingTimeInterval(10)) == 0)
    #expect(engine.snapshot.habitStates[BuiltInHabitID.water]?.nextAt == dueAt.addingTimeInterval(10 + 5 * 60))
    engine.setPaused(false, reason: .screenLocked, now: dueAt.addingTimeInterval(20))
    #expect(engine.snapshot.phase == .working)
}

@MainActor
@Test func preBreakNoticeAndQuickActionsFollowPhaseBoundaries() {
    var settings = AppSettings.default
    settings.workMinutes = 1
    settings.eyeBreakSeconds = 20
    let start = Date(timeIntervalSince1970: 450_000)
    let debtRecord = BreakRecord(
        id: UUID(), kind: .stand, source: .scheduled,
        startedAt: start.addingTimeInterval(-400), endedAt: start.addingTimeInterval(-398),
        plannedDuration: 300, presentedDuration: 2, outcome: .skipped
    )
    let engine = ScheduleEngine(settings: settings, snapshot: ScheduleSnapshot(
        phase: .working, phaseStartedAt: start, deadline: start.addingTimeInterval(60),
        phaseDuration: 60, recentBreaks: [debtRecord]
    ))

    let notice = engine.activePreBreakNotice(now: start.addingTimeInterval(45))
    #expect(notice?.kind == .eye)
    #expect(notice?.remaining == 15)
    #expect(notice?.restDebt == 298)
    #expect(notice?.extendedBy == 20)
    #expect(notice?.breakDuration == 40)
    #expect(engine.activePreBreakNotice(now: start.addingTimeInterval(44)) == nil)
    var hiddenNoticeSettings = settings
    hiddenNoticeSettings.showPreBreakNotice = false
    let hiddenNoticeEngine = ScheduleEngine(settings: hiddenNoticeSettings, snapshot: engine.snapshot)
    #expect(hiddenNoticeEngine.activePreBreakNotice(now: start.addingTimeInterval(45)) == nil)
    engine.setPaused(true, reason: .manual, now: start.addingTimeInterval(45))
    #expect(engine.activePreBreakNotice(now: start.addingTimeInterval(45)) == nil)
    engine.setPaused(false, reason: .manual, now: start.addingTimeInterval(45))

    engine.snoozeUpcomingBreak(minutes: 5, now: start.addingTimeInterval(45))
    #expect(engine.snapshot.phase == .snoozed(.eye))
    #expect(engine.snapshot.deadline == start.addingTimeInterval(345))

    let early = ScheduleEngine(settings: settings, now: start)
    early.snoozeUpcomingBreak(minutes: 5, now: start.addingTimeInterval(30))
    #expect(early.snapshot.phase == .working)
    #expect(early.snapshot.deadline == start.addingTimeInterval(60 + 5 * 60))

    let skipped = ScheduleEngine(settings: settings, now: start)
    skipped.skipUpcomingBreak(now: start.addingTimeInterval(30))
    #expect(skipped.snapshot.phase == .working)
    #expect(skipped.snapshot.phaseStartedAt == start.addingTimeInterval(30))
    #expect(skipped.snapshot.deadline == start.addingTimeInterval(30 + 60))
    #expect(skipped.restDebt(now: start.addingTimeInterval(30)) == 20)
    #expect(skipped.snapshot.scheduledEyeBreaksSinceStand == 1)

    let paused = ScheduleEngine(settings: settings, now: start)
    paused.pauseFor(minutes: 60, now: start.addingTimeInterval(5))
    #expect(paused.snapshot.manualPauseUntil == start.addingTimeInterval(5 + 60 * 60))
    paused.tick(now: start.addingTimeInterval(5 + 60 * 60))
    #expect(paused.snapshot.manualPauseUntil == nil)
    #expect(!paused.snapshot.pauseReasons.contains(.manual))
}

@MainActor
@Test func reminderContentRotatesInConfiguredCardOrder() throws {
    let start = Date(timeIntervalSince1970: 451_000)
    var eyeSettings = AppSettings.default
    eyeSettings.workMinutes = 1
    eyeSettings.eyeBreakSeconds = 1
    eyeSettings.standEnabled = false
    eyeSettings.eyeContents = (0..<3).map { BreakContent(text: "eye-\($0)") }
    let eyeEngine = ScheduleEngine(settings: eyeSettings, now: start)
    var eyeOrder: [String] = []
    for _ in 0..<4 {
        eyeEngine.tick(now: eyeEngine.snapshot.deadline.addingTimeInterval(1))
        eyeOrder.append(try #require(eyeEngine.activeBreakSession()?.content.text))
        eyeEngine.skipBreak(now: eyeEngine.snapshot.phaseStartedAt)
    }
    #expect(eyeOrder == ["eye-0", "eye-1", "eye-2", "eye-0"])

    var waterSettings = AppSettings.default
    waterSettings.eyeEnabled = false
    waterSettings.standEnabled = false
    waterSettings.waterReminder.intervalMinutes = 1
    waterSettings.waterReminder.contents = (0..<3).map { BreakContent(text: "water-\($0)") }
    let waterEngine = ScheduleEngine(settings: waterSettings, now: start)
    var waterOrder: [String] = []
    for _ in 0..<4 {
        let dueAt = waterEngine.snapshot.habitStates[BuiltInHabitID.water]!.nextAt
        waterEngine.tick(now: dueAt)
        waterOrder.append(try #require(waterEngine.activeHabitSession(now: dueAt)?.content.text))
        waterEngine.recordHabitCompletion(BuiltInHabitID.water, amount: 1, now: dueAt)
    }
    #expect(waterOrder == ["water-0", "water-1", "water-2", "water-0"])
}

@MainActor
@Test func manualWaterCheckInAccumulatesCustomAmountsAndUndoRemovesLastEntry() {
    var settings = AppSettings.default
    settings.workMinutes = 20
    settings.waterReminder.enabled = true
    settings.waterReminder.intervalMinutes = 45
    let start = Date(timeIntervalSince1970: 450_000)
    let engine = ScheduleEngine(settings: settings, now: start)
    let workDeadline = engine.snapshot.deadline

    let firstAt = start.addingTimeInterval(10 * 60)
    engine.recordHabitCompletion(BuiltInHabitID.water, amount: 150, now: firstAt)
    let secondAt = firstAt.addingTimeInterval(60)
    engine.recordHabitCompletion(BuiltInHabitID.water, amount: 350, now: secondAt)

    #expect(engine.todayHabitTotal(for: BuiltInHabitID.water, now: secondAt) == 500)
    #expect(engine.lastTodayHabitAmount(for: BuiltInHabitID.water, now: secondAt) == 350)
    #expect(engine.snapshot.habitStates[BuiltInHabitID.water]?.nextAt == secondAt.addingTimeInterval(45 * 60))
    #expect(engine.snapshot.deadline == workDeadline)

    engine.undoLastHabitCompletion(BuiltInHabitID.water, now: secondAt.addingTimeInterval(5))
    #expect(engine.todayHabitTotal(for: BuiltInHabitID.water, now: secondAt.addingTimeInterval(5)) == 150)
}

@MainActor
@Test func waterGoalMetSilencesAutomaticRemindersUntilNextDay() {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(secondsFromGMT: 0)!
    var settings = AppSettings.default
    settings.eyeEnabled = false
    settings.standEnabled = false
    settings.waterReminder.enabled = true
    settings.waterReminder.intervalMinutes = 30
    settings.waterReminder.dailyGoal = 600
    let day1 = Date(timeIntervalSince1970: 500_000)
    let engine = ScheduleEngine(settings: settings, now: day1)

    engine.recordHabitCompletion(BuiltInHabitID.water, amount: 250, now: day1.addingTimeInterval(60))
    engine.recordHabitCompletion(BuiltInHabitID.water, amount: 350, now: day1.addingTimeInterval(120))
    #expect(engine.isHabitGoalMet(BuiltInHabitID.water, now: day1.addingTimeInterval(120), calendar: calendar))

    // Even well past nextAt on day 1, automatic reminder stays silent.
    engine.tick(now: day1.addingTimeInterval(60 * 60), calendar: calendar)
    #expect(engine.snapshot.phase == .working)

    // Next day resets total to 0 and resumes reminders.
    let day2 = day1.addingTimeInterval(24 * 60 * 60)
    #expect(engine.todayHabitTotal(for: BuiltInHabitID.water, now: day2, calendar: calendar) == 0)
    engine.tick(now: day2, calendar: calendar)
    #expect(engine.snapshot.phase == .habitResting(BuiltInHabitID.water))
}

@MainActor
@Test func skippingWaterOverlayDoesNotAddRestDebtAndPauseShiftsWaterClock() {
    var settings = AppSettings.default
    settings.eyeEnabled = false
    settings.standEnabled = false
    settings.waterReminder.enabled = true
    settings.waterReminder.intervalMinutes = 30
    let start = Date(timeIntervalSince1970: 520_000)
    let engine = ScheduleEngine(settings: settings, now: start)

    engine.setPaused(true, reason: .screenLocked, now: start.addingTimeInterval(5 * 60))
    engine.setPaused(false, reason: .screenLocked, now: start.addingTimeInterval(15 * 60))
    #expect(engine.snapshot.habitStates[BuiltInHabitID.water]?.nextAt == start.addingTimeInterval(40 * 60))

    let dueAt = start.addingTimeInterval(40 * 60)
    engine.tick(now: dueAt)
    #expect(engine.snapshot.phase == .habitResting(BuiltInHabitID.water))

    engine.skipActiveHabitBreak(now: dueAt.addingTimeInterval(3))
    #expect(engine.snapshot.phase == .working)
    #expect(engine.restDebt(now: dueAt.addingTimeInterval(3)) == 0)
    #expect(engine.todayHabitTotal(for: BuiltInHabitID.water, now: dueAt.addingTimeInterval(3)) == 0)
}

@Test func legacySettingsAndSnapshotDecodeWithDefaultWaterReminder() throws {
    let encodedSettings = try JSONEncoder().encode(AppSettings.default)
    var settingsObj = try #require(JSONSerialization.jsonObject(with: encodedSettings) as? [String: Any])
    settingsObj.removeValue(forKey: "habitRemindersValue")
    settingsObj.removeValue(forKey: "showPreBreakNoticeValue")
    let legacySettingsData = try JSONSerialization.data(withJSONObject: settingsObj)
    let decodedSettings = try JSONDecoder().decode(AppSettings.self, from: legacySettingsData)
    #expect(decodedSettings.showPreBreakNotice)
    #expect(decodedSettings.waterReminder.enabled)
    #expect(decodedSettings.waterReminder.intervalMinutes == 45)
    #expect(decodedSettings.waterReminder.dailyGoal == 2000)
    #expect(decodedSettings.waterReminder.defaultAmount == 250)
    #expect(decodedSettings.waterReminder.unit == "ml")

    let encodedSnap = try JSONEncoder().encode(ScheduleSnapshot())
    var snapObj = try #require(JSONSerialization.jsonObject(with: encodedSnap) as? [String: Any])
    snapObj.removeValue(forKey: "habitStates")
    snapObj.removeValue(forKey: "habitRecords")
    snapObj["attachedHabitIDs"] = [BuiltInHabitID.water]
    snapObj.removeValue(forKey: "completedAttachedHabitIDs")
    let legacySnapData = try JSONSerialization.data(withJSONObject: snapObj)
    let decodedSnap = try JSONDecoder().decode(ScheduleSnapshot.self, from: legacySnapData)
    #expect(decodedSnap.habitStates.isEmpty)
    #expect(decodedSnap.habitRecords.isEmpty)
}

@MainActor
@Test func independentWaterRestAndPreBreakNoticeRenderInBothColorSchemes() throws {
    let outputDirectory = ProcessInfo.processInfo.environment[
        "RESTPILOT_VISUAL_OUTPUT_DIR"
    ]
    if let outputDirectory {
        try FileManager.default.createDirectory(
            atPath: outputDirectory,
            withIntermediateDirectories: true
        )
    }

    var settings = AppSettings.default
    let size = CGSize(width: 1_728, height: 1_117)
    let waterPresets = HabitReminderConfig.defaultWaterPresets
    settings.showCountdown = true
    let waterActions = OverlayCupActionConfig(
        prompt: "点常用水杯或直接在右侧输入毫升记账，按回车记默认水杯",
        presets: waterPresets,
        defaultPresetID: waterPresets[1].id,
        unit: "ml",
        onCommitAmount: { _ in }
    )
    func renderWater(colorScheme: ColorScheme, name: String) throws -> NSImage {
        let view = ZStack {
            OverlayBackground(settings: settings, backgroundPath: nil, tone: .aqua)
            BreakPresentation(
                eyebrow: "喝水提醒", eyebrowIcon: "drop.fill", tone: .aqua,
                time: nil, content: BreakContent(text: "喝几口温水，给身体补补水"),
                settings: settings, hasBackgroundImage: false,
                reminderMessage: "今日已喝 750 / 2000 ml",
                goalProgress: (current: 750, goal: 2000), cupActions: waterActions,
                snoozeTitle: "延后 10 分钟", snoozeAction: {},
                secondaryTitle: "跳过", secondaryAction: {}
            )
        }
        .environment(\.colorScheme, colorScheme)
        .frame(width: size.width, height: size.height)
        let image = try renderAppKitSnapshot(view, size: size)
        #expect(image.size == size)
        if let outputDirectory {
            try writePNG(image, to: URL(fileURLWithPath: outputDirectory).appendingPathComponent(name))
        }
        return image
    }

    _ = try renderWater(colorScheme: .light, name: "water-overlay-light.png")
    _ = try renderWater(colorScheme: .dark, name: "water-overlay-dark.png")

    settings.overlayStyle = .softGradient
    let eyeView = ZStack {
        OverlayBackground(settings: settings, backgroundPath: nil, tone: .warm)
        BreakPresentation(
            eyebrow: "眼睛休息", eyebrowIcon: "eye", tone: .warm,
            time: "00:20", content: BreakContent(text: "看看远处，让眼睛放松一下"),
            settings: settings, hasBackgroundImage: false, reminderMessage: nil,
            snoozeTitle: "延后 5 分钟", snoozeAction: {},
            secondaryTitle: "跳过", secondaryAction: {}
        )
    }
    .environment(\.colorScheme, .dark)
    .frame(width: size.width, height: size.height)
    let eyeImage = try renderAppKitSnapshot(eyeView, size: size)
    #expect(eyeImage.size == size)

    let notice = PreBreakNotice(
        kind: .eye, remaining: 15, breakDuration: 40, extendedBy: 20, restDebt: 298
    )
    let noticeSize = CGSize(width: 412, height: 58)
    let noticeView = BreakNoticeContentView(notice: notice, onSnooze: {}, onSkip: {})
        .frame(width: noticeSize.width, height: noticeSize.height)
    let noticeImage = try renderAppKitSnapshot(noticeView, size: noticeSize)
    #expect(noticeImage.size == noticeSize)

    if let outputDirectory {
        try writePNG(eyeImage, to: URL(fileURLWithPath: outputDirectory).appendingPathComponent("eye-overlay-dark.png"))
        try writePNG(noticeImage, to: URL(fileURLWithPath: outputDirectory).appendingPathComponent("pre-break-notice.png"))
    }
}

@MainActor
private final class RecordingDelegate: ScheduleEngineDelegate {
    var endedOutcomes: [BreakOutcome] = []
    func scheduleEngineDidTick(_ engine: ScheduleEngine) {}
    func scheduleEngineDidChangeState(_ engine: ScheduleEngine) {}
    func scheduleEngine(_ engine: ScheduleEngine, didEnterBreak kind: BreakKind) {}
    func scheduleEngine(_ engine: ScheduleEngine, didEnterHabit habitID: String) {}
    func scheduleEngine(_ engine: ScheduleEngine, didEndBreak outcome: BreakOutcome) {
        endedOutcomes.append(outcome)
    }
}

@MainActor
@Test func screenLockDuringRestStaysPausedWhenTickPassesDeadlineAndSettlesOnUnlock() {
    var settings = AppSettings.default
    settings.workMinutes = 20
    settings.eyeBreakSeconds = 20
    settings.standAfterEyeBreaks = 2
    settings.standBreakMinutes = 5
    let start = Date(timeIntervalSince1970: 600_000)
    let skipped = BreakRecord(
        id: UUID(), kind: .stand, source: .scheduled,
        startedAt: start.addingTimeInterval(-600), endedAt: start.addingTimeInterval(-598),
        plannedDuration: 300, presentedDuration: 2, outcome: .skipped
    )
    let engine = ScheduleEngine(settings: settings, snapshot: ScheduleSnapshot(
        phase: .resting(.stand),
        phaseStartedAt: start,
        deadline: start.addingTimeInterval(5 * 60),
        phaseDuration: 5 * 60,
        scheduledEyeBreaksSinceStand: 1,
        currentBreakID: UUID(),
        currentBreakSource: .scheduled,
        recentBreaks: [skipped]
    ))
    let delegate = RecordingDelegate()
    engine.delegate = delegate

    let lockAt = start.addingTimeInterval(10)
    engine.setPaused(true, reason: .screenLocked, now: lockAt)

    // Machine stays awake behind lock screen and ticks past break deadline.
    engine.tick(now: start.addingTimeInterval(5 * 60 + 5))
    #expect(engine.snapshot.phase == .working)
    #expect(engine.snapshot.pauseReasons.contains(.screenLocked))
    #expect(engine.snapshot.recentBreaks.last?.outcome == .completed)
    #expect(delegate.endedOutcomes == [.cancelled])

    // Still locked 30 minutes later: must NOT trigger another break behind lock screen.
    engine.tick(now: lockAt.addingTimeInterval(35 * 60))
    #expect(engine.snapshot.phase == .working)
    #expect(engine.snapshot.pauseReasons.contains(.screenLocked))

    // Unlock after 60 min away: clears earlier debt, resets cadence & fresh work cycle.
    let unlockAt = lockAt.addingTimeInterval(60 * 60)
    engine.setPaused(false, reason: .screenLocked, now: unlockAt)
    #expect(engine.snapshot.pauseReasons.isEmpty)
    #expect(engine.snapshot.awayPeriods == [AwayPeriod(startedAt: lockAt, endedAt: unlockAt)])
    #expect(engine.snapshot.scheduledEyeBreaksSinceStand == 0)
    #expect(engine.restDebt(now: unlockAt) == 0)
    #expect(engine.snapshot.deadline == unlockAt.addingTimeInterval(20 * 60))
}

@MainActor
@Test func lockPlusSleepDuringRestWaitsUntilBothClear() {
    var settings = AppSettings.default
    settings.workMinutes = 20
    settings.standBreakMinutes = 5
    let start = Date(timeIntervalSince1970: 610_000)
    let engine = ScheduleEngine(settings: settings, snapshot: ScheduleSnapshot(
        phase: .resting(.stand),
        phaseStartedAt: start,
        deadline: start.addingTimeInterval(5 * 60),
        phaseDuration: 5 * 60,
        currentBreakID: UUID(),
        currentBreakSource: .scheduled
    ))

    let lockAt = start.addingTimeInterval(15)
    engine.setPaused(true, reason: .screenLocked, now: lockAt)
    engine.setPaused(true, reason: .systemSleeping, now: lockAt.addingTimeInterval(10))

    // Wake happens before unlock: break settles into paused work, still locked.
    let wakeAt = start.addingTimeInterval(12 * 60)
    engine.setPaused(false, reason: .systemSleeping, now: wakeAt)
    #expect(engine.snapshot.phase == .working)
    #expect(engine.snapshot.pauseReasons == [.screenLocked])

    let unlockAt = wakeAt.addingTimeInterval(30)
    engine.setPaused(false, reason: .screenLocked, now: unlockAt)
    #expect(engine.snapshot.pauseReasons.isEmpty)
    #expect(engine.snapshot.deadline == unlockAt.addingTimeInterval(20 * 60))
}

@MainActor
@Test func snoozingDuringPreBreakNoticeAdvancesCadenceOnce() {
    var settings = AppSettings.default
    settings.workMinutes = 1
    settings.eyeBreakSeconds = 5
    settings.standAfterEyeBreaks = 1
    settings.standBreakMinutes = 1
    let start = Date(timeIntervalSince1970: 620_000)
    let engine = ScheduleEngine(settings: settings, snapshot: ScheduleSnapshot(
        phase: .working,
        phaseStartedAt: start,
        deadline: start.addingTimeInterval(60),
        phaseDuration: 60,
        scheduledEyeBreaksSinceStand: 1,
        plannedBreakKind: .stand
    ))

    // Snooze stand during the final 15s notice window.
    let snooze1 = start.addingTimeInterval(50)
    engine.snoozeUpcomingBreak(minutes: 5, now: snooze1)
    #expect(engine.snapshot.phase == .snoozed(.stand))
    #expect(engine.snapshot.scheduledEyeBreaksSinceStand == 0)

    // Repeated snooze in notice window keeps the same stand slot.
    let snooze2 = engine.snapshot.deadline.addingTimeInterval(-10)
    engine.snoozeUpcomingBreak(minutes: 5, now: snooze2)
    #expect(engine.snapshot.phase == .snoozed(.stand))
    #expect(engine.snapshot.scheduledEyeBreaksSinceStand == 0)

    // Complete snoozed stand break: next scheduled break must be eye, not stand again.
    engine.tick(now: engine.snapshot.deadline.addingTimeInterval(1))
    #expect(engine.snapshot.phase == .resting(.stand))
    engine.tick(now: engine.snapshot.deadline.addingTimeInterval(1))
    #expect(engine.snapshot.phase == .working)
    #expect(engine.nextScheduledBreakKind() == .eye)
}

@MainActor
@Test func shortWorkCyclesDoNotStarveWaterReminders() {
    for workMinutes in [1, 5, 7] {
        var settings = AppSettings.default
        settings.workMinutes = workMinutes
        settings.eyeBreakSeconds = 10
        settings.standEnabled = false
        settings.waterReminder.enabled = true
        settings.waterReminder.intervalMinutes = 10
        let start = Date(timeIntervalSince1970: 630_000)
        let engine = ScheduleEngine(settings: settings, now: start)

        var waterTriggered = false
        for second in 1...(25 * 60) {
            let now = start.addingTimeInterval(TimeInterval(second))
            engine.tick(now: now)
            if case .habitResting(BuiltInHabitID.water) = engine.snapshot.phase {
                waterTriggered = true
                break
            }
        }
        #expect(waterTriggered, "Water reminder starved at workMinutes=\(workMinutes)")
    }
}

@MainActor
@Test func habitOverlaySessionIDPreventsDoubleLogging() throws {
    var settings = AppSettings.default
    settings.eyeEnabled = false
    settings.standEnabled = false
    settings.waterReminder.enabled = true
    settings.waterReminder.intervalMinutes = 10
    let start = Date(timeIntervalSince1970: 640_000)
    let engine = ScheduleEngine(settings: settings, now: start)

    let dueAt = start.addingTimeInterval(10 * 60)
    engine.tick(now: dueAt)
    let session = try #require(engine.activeHabitSession(now: dueAt))

    engine.recordHabitCompletion(BuiltInHabitID.water, amount: 250, sessionID: session.id, now: dueAt.addingTimeInterval(2))
    engine.recordHabitCompletion(BuiltInHabitID.water, amount: 250, sessionID: session.id, now: dueAt.addingTimeInterval(2.1))

    #expect(engine.todayHabitTotal(for: BuiltInHabitID.water, now: dueAt.addingTimeInterval(3)) == 250)
    #expect(engine.snapshot.habitRecords.count == 1)
}

@MainActor
@Test func timedManualPauseResumesAtScheduledTimestampAfterDowntime() {
    var settings = AppSettings.default
    settings.workMinutes = 20
    settings.waterReminder.enabled = true
    settings.waterReminder.intervalMinutes = 45
    let start = Date(timeIntervalSince1970: 650_000)
    let engine = ScheduleEngine(settings: settings, now: start)
    let originalWorkDeadline = engine.snapshot.deadline
    let originalWaterNext = engine.snapshot.habitStates[BuiltInHabitID.water]!.nextAt

    // Pause for 60 minutes at t+5m (until t+65m), then relaunch & tick at t+185m.
    let pauseAt = start.addingTimeInterval(5 * 60)
    engine.pauseFor(minutes: 60, now: pauseAt)
    let relaunchAt = start.addingTimeInterval(185 * 60)
    engine.tick(now: relaunchAt)

    // Only the scheduled 60-minute pause was added, not the extra 120 minutes of downtime.
    #expect(engine.snapshot.manualPauseUntil == nil)
    #expect(engine.snapshot.phase == .resting(.eye))
    #expect(originalWorkDeadline.addingTimeInterval(60 * 60) < relaunchAt)
    #expect(engine.snapshot.habitStates[BuiltInHabitID.water]!.nextAt == originalWaterNext.addingTimeInterval(60 * 60))
}

@MainActor
@Test func manualPausePlusLongAwayStillResetsStandCadence() {
    var settings = AppSettings.default
    settings.workMinutes = 20
    let start = Date(timeIntervalSince1970: 660_000)
    let engine = ScheduleEngine(settings: settings, snapshot: ScheduleSnapshot(
        phase: .working,
        phaseStartedAt: start,
        deadline: start.addingTimeInterval(20 * 60),
        phaseDuration: 20 * 60,
        scheduledEyeBreaksSinceStand: 2
    ))

    engine.setPaused(true, reason: .manual, now: start.addingTimeInterval(60))
    engine.setPaused(true, reason: .screenLocked, now: start.addingTimeInterval(120))
    engine.setPaused(false, reason: .screenLocked, now: start.addingTimeInterval(35 * 60))

    #expect(engine.snapshot.pauseReasons == [.manual])
    #expect(engine.snapshot.scheduledEyeBreaksSinceStand == 0)
    #expect(engine.snapshot.awayPeriods.count == 1)
}

@MainActor
@Test func manyWaterCupsStayWithinNarrowDisplayBounds() throws {
    let presets = (1...16).map { index in
        HabitMeasurePreset(name: "水杯 \(index)", amount: 100 + index * 25)
    }
    let size = CGSize(width: 1_024, height: 768)
    let view = ZStack {
        Color.white
        BreakPresentation(
            eyebrow: "喝水提醒",
            eyebrowIcon: "drop.fill",
            tone: .aqua,
            time: nil,
            content: BreakContent(text: "喝几口温水，给身体补补水"),
            settings: .default,
            hasBackgroundImage: false,
            reminderMessage: "今日已喝 750 / 2000 ml",
            goalProgress: (current: 750, goal: 2000),
            cupActions: OverlayCupActionConfig(
                prompt: "点常用水杯或直接在右侧输入毫升记账，按回车记默认水杯",
                presets: presets,
                defaultPresetID: presets[1].id,
                unit: "ml",
                onCommitAmount: { _ in }
            ),
            snoozeTitle: "延后 10 分钟",
            snoozeAction: {},
            secondaryTitle: "跳过",
            secondaryAction: {}
        )
    }
    .environment(\.colorScheme, .light)
    .frame(width: size.width, height: size.height)

    let image = try renderAppKitSnapshot(view, size: size)
    let bitmap = try #require(image.representations.first as? NSBitmapImageRep)
    #expect(image.size == size)
    #expect(edgeStripIsUniform(bitmap, leading: true))
    #expect(edgeStripIsUniform(bitmap, leading: false))
}

private func writePNG(_ image: NSImage, to output: URL) throws {
    guard let tiff = image.tiffRepresentation,
          let bitmap = NSBitmapImageRep(data: tiff),
          let png = bitmap.representation(using: .png, properties: [:]) else {
        throw CocoaError(.fileWriteUnknown)
    }
    try png.write(to: output)
}

@MainActor
private func renderAppKitSnapshot<Content: View>(
    _ view: Content,
    size: CGSize
) throws -> NSImage {
    let hostingView = NSHostingView(rootView: view)
    hostingView.frame = CGRect(origin: .zero, size: size)

    let window = NSWindow(
        contentRect: CGRect(origin: .zero, size: size),
        styleMask: [.borderless],
        backing: .buffered,
        defer: false
    )
    window.isReleasedWhenClosed = false
    window.contentView = hostingView
    window.setFrameOrigin(NSPoint(x: -20_000, y: -20_000))
    window.orderFront(nil)

    hostingView.layoutSubtreeIfNeeded()
    window.displayIfNeeded()
    RunLoop.current.run(until: Date().addingTimeInterval(0.05))

    let representation = try #require(
        hostingView.bitmapImageRepForCachingDisplay(in: hostingView.bounds)
    )
    hostingView.cacheDisplay(in: hostingView.bounds, to: representation)

    let image = NSImage(size: size)
    image.addRepresentation(representation)
    window.orderOut(nil)
    return image
}
