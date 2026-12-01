import Foundation

enum BreakKind: String, Codable, CaseIterable, Identifiable, Sendable {
    case eye
    case stand

    var id: String { rawValue }
    var displayName: String { self == .eye ? "眼睛休息" : "站立休息" }
}

enum BuiltInHabitID {
    static let water = "water"
}

/// User-customizable cup / measure preset for an interval habit (e.g. "保温杯 500 ml").
struct HabitMeasurePreset: Codable, Equatable, Identifiable, Hashable, Sendable {
    var id = UUID()
    var name: String
    var amount: Int
}

/// Configurable interval-based habit reminder (e.g. hydration). Runs on an
/// independent full-screen action track spaced away from eye/stand breaks.
struct HabitReminderConfig: Codable, Equatable, Identifiable, Sendable {
    var id: String
    var title: String
    var subtitle: String
    var unit: String
    var icon: String
    var enabled: Bool
    var intervalMinutes: Int
    /// Legacy setting retained for backward-compatible decoding. Action-based
    /// water overlays no longer auto-log on a short countdown.
    var overlayDurationSeconds: Int = 15
    var dailyGoal: Int
    var presets: [HabitMeasurePreset]
    var defaultPresetID: UUID?
    var contents: [BreakContent]

    var interval: TimeInterval { TimeInterval(max(1, intervalMinutes) * 60) }

    var resolvedPresets: [HabitMeasurePreset] {
        let valid = presets.filter { $0.amount > 0 }
        return valid.isEmpty ? Self.defaultWaterPresets : valid
    }

    var defaultPreset: HabitMeasurePreset {
        let list = resolvedPresets
        if let defaultPresetID, let match = list.first(where: { $0.id == defaultPresetID }) {
            return match
        }
        return list.first ?? HabitMeasurePreset(name: "水杯", amount: 250)
    }

    var defaultAmount: Int { max(1, defaultPreset.amount) }

    func enabledContents() -> [BreakContent] {
        contents.filter(\.isEnabled)
    }

    static let defaultWaterPresets: [HabitMeasurePreset] = {
        let small = HabitMeasurePreset(
            id: UUID(uuidString: "11111111-1111-1111-1111-111111111101")!,
            name: "小口",
            amount: 150
        )
        let regular = HabitMeasurePreset(
            id: UUID(uuidString: "11111111-1111-1111-1111-111111111102")!,
            name: "水杯",
            amount: 250
        )
        let tumbler = HabitMeasurePreset(
            id: UUID(uuidString: "11111111-1111-1111-1111-111111111103")!,
            name: "保温杯",
            amount: 500
        )
        return [small, regular, tumbler]
    }()

    static let defaultWater = HabitReminderConfig(
        id: BuiltInHabitID.water,
        title: "喝水提醒",
        subtitle: "规律补水，保持清醒与专注",
        unit: "ml",
        icon: "drop.fill",
        enabled: true,
        intervalMinutes: 45,
        overlayDurationSeconds: 15,
        dailyGoal: 2000,
        presets: defaultWaterPresets,
        defaultPresetID: defaultWaterPresets[1].id,
        contents: [
            BreakContent(text: "喝几口温水，给身体补补水"),
            BreakContent(text: "拿起水杯喝两口，润润喉咙"),
            BreakContent(text: "起身接杯水，顺便放松一下")
        ]
    )
}

struct HabitRecord: Codable, Equatable, Identifiable, Sendable {
    var id: UUID
    var habitID: String
    var amount: Int
    var completedAt: Date
}

struct HabitReminderRuntimeState: Codable, Equatable, Sendable {
    var nextAt: Date
    var lastContentID: UUID? = nil
    var isSnoozed: Bool = false
}

struct HabitViewState: Equatable, Identifiable, Sendable {
    var config: HabitReminderConfig
    var remaining: TimeInterval
    var todayTotal: Int
    var lastTodayAmount: Int?
    var isGoalMet: Bool
    var isSnoozed: Bool
    var isPaused: Bool
    var isStopped: Bool

    var id: String { config.id }
    var goalProgress: Double {
        guard config.dailyGoal > 0 else { return 0 }
        return min(1, Double(todayTotal) / Double(config.dailyGoal))
    }
}

struct HabitOverlaySession: Equatable, Identifiable, Sendable {
    var id: UUID
    var config: HabitReminderConfig
    var source: BreakSource
    var startedAt: Date
    var content: BreakContent
    var todayTotal: Int

    var allowsSnooze: Bool { source != .manual }
}

/// Spacing rules keeping standalone hydration overlays separate from eye/stand
/// breaks so water always gets its own full-screen reminder without firing
/// back-to-back against a rest break.
enum HabitSpacingPolicy {
    /// Minimum quiet gap after an eye/stand break ends before water pops up.
    static let minGapAfterRest: TimeInterval = 5 * 60
    /// If an eye/stand break is due within this window, let the break run first
    /// and schedule the standalone water overlay after it finishes.
    static let minLeadBeforeRest: TimeInterval = 2 * 60
    /// Minimum remaining focus time guaranteed after closing a standalone water
    /// overlay so an eye/stand break does not fire immediately afterwards.
    static let postHabitWorkBuffer: TimeInterval = 2 * 60
    /// Default snooze length for habit reminders.
    static let snoozeMinutes = 10
    /// Quiet defer applied when the screen locks during a water overlay.
    static let lockDeferMinutes = 5
    /// Auto-dismiss an unattended water overlay without logging intake.
    static let unattendedTimeout: TimeInterval = 60
}

enum PreBreakNoticePolicy {
    static let leadSeconds: TimeInterval = 15
}

struct PreBreakNotice: Equatable, Sendable {
    var kind: BreakKind
    var remaining: TimeInterval
    var breakDuration: TimeInterval
    var extendedBy: TimeInterval
    var restDebt: TimeInterval
}

/// Identifies a reminder target across content management and overlay previews.
enum ReminderTarget: Hashable, Identifiable, Sendable {
    case `break`(BreakKind)
    case habit(String)

    var id: String {
        switch self {
        case .break(let kind): return "break.\(kind.rawValue)"
        case .habit(let habitID): return "habit.\(habitID)"
        }
    }
}

enum BreakSource: String, Codable, Sendable {
    case scheduled
    case manual
    case snoozed

    var displayName: String {
        switch self {
        case .scheduled: return "自动计划"
        case .manual: return "手动开始"
        case .snoozed: return "延后提醒"
        }
    }
}

enum BreakOutcome: String, Codable, Sendable {
    case completed
    case skipped
    case snoozed
    case cancelled
}

struct BreakRecord: Codable, Equatable, Identifiable, Sendable {
    var id: UUID
    var kind: BreakKind
    var source: BreakSource
    var startedAt: Date
    var endedAt: Date
    var plannedDuration: TimeInterval
    var presentedDuration: TimeInterval
    var outcome: BreakOutcome
}

struct BreakSession: Equatable, Identifiable, Sendable {
    var id: UUID
    var kind: BreakKind
    var source: BreakSource
    var startedAt: Date
    var content: BreakContent
    /// Rest owed today before this break started, in seconds. Zero when the
    /// rest-debt feature is disabled.
    var restDebt: TimeInterval
    /// How much longer this break is than the configured duration because of
    /// outstanding rest debt.
    var extendedBy: TimeInterval

    var allowsSnooze: Bool { source != .manual }
}

/// A span during which the user was away from the Mac (idle, screen locked
/// or asleep) long enough to clear earlier rest debt for the day.
struct AwayPeriod: Codable, Equatable, Sendable {
    var startedAt: Date
    var endedAt: Date

    var duration: TimeInterval { max(0, endedAt.timeIntervalSince(startedAt)) }
}

/// Rules for away resets and how skipped rest accumulates into debt and extends
/// future automatic breaks. Debt is measured in seconds of rest owed today.
enum RestDebtPolicy {
    /// Away duration (lock, sleep or idle) that counts as natural rest and
    /// resets the current focus countdown on return without clearing debt.
    static let workResetThreshold: TimeInterval = 5 * 60
    /// Extended away duration (e.g. lunch or nap) that clears earlier debt
    /// accumulated before leaving.
    static let debtClearThreshold: TimeInterval = 30 * 60

    /// Extra time added to an automatic break. Capped on purpose: longer breaks
    /// are skipped more often, so debt gently nudges length when the user is
    /// not busy instead of demanding the whole amount back at once.
    static func extraDuration(for kind: BreakKind, debt: TimeInterval) -> TimeInterval {
        switch kind {
        case .eye:
            if debt >= 10 * 60 { return 40 }
            if debt >= 3 * 60 { return 20 }
            return 0
        case .stand:
            if debt >= 20 * 60 { return 120 }
            if debt >= 10 * 60 { return 60 }
            return 0
        }
    }
}

func formattedRestDebt(_ debt: TimeInterval) -> String {
    let seconds = max(0, Int(debt.rounded()))
    if seconds < 60 { return "\(seconds) 秒" }
    let minutes = Int((Double(seconds) / 60).rounded())
    return "\(minutes) 分钟"
}

func formattedShortRemaining(_ interval: TimeInterval) -> String {
    let seconds = max(0, Int(ceil(interval)))
    if seconds < 60 { return "\(seconds) 秒" }
    let minutes = Int((Double(seconds) / 60).rounded(.up))
    return "\(minutes) 分钟"
}

struct BreakSummary: Equatable, Sendable {
    var completed = 0
    var skipped = 0
    var snoozed = 0
}

func formattedCountdown(_ interval: TimeInterval) -> String {
    let seconds = max(0, Int(ceil(interval)))
    return String(format: "%02d:%02d", seconds / 60, seconds % 60)
}

struct BreakContent: Codable, Identifiable, Hashable, Sendable {
    var id = UUID()
    var text: String
    var imagePath: String? = nil
    var isEnabled = true
}

enum OverlayStyle: String, Codable, CaseIterable, Identifiable, Sendable {
    case frosted
    case softGradient
    case dimmed

    var id: String { rawValue }
    var displayName: String {
        switch self {
        case .frosted: return "桌面毛玻璃"
        case .softGradient: return "柔和纯色"
        case .dimmed: return "深色专注"
        }
    }
}

enum OverlayLayout: String, Codable, CaseIterable, Identifiable, Sendable {
    case card
    case minimal

    var id: String { rawValue }
    var displayName: String { self == .card ? "卡片" : "极简" }
}

enum BackgroundMode: String, Codable, CaseIterable, Identifiable, Sendable {
    case none
    case fixed
    case random

    var id: String { rawValue }
    var displayName: String {
        switch self {
        case .none: return "柔和背景"
        case .fixed: return "固定一张"
        case .random: return "每次随机"
        }
    }
}

enum BuiltInBackground: String, CaseIterable, Identifiable, Sendable {
    case ambient
    case window
    case mountains
    case lake
    case forest
    case clouds
    case interior

    var id: String { rawValue }
    var displayName: String {
        switch self {
        case .ambient: return "呼吸光场"
        case .window: return "草甸溪流"
        case .mountains: return "层叠山谷"
        case .lake: return "柔光湖面"
        case .forest: return "林间远眺"
        case .clouds: return "海岸草坡"
        case .interior: return "静谧河湾"
        }
    }

    var resourcePath: String? {
        Bundle.main.url(forResource: rawValue, withExtension: "jpg", subdirectory: "Backgrounds")?.path
    }

    var thumbnailPath: String? {
        Bundle.main.url(forResource: rawValue, withExtension: "jpg", subdirectory: "BackgroundThumbnails")?.path
    }
}

struct AppSettings: Codable, Equatable, Sendable {
    var eyeEnabled = true
    var workMinutes = 20
    var eyeBreakSeconds = 20
    var standEnabled = true
    var standAfterEyeBreaks = 2
    var standBreakMinutes = 5

    var showTimeInMenuBar = true
    var playSoundWhenBreakEnds = true
    var endSoundName = "Glass"
    var fadeInOverlay = true
    var pauseWhenIdle = true
    var idleMinutes = 5
    var pauseWhenLocked = true
    var launchAtLogin = false

    var showSkipButton = true
    var showOnAllDisplays = true
    var overlayOpacity = 0.72
    var overlayStyle: OverlayStyle = .frosted
    // Kept for decoding settings saved by older builds. The full-screen overlay
    // now always uses the integrated layout.
    var overlayLayout: OverlayLayout = .minimal
    var showCountdown = true
    var textScale = 1.0
    var imageScale = 1.0
    // Kept for backward-compatible decoding; content now rotates in card order.
    var contentOrderRandom = false
    // Optional storage keeps settings saved by older builds decodable. The key
    // predates rest debt; it switches the rest-debt feature.
    var strengthenSkipRemindersValue: Bool? = nil
    // Optional storage keeps settings saved by older builds decodable.
    var showPreBreakNoticeValue: Bool? = nil
    // Optional storage keeps settings saved by older builds decodable.
    var backgroundModeValue: BackgroundMode? = nil
    var selectedBackgroundID: String? = nil
    var customBackgroundPath: String? = nil
    var backgroundDimValue: Double? = nil
    // Optional storage keeps settings saved by older builds decodable while
    // supporting multiple independent habit reminders.
    var habitRemindersValue: [HabitReminderConfig]? = nil

    var eyeContents = [BreakContent(text: "看看远处，让眼睛放松一下")]
    var standContents = [
        BreakContent(text: "站起来走一走"),
        BreakContent(text: "伸展上半身，做几次深呼吸"),
        BreakContent(text: "活动一下肩颈，放松后背")
    ]

    static let `default` = AppSettings()

    var habitReminders: [HabitReminderConfig] {
        get {
            guard let stored = habitRemindersValue, !stored.isEmpty else {
                return [.defaultWater]
            }
            return stored
        }
        set {
            habitRemindersValue = newValue
        }
    }

    var waterReminder: HabitReminderConfig {
        get {
            habitReminders.first { $0.id == BuiltInHabitID.water } ?? .defaultWater
        }
        set {
            var list = habitReminders
            if let index = list.firstIndex(where: { $0.id == BuiltInHabitID.water }) {
                list[index] = newValue
            } else {
                list.insert(newValue, at: 0)
            }
            habitRemindersValue = list
        }
    }

    func habitConfig(id: String) -> HabitReminderConfig? {
        habitReminders.first { $0.id == id }
    }

    var hasCadencePlan: Bool { eyeEnabled || standEnabled }
    var hasEnabledHabit: Bool { habitReminders.contains(where: \.enabled) }
    var hasAnyPlan: Bool { hasCadencePlan || hasEnabledHabit }

    var strengthenSkipReminders: Bool {
        get { strengthenSkipRemindersValue ?? true }
        set { strengthenSkipRemindersValue = newValue }
    }

    var showPreBreakNotice: Bool {
        get { showPreBreakNoticeValue ?? true }
        set { showPreBreakNoticeValue = newValue }
    }

    var backgroundMode: BackgroundMode {
        get {
            if let backgroundModeValue { return backgroundModeValue }
            return selectedBackgroundID == nil && customBackgroundPath == nil ? .none : .fixed
        }
        set { backgroundModeValue = newValue }
    }

    var selectedBackground: BuiltInBackground {
        get { BuiltInBackground(rawValue: selectedBackgroundID ?? "") ?? .ambient }
        set { selectedBackgroundID = newValue.rawValue }
    }

    var backgroundDim: Double {
        get { backgroundDimValue ?? 0.10 }
        set { backgroundDimValue = min(0.70, max(0, newValue)) }
    }

    func resolvedBackgroundPath(randomSource: () -> BuiltInBackground = {
        BuiltInBackground.allCases.randomElement() ?? .mountains
    }) -> String? {
        switch backgroundMode {
        case .none:
            return nil
        case .fixed:
            if selectedBackgroundID == "custom",
               let customBackgroundPath,
               FileManager.default.fileExists(atPath: customBackgroundPath) {
                return customBackgroundPath
            }
            return selectedBackground.resourcePath
        case .random:
            var paths = BuiltInBackground.allCases.compactMap(\.resourcePath)
            if let customBackgroundPath,
               FileManager.default.fileExists(atPath: customBackgroundPath) {
                paths.append(customBackgroundPath)
            }
            return paths.randomElement() ?? randomSource().resourcePath
        }
    }

    func duration(for kind: BreakKind) -> TimeInterval {
        switch kind {
        case .eye: return TimeInterval(max(1, eyeBreakSeconds))
        case .stand: return TimeInterval(max(1, standBreakMinutes) * 60)
        }
    }

    func contents(for kind: BreakKind) -> [BreakContent] {
        let values = kind == .eye ? eyeContents : standContents
        return values.filter(\.isEnabled)
    }

    func contents(for target: ReminderTarget) -> [BreakContent] {
        switch target {
        case .break(let kind):
            return contents(for: kind)
        case .habit(let id):
            return habitConfig(id: id)?.enabledContents() ?? []
        }
    }

    func duration(for target: ReminderTarget) -> TimeInterval {
        switch target {
        case .break(let kind):
            return duration(for: kind)
        case .habit:
            return HabitSpacingPolicy.unattendedTimeout
        }
    }
}

enum ActivePhase: Codable, Equatable, Sendable {
    case stopped
    case working
    case snoozed(BreakKind)
    case resting(BreakKind)
    case habitResting(String)

    var isOverlayActive: Bool {
        switch self {
        case .resting, .habitResting: return true
        case .stopped, .working, .snoozed: return false
        }
    }
}

enum PauseReason: String, Codable, Hashable, Sendable {
    case manual
    case idle
    case screenLocked
    case systemSleeping
}

struct ScheduleSnapshot: Codable, Equatable, Sendable {
    var phase: ActivePhase = .working
    var phaseStartedAt = Date()
    var deadline = Date().addingTimeInterval(20 * 60)
    var phaseDuration: TimeInterval = 20 * 60
    var pauseReasons: Set<PauseReason> = []
    var pausedAt: Date? = nil
    /// End timestamp for timed manual pauses such as "Pause for 1 hour".
    var manualPauseUntil: Date? = nil
    var currentContentID: UUID? = nil
    /// Last shown content ID per break kind so content rotates in card order.
    var lastBreakContentIDs: [String: UUID] = [:]
    var scheduledEyeBreaksSinceStand = 0
    var plannedBreakKind: BreakKind? = nil
    var currentBreakID: UUID? = nil
    var currentBreakSource: BreakSource? = nil
    var recentBreaks: [BreakRecord] = []
    var awayPeriods: [AwayPeriod] = []
    /// When the current away span (idle, locked or asleep) began. Independent
    /// of `pausedAt`, which also covers manual pauses.
    var awayStartedAt: Date? = nil
    /// When the most recent eye/stand break ended, used to space water overlays.
    var lastRestEndedAt: Date? = nil
    /// Per-habit cooldown clock and last shown prompt.
    var habitStates: [String: HabitReminderRuntimeState] = [:]
    /// Dated habit check-in records (today's progress derives from these).
    var habitRecords: [HabitRecord] = []
    /// Saved focus countdown while a standalone habit overlay temporarily runs.
    var suspendedWorkRemaining: TimeInterval? = nil
    var suspendedWorkDuration: TimeInterval? = nil

    private enum CodingKeys: String, CodingKey {
        case phase
        case phaseStartedAt
        case deadline
        case phaseDuration
        case pauseReasons
        case pausedAt
        case manualPauseUntil
        case currentContentID
        case lastBreakContentIDs
        case scheduledEyeBreaksSinceStand
        case plannedBreakKind
        case currentBreakID
        case currentBreakSource
        case consecutiveSkippedBreaks
        case recentBreaks
        case completedEyeBreaks
        case awayPeriods
        case awayStartedAt
        case lastRestEndedAt
        case habitStates
        case habitRecords
        case attachedHabitIDs
        case completedAttachedHabitIDs
        case suspendedWorkRemaining
        case suspendedWorkDuration
    }

    init(
        phase: ActivePhase = .working,
        phaseStartedAt: Date = Date(),
        deadline: Date = Date().addingTimeInterval(20 * 60),
        phaseDuration: TimeInterval = 20 * 60,
        pauseReasons: Set<PauseReason> = [],
        pausedAt: Date? = nil,
        manualPauseUntil: Date? = nil,
        currentContentID: UUID? = nil,
        lastBreakContentIDs: [String: UUID] = [:],
        scheduledEyeBreaksSinceStand: Int = 0,
        plannedBreakKind: BreakKind? = nil,
        currentBreakID: UUID? = nil,
        currentBreakSource: BreakSource? = nil,
        recentBreaks: [BreakRecord] = [],
        awayPeriods: [AwayPeriod] = [],
        awayStartedAt: Date? = nil,
        lastRestEndedAt: Date? = nil,
        habitStates: [String: HabitReminderRuntimeState] = [:],
        habitRecords: [HabitRecord] = [],
        suspendedWorkRemaining: TimeInterval? = nil,
        suspendedWorkDuration: TimeInterval? = nil
    ) {
        self.phase = phase
        self.phaseStartedAt = phaseStartedAt
        self.deadline = deadline
        self.phaseDuration = phaseDuration
        self.pauseReasons = pauseReasons
        self.pausedAt = pausedAt
        self.manualPauseUntil = manualPauseUntil
        self.currentContentID = currentContentID
        self.lastBreakContentIDs = lastBreakContentIDs
        self.scheduledEyeBreaksSinceStand = scheduledEyeBreaksSinceStand
        self.plannedBreakKind = plannedBreakKind
        self.currentBreakID = currentBreakID
        self.currentBreakSource = currentBreakSource
        self.recentBreaks = recentBreaks
        self.awayPeriods = awayPeriods
        self.awayStartedAt = awayStartedAt
        self.lastRestEndedAt = lastRestEndedAt
        self.habitStates = habitStates
        self.habitRecords = habitRecords
        self.suspendedWorkRemaining = suspendedWorkRemaining
        self.suspendedWorkDuration = suspendedWorkDuration
    }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        phase = try values.decodeIfPresent(ActivePhase.self, forKey: .phase) ?? .working
        phaseStartedAt = try values.decodeIfPresent(Date.self, forKey: .phaseStartedAt) ?? Date()
        deadline = try values.decodeIfPresent(Date.self, forKey: .deadline) ?? Date().addingTimeInterval(20 * 60)
        phaseDuration = try values.decodeIfPresent(TimeInterval.self, forKey: .phaseDuration) ?? 20 * 60
        pauseReasons = try values.decodeIfPresent(Set<PauseReason>.self, forKey: .pauseReasons) ?? []
        pausedAt = try values.decodeIfPresent(Date.self, forKey: .pausedAt)
        manualPauseUntil = try values.decodeIfPresent(Date.self, forKey: .manualPauseUntil)
        currentContentID = try values.decodeIfPresent(UUID.self, forKey: .currentContentID)
        lastBreakContentIDs = try values.decodeIfPresent([String: UUID].self, forKey: .lastBreakContentIDs) ?? [:]
        let legacyEyeBreaks = try values.decodeIfPresent(Int.self, forKey: .completedEyeBreaks) ?? 0
        scheduledEyeBreaksSinceStand = try values.decodeIfPresent(
            Int.self,
            forKey: .scheduledEyeBreaksSinceStand
        ) ?? legacyEyeBreaks
        plannedBreakKind = try values.decodeIfPresent(BreakKind.self, forKey: .plannedBreakKind)
        currentBreakID = try values.decodeIfPresent(UUID.self, forKey: .currentBreakID)
        currentBreakSource = try values.decodeIfPresent(BreakSource.self, forKey: .currentBreakSource)
        _ = try values.decodeIfPresent(Int.self, forKey: .consecutiveSkippedBreaks)
        recentBreaks = try values.decodeIfPresent([BreakRecord].self, forKey: .recentBreaks) ?? []
        awayPeriods = try values.decodeIfPresent([AwayPeriod].self, forKey: .awayPeriods) ?? []
        awayStartedAt = try values.decodeIfPresent(Date.self, forKey: .awayStartedAt)
        lastRestEndedAt = try values.decodeIfPresent(Date.self, forKey: .lastRestEndedAt)
        habitStates = try values.decodeIfPresent([String: HabitReminderRuntimeState].self, forKey: .habitStates) ?? [:]
        habitRecords = try values.decodeIfPresent([HabitRecord].self, forKey: .habitRecords) ?? []
        _ = try values.decodeIfPresent([String].self, forKey: .attachedHabitIDs)
        _ = try values.decodeIfPresent(Set<String>.self, forKey: .completedAttachedHabitIDs)
        suspendedWorkRemaining = try values.decodeIfPresent(TimeInterval.self, forKey: .suspendedWorkRemaining)
        suspendedWorkDuration = try values.decodeIfPresent(TimeInterval.self, forKey: .suspendedWorkDuration)
    }

    func encode(to encoder: Encoder) throws {
        var values = encoder.container(keyedBy: CodingKeys.self)
        try values.encode(phase, forKey: .phase)
        try values.encode(phaseStartedAt, forKey: .phaseStartedAt)
        try values.encode(deadline, forKey: .deadline)
        try values.encode(phaseDuration, forKey: .phaseDuration)
        try values.encode(pauseReasons, forKey: .pauseReasons)
        try values.encodeIfPresent(pausedAt, forKey: .pausedAt)
        try values.encodeIfPresent(manualPauseUntil, forKey: .manualPauseUntil)
        try values.encodeIfPresent(currentContentID, forKey: .currentContentID)
        try values.encode(lastBreakContentIDs, forKey: .lastBreakContentIDs)
        try values.encode(scheduledEyeBreaksSinceStand, forKey: .scheduledEyeBreaksSinceStand)
        try values.encodeIfPresent(plannedBreakKind, forKey: .plannedBreakKind)
        try values.encodeIfPresent(currentBreakID, forKey: .currentBreakID)
        try values.encodeIfPresent(currentBreakSource, forKey: .currentBreakSource)
        try values.encode(recentBreaks, forKey: .recentBreaks)
        try values.encode(awayPeriods, forKey: .awayPeriods)
        try values.encodeIfPresent(awayStartedAt, forKey: .awayStartedAt)
        try values.encodeIfPresent(lastRestEndedAt, forKey: .lastRestEndedAt)
        try values.encode(habitStates, forKey: .habitStates)
        try values.encode(habitRecords, forKey: .habitRecords)
        try values.encodeIfPresent(suspendedWorkRemaining, forKey: .suspendedWorkRemaining)
        try values.encodeIfPresent(suspendedWorkDuration, forKey: .suspendedWorkDuration)
    }
}

struct ScheduleViewState: Equatable, Sendable {
    var phase: ActivePhase
    var remaining: TimeInterval
    var duration: TimeInterval
    var pauseReasons: Set<PauseReason>
    var manualPauseUntil: Date? = nil
    var content: BreakContent?
    /// Non-nil when eye/stand are both disabled and the main timer is tracking
    /// the next due habit reminder instead.
    var primaryHabitID: String? = nil

    var isPaused: Bool { !pauseReasons.isEmpty }
    var isStopped: Bool { phase == .stopped }
}
