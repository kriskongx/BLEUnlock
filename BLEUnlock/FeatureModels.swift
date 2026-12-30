import Foundation
import CoreAudio
import CoreMediaIO
import CommonCrypto
import Security

// MARK: - Proximity Unlock Mode

enum ProximityUnlockMode: String, CaseIterable, Identifiable, Codable {
    case adaptive
    case password
    case appleWatch
    case wakeOnly

    var id: String { rawValue }

    static func from(
        wakeWithoutUnlocking: Bool,
        triggerWatchUnlock: Bool,
        adaptiveWatchFallback: Bool = false
    ) -> ProximityUnlockMode {
        if adaptiveWatchFallback {
            return .adaptive
        }
        if wakeWithoutUnlocking {
            return triggerWatchUnlock ? .appleWatch : .wakeOnly
        }
        return .password
    }

    var flags: (wakeWithoutUnlocking: Bool, triggerWatchUnlock: Bool, adaptiveWatchFallback: Bool) {
        switch self {
        case .adaptive:
            return (true, true, true)
        case .password:
            return (false, false, false)
        case .appleWatch:
            return (true, true, false)
        case .wakeOnly:
            return (true, false, false)
        }
    }

    var usesWatchUnlock: Bool {
        self == .appleWatch || self == .adaptive
    }

    var requiresAccessibility: Bool {
        self != .wakeOnly
    }
}

// MARK: - Adaptive Unlock Fallback Policy

enum AdaptiveUnlockPolicy {
    static let defaultFallbackDelaySeconds: Int = 4
    static let supportedFallbackDelayOptions: [Int] = [3, 4, 5, 6, 8]

    enum Decision: Equatable {
        case waitForWatch(remaining: TimeInterval)
        case fallbackToPassword
        case skipNoPassword
        case stop
    }

    static func clampedFallbackDelay(_ seconds: Int) -> Int {
        guard seconds > 0 else { return defaultFallbackDelaySeconds }
        return max(3, min(10, seconds))
    }

    static func evaluateFallback(
        mode: ProximityUnlockMode,
        screenLocked: Bool,
        elapsedSinceFirstWatchTrigger: TimeInterval,
        fallbackDelaySeconds: Int,
        hasStoredPassword: Bool,
        alreadyFellBack: Bool
    ) -> Decision {
        guard mode == .adaptive, screenLocked, !alreadyFellBack else {
            return .stop
        }
        let targetDelay = TimeInterval(clampedFallbackDelay(fallbackDelaySeconds))
        let remaining = targetDelay - max(0, elapsedSinceFirstWatchTrigger)
        if remaining > 0.05 {
            return .waitForWatch(remaining: remaining)
        }
        return hasStoredPassword ? .fallbackToPassword : .skipNoPassword
    }

    /// Fast-path decision for Adaptive mode: when the user monitors an Apple Watch
    /// alongside other devices (e.g. iPhone / AirPods), and a non-Watch device
    /// triggers unlock while no monitored Apple Watch is nearby, skip waiting for
    /// Apple Watch and type the Keychain password immediately.
    static func shouldFastFallback(
        mode: ProximityUnlockMode,
        hasMonitoredWatch: Bool,
        isAnyWatchNearby: Bool,
        triggerIsWatch: Bool,
        hasStoredPassword: Bool,
        circuitBreakerOpen: Bool
    ) -> Bool {
        guard mode == .adaptive,
              hasMonitoredWatch,
              !isAnyWatchNearby,
              !triggerIsWatch,
              hasStoredPassword,
              !circuitBreakerOpen else {
            return false
        }
        return true
    }
}

// MARK: - Password Unlock Failure Circuit Breaker

struct PasswordUnlockCircuitBreaker: Equatable {
    let maxConsecutiveFailures: Int
    private(set) var consecutiveFailures: Int = 0
    private(set) var isTripped: Bool = false

    init(maxConsecutiveFailures: Int = 2) {
        self.maxConsecutiveFailures = max(1, maxConsecutiveFailures)
    }

    /// Records a failed automatic password unlock attempt.
    /// Returns `true` on the exact failure that trips the breaker.
    @discardableResult
    mutating func recordFailure() -> Bool {
        consecutiveFailures += 1
        if !isTripped && consecutiveFailures >= maxConsecutiveFailures {
            isTripped = true
            return true
        }
        return false
    }

    mutating func reset() {
        consecutiveFailures = 0
        isTripped = false
    }
}

// MARK: - Clamshell Unlock Guard Policy

enum ClamshellUnlockGuard {
    /// Returns `true` when the laptop lid is physically closed AND no external
    /// display is connected, so proximity wake/unlock should be skipped.
    static func shouldSkipUnlock(clamshellClosed: Bool, hasExternalDisplay: Bool) -> Bool {
        clamshellClosed && !hasExternalDisplay
    }
}

// MARK: - Screen lock confirmation

struct ScreenLockRequest {
    enum Source: Equatable {
        case automatic(ProximityLockReason), manual, antiTamper
    }

    enum Action: Equatable {
        case wait, retry, confirmed, unconfirmed
    }

    let source: Source
    let device: UUID?
    let rssi: Int?
    let screensaver: Bool
    let startedAt: TimeInterval
    private(set) var retried = false

    /// A successful API call (including launching ScreenSaverEngine) only
    /// acknowledges submission. The session itself has to become locked.
    mutating func poll(now: TimeInterval, locked: Bool, canRetry: () -> Bool) -> Action {
        if locked { return .confirmed }
        let elapsed = now - startedAt
        if screensaver { return elapsed >= 10 ? .unconfirmed : .wait }
        if elapsed >= 4 { return .unconfirmed }
        guard elapsed >= 2, !retried else { return .wait }
        guard canRetry() else { return .unconfirmed }
        retried = true
        return .retry
    }
}

// MARK: - Intruder / Non-BLE Unlock Alert Policy

enum IntruderAlertPolicy {
    /// Determines whether a non-BLE manual screen unlock should fire the `intruded`
    /// alert & anti-tamper actions (snapshot, alarm sound, auto-relock).
    /// - Never triggers when no devices are monitored.
    /// - When away (`!deviceNearby`), triggers even in Lock-Only / Wake-Only modes
    ///   so high-security lock-only users still get full anti-tamper protection.
    /// - When nearby (`deviceNearby`), only triggers if automatic BLE unlock is active
    ///   and the user explicitly disabled "only alert when away".
    static func shouldTrigger(
        hasMonitoredDevices: Bool,
        autoUnlockEnabled: Bool,
        unlockMode: ProximityUnlockMode,
        deviceNearby: Bool,
        onlyWhenAway: Bool
    ) -> Bool {
        guard hasMonitoredDevices else { return false }
        if !deviceNearby {
            return true
        }
        return autoUnlockEnabled && unlockMode != .wakeOnly && !onlyWhenAway
    }
}

// MARK: - One-Click Scenario Presets

enum ProximityPreset: String, CaseIterable, Identifiable {
    case office
    case home
    case highSecurity

    var id: String { rawValue }

    var unlockEnabled: Bool {
        self != .highSecurity
    }

    var unlockRSSI: Int {
        switch self {
        case .office: return -60
        case .home: return -68
        case .highSecurity: return -100
        }
    }

    var lockRSSI: Int {
        switch self {
        case .office: return -78
        case .home: return -88
        case .highSecurity: return -70
        }
    }

    var lockDelay: Int {
        switch self {
        case .office: return 5
        case .home: return 15
        case .highSecurity: return 2
        }
    }

    var signalTimeout: Int {
        switch self {
        case .office: return 60
        case .home: return 120
        case .highSecurity: return 30
        }
    }

    var unlockMode: ProximityUnlockMode {
        switch self {
        case .office, .home: return .adaptive
        case .highSecurity: return .wakeOnly
        }
    }

    var preventLockWhileActive: Bool {
        self != .highSecurity
    }

    var userActivityGraceSeconds: Int {
        switch self {
        case .office: return 30
        case .home: return 60
        case .highSecurity: return 15
        }
    }

    var preLockCountdownSeconds: Int {
        switch self {
        case .office, .highSecurity: return 3
        case .home: return 5
        }
    }

    static func matching(
        unlockEnabled: Bool,
        unlockRSSI: Int,
        lockEnabled: Bool,
        lockRSSI: Int,
        lockDelay: Int
    ) -> ProximityPreset? {
        guard lockEnabled else { return nil }
        return allCases.first { preset in
            preset.unlockEnabled == unlockEnabled
                && (!unlockEnabled || preset.unlockRSSI == unlockRSSI)
                && preset.lockRSSI == lockRSSI
                && preset.lockDelay == lockDelay
        }
    }
}

/// Captures the user's custom proximity/behavior settings right before applying a
/// one-click `ProximityPreset`, so clicking the active preset again restores them.
struct PrePresetSnapshot: Codable, Equatable {
    var unlockRSSI: Int
    var lockRSSI: Int
    var lockDelay: Int
    var signalTimeout: Int
    var lockOnSignalLoss: Bool
    var unlockModeRaw: String
    var preventLockWhileActive: Bool
    var userActivityGraceSeconds: Int
    var showPreLockCountdown: Bool
    var preLockCountdownSeconds: Int

    /// Standard custom fallback used when unchecking a preset that was already active
    /// without a saved pre-preset snapshot (guaranteed not to match any preset).
    static let standardDefault = PrePresetSnapshot(
        unlockRSSI: -50,
        lockRSSI: -60,
        lockDelay: 5,
        signalTimeout: 60,
        lockOnSignalLoss: true,
        unlockModeRaw: ProximityUnlockMode.adaptive.rawValue,
        preventLockWhileActive: true,
        userActivityGraceSeconds: UserActivityIdleGuard.defaultGraceSeconds,
        showPreLockCountdown: true,
        preLockCountdownSeconds: 3
    )
}

// MARK: - User Input Idle Guard & False-Lock Advisor

enum UserActivityIdleGuard {
    static let supportedGraceOptions: [Int] = [15, 30, 60, 120]
    static let defaultGraceSeconds: Int = 30

    static func normalizedGraceSeconds(_ raw: Int) -> Int {
        max(5, min(600, raw))
    }

    static func effectiveThreshold(graceSeconds: Int, lockDelay: TimeInterval) -> TimeInterval {
        max(Double(normalizedGraceSeconds(graceSeconds)), max(0, lockDelay))
    }

    static func shouldDeferLock(
        enabled: Bool,
        idleSeconds: TimeInterval,
        graceSeconds: Int,
        lockDelay: TimeInterval
    ) -> Bool {
        guard enabled else { return false }
        return idleSeconds < effectiveThreshold(graceSeconds: graceSeconds, lockDelay: lockDelay)
    }
}

struct FalseLockSuggestion: Equatable {
    let eventCount: Int
    let medianRSSI: Int?
    let recommendedLockRSSI: Int
}

struct FalseLockAdvisor {
    struct Sample: Equatable {
        let timestamp: TimeInterval
        let rssi: Int?
    }

    private(set) var samples: [Sample] = []
    private(set) var dismissedUntil: TimeInterval = 0
    private(set) var scope: LearningScope?

    mutating func select(_ newScope: LearningScope) {
        guard newScope != scope else { return }
        reset()
        scope = newScope
    }

    let rollingWindowSeconds: TimeInterval
    let triggerThresholdCount: Int
    let quickManualUnlockWindowSeconds: TimeInterval
    let dismissCooldownSeconds: TimeInterval

    init(
        rollingWindowSeconds: TimeInterval = 24 * 3600,
        triggerThresholdCount: Int = 2,
        quickManualUnlockWindowSeconds: TimeInterval = 15,
        dismissCooldownSeconds: TimeInterval = 24 * 3600
    ) {
        self.rollingWindowSeconds = rollingWindowSeconds
        self.triggerThresholdCount = triggerThresholdCount
        self.quickManualUnlockWindowSeconds = quickManualUnlockWindowSeconds
        self.dismissCooldownSeconds = dismissCooldownSeconds
    }

    mutating func recordCountdownCanceled(at now: TimeInterval, rssi: Int?) {
        prune(now: now)
        samples.append(Sample(timestamp: now, rssi: rssi))
    }

    mutating func recordManualUnlock(at now: TimeInterval, secondsSinceAutoLock: TimeInterval?, rssi: Int?) {
        guard let elapsed = secondsSinceAutoLock,
              elapsed >= 0,
              elapsed <= quickManualUnlockWindowSeconds else {
            return
        }
        prune(now: now)
        samples.append(Sample(timestamp: now, rssi: rssi))
    }

    mutating func dismiss(at now: TimeInterval) {
        dismissedUntil = now + dismissCooldownSeconds
        samples.removeAll()
    }

    mutating func reset() {
        samples.removeAll()
        dismissedUntil = 0
        scope = nil
    }

    mutating func suggestion(
        now: TimeInterval,
        currentLockRSSI: Int,
        lockDisabledValue: Int = -100
    ) -> FalseLockSuggestion? {
        prune(now: now)
        guard currentLockRSSI != lockDisabledValue else { return nil }
        guard now >= dismissedUntil else { return nil }
        guard samples.count >= triggerThresholdCount else { return nil }

        let rssiValues = samples.compactMap(\.rssi).sorted()
        let median: Int? = rssiValues.isEmpty ? nil : rssiValues[rssiValues.count / 2]
        // Aim just below the observed weak signal. Limit each adjustment
        // so an isolated deep fade cannot disable effective locking.
        guard let median else { return nil }
        let relaxed = max(-95, currentLockRSSI - 8, min(currentLockRSSI - 2, median - 1))
        guard relaxed < currentLockRSSI else { return nil }
        return FalseLockSuggestion(
            eventCount: samples.count,
            medianRSSI: median,
            recommendedLockRSSI: relaxed
        )
    }

    private mutating func prune(now: TimeInterval) {
        let cutoff = now - rollingWindowSeconds
        samples.removeAll { $0.timestamp < cutoff }
    }
}

// MARK: - Per-Device Proximity Role

enum DeviceRole: String, CaseIterable, Identifiable, Codable {
    case both = "both"
    case unlockOnly = "unlockOnly"
    case lockOnly = "lockOnly"

    var id: String { rawValue }

    var allowsUnlock: Bool {
        self == .both || self == .unlockOnly
    }

    var allowsLock: Bool {
        self == .both || self == .lockOnly
    }
}

// MARK: - Custom Script Trigger Events

enum ScriptTriggerEvent: String, CaseIterable, Identifiable, Codable {
    case away = "away"
    case lost = "lost"
    case manual = "manual"
    case unlocked = "unlocked"
    case intruded = "intruded"
    case powerUnplugged = "power_unplugged"

    var id: String { rawValue }

    static let allSet: Set<ScriptTriggerEvent> = Set(allCases)

    static func from(arg: String) -> ScriptTriggerEvent? {
        ScriptTriggerEvent(rawValue: arg)
    }
}

enum ActivityEventKind: String, Codable {
    case lockedAway
    case lockedSignalLost
    case lockedManual
    case lockedAntiTamper
    case lockUnconfirmed
    case unlocked
    case woke
    case paused
    case resumed
    case lockCanceled
    case scriptExecuted
    case scriptFailed
    case intruded
    case powerUnplugged
}

struct ActivityEvent: Identifiable, Equatable, Codable {
    let id: UUID
    let date: Date
    let kind: ActivityEventKind
    let deviceName: String?
    let rssi: Int?
    let detail: String?

    init(id: UUID = UUID(), date: Date, kind: ActivityEventKind, deviceName: String? = nil, rssi: Int? = nil, detail: String? = nil) {
        self.id = id
        self.date = date
        self.kind = kind
        self.deviceName = deviceName
        self.rssi = rssi
        self.detail = detail
    }
}

// MARK: - Auto-Lock Active Schedule

struct AutoLockSchedule: Codable, Equatable {
    var enabled: Bool
    var startHour: Int
    var startMinute: Int
    var endHour: Int
    var endMinute: Int
    /// Calendar weekdays (1 = Sunday, 2 = Monday, ..., 7 = Saturday).
    var activeWeekdays: Set<Int>

    static let defaultSchedule = AutoLockSchedule(
        enabled: false,
        startHour: 9,
        startMinute: 0,
        endHour: 19,
        endMinute: 0,
        activeWeekdays: [2, 3, 4, 5, 6]
    )

    static let allWeekdays: Set<Int> = [1, 2, 3, 4, 5, 6, 7]
    static let workWeekdays: Set<Int> = [2, 3, 4, 5, 6]

    var startTotalMinutes: Int {
        max(0, min(23, startHour)) * 60 + max(0, min(59, startMinute))
    }

    var endTotalMinutes: Int {
        max(0, min(23, endHour)) * 60 + max(0, min(59, endMinute))
    }

    var formattedRange: String {
        String(format: "%02d:%02d – %02d:%02d",
               max(0, min(23, startHour)),
               max(0, min(59, startMinute)),
               max(0, min(23, endHour)),
               max(0, min(59, endMinute)))
    }

    /// Returns true if auto-lock is allowed at `date`.
    /// When `enabled == false`, always returns true (active 24/7).
    /// Supports both daytime windows (09:00–19:00) and overnight windows (22:00–07:00).
    func isActive(at date: Date, calendar: Calendar = .current) -> Bool {
        guard enabled else { return true }
        guard !activeWeekdays.isEmpty else { return false }

        let comps = calendar.dateComponents([.weekday, .hour, .minute], from: date)
        guard let weekday = comps.weekday, let hour = comps.hour, let minute = comps.minute else {
            return true
        }
        let nowMin = hour * 60 + minute
        let start = startTotalMinutes
        let end = endTotalMinutes

        if start == end {
            return activeWeekdays.contains(weekday)
        }
        if start < end {
            return activeWeekdays.contains(weekday) && nowMin >= start && nowMin < end
        } else {
            // Overnight range (e.g., 22:00 – 07:00):
            // Evening half belongs to `weekday`; early-morning half belongs to previous day.
            if nowMin >= start {
                return activeWeekdays.contains(weekday)
            } else if nowMin < end {
                let prevWeekday = weekday == 1 ? 7 : (weekday - 1)
                return activeWeekdays.contains(prevWeekday)
            }
            return false
        }
    }
}

// MARK: - RSSI Sparkline History Buffer

struct RSSISamplePoint: Equatable {
    let uptime: TimeInterval
    let rssi: Int
    // Replay feeds the original calibrated input through ProximityEvidence once.
    // The chart and CSV continue to display the median-filtered value.
    let inputRSSI: Int

    init(uptime: TimeInterval, rssi: Int, inputRSSI: Int? = nil) {
        self.uptime = uptime
        self.rssi = rssi
        self.inputRSSI = inputRSSI ?? rssi
    }
}

struct RSSIChartEventMarker: Identifiable, Equatable {
    let id: UUID
    let uptime: TimeInterval
    let kind: ActivityEventKind
    let deviceName: String?
    let rssi: Int?

    static func markers(
        from events: [ActivityEvent],
        nowDate: Date,
        nowUptime: TimeInterval,
        windowSeconds: TimeInterval
    ) -> [RSSIChartEventMarker] {
        let relevantKinds: Set<ActivityEventKind> = [
            .unlocked, .woke, .lockedAway, .lockedSignalLost, .lockCanceled, .intruded
        ]
        return events.compactMap { event -> RSSIChartEventMarker? in
            guard relevantKinds.contains(event.kind) else { return nil }
            let age = nowDate.timeIntervalSince(event.date)
            guard age >= -1.0, age <= windowSeconds else { return nil }
            let uptime = nowUptime - max(0, age)
            return RSSIChartEventMarker(
                id: event.id,
                uptime: uptime,
                kind: event.kind,
                deviceName: event.deviceName,
                rssi: event.rssi
            )
        }.sorted { $0.uptime < $1.uptime }
    }
}

enum RSSIChartTimeRange: Int, CaseIterable, Identifiable {
    case oneMinute = 60
    case fiveMinutes = 300
    case fifteenMinutes = 900
    case thirtyMinutes = 1800

    var id: Int { rawValue }
    var duration: TimeInterval { TimeInterval(rawValue) }

    static let defaultRange: RSSIChartTimeRange = .fiveMinutes
    static let maxWindowSeconds: TimeInterval = TimeInterval(RSSIChartTimeRange.thirtyMinutes.rawValue)

    var csvTag: String {
        switch self {
        case .oneMinute: return "1m"
        case .fiveMinutes: return "5m"
        case .fifteenMinutes: return "15m"
        case .thirtyMinutes: return "30m"
        }
    }

    var xAxisTicks: [(Double, String)] {
        switch self {
        case .oneMinute:
            return [(0.0, "-60s"), (0.25, "-45s"), (0.5, "-30s"), (0.75, "-15s")]
        case .fiveMinutes:
            return [(0.0, "-5m"), (0.2, "-4m"), (0.4, "-3m"), (0.6, "-2m"), (0.8, "-1m")]
        case .fifteenMinutes:
            return [(0.0, "-15m"), (0.2, "-12m"), (0.4, "-9m"), (0.6, "-6m"), (0.8, "-3m")]
        case .thirtyMinutes:
            return [(0.0, "-30m"), (0.2, "-24m"), (0.4, "-18m"), (0.6, "-12m"), (0.8, "-6m")]
        }
    }

    static func formatAge(_ seconds: TimeInterval) -> String {
        let clamped = max(0, seconds)
        if clamped < 60 {
            return String(format: "%.1fs", clamped)
        }
        let totalSecs = Int(clamped.rounded())
        let mins = totalSecs / 60
        let secs = totalSecs % 60
        return String(format: "%dm %02ds", mins, secs)
    }
}

final class RSSIHistoryStore {
    private struct Buffer {
        var points: [RSSISamplePoint] = []
        var head: Int = 0

        var activeCount: Int { points.count - head }
    }

    private var buffersByUUID: [UUID: Buffer] = [:]
    private let windowSeconds: TimeInterval
    private let maxSamplesPerDevice: Int

    init(windowSeconds: TimeInterval = RSSIChartTimeRange.maxWindowSeconds, maxSamplesPerDevice: Int = 3600) {
        self.windowSeconds = windowSeconds
        self.maxSamplesPerDevice = maxSamplesPerDevice
    }

    func append(uuid: UUID, rssi: Int, uptime: TimeInterval, inputRSSI: Int? = nil) {
        // Keep real observations even when the displayed median is unchanged.
        // Removing the buffer before mutating avoids copy-on-write duplication,
        // and advancing a head index avoids O(n) Array shifting on every packet.
        var buffer = buffersByUUID.removeValue(forKey: uuid) ?? Buffer()
        buffer.points.append(RSSISamplePoint(uptime: uptime, rssi: rssi, inputRSSI: inputRSSI))
        let cutoff = uptime - windowSeconds
        while buffer.head < buffer.points.count && buffer.points[buffer.head].uptime < cutoff {
            buffer.head += 1
        }
        if buffer.activeCount > maxSamplesPerDevice {
            buffer.head = buffer.points.count - maxSamplesPerDevice
        }
        if buffer.head >= 256 && buffer.head * 2 >= buffer.points.count {
            buffer.points.removeFirst(buffer.head)
            buffer.head = 0
        }
        buffersByUUID[uuid] = buffer
    }

    func samples(for uuid: UUID, now: TimeInterval, windowSeconds customWindow: TimeInterval? = nil) -> [RSSISamplePoint] {
        guard let buffer = buffersByUUID[uuid], buffer.head < buffer.points.count else { return [] }
        let effectiveWindow = min(windowSeconds, max(1.0, customWindow ?? windowSeconds))
        let cutoff = now - effectiveWindow
        return buffer.points[buffer.head...].filter { $0.uptime >= cutoff && $0.uptime <= now }
    }

    func remap(from oldUUID: UUID, to newUUID: UUID) {
        guard oldUUID != newUUID, let existing = buffersByUUID.removeValue(forKey: oldUUID) else { return }
        // Merge instead of overwrite: the new UUID may already hold samples
        // collected before the remap happened.
        let existingSlice = existing.head < existing.points.count ? Array(existing.points[existing.head...]) : []
        let targetSlice: [RSSISamplePoint]
        if let target = buffersByUUID[newUUID], target.head < target.points.count {
            targetSlice = Array(target.points[target.head...])
        } else {
            targetSlice = []
        }
        var merged = existingSlice + targetSlice
        merged.sort { $0.uptime < $1.uptime }
        if merged.count > maxSamplesPerDevice {
            merged.removeFirst(merged.count - maxSamplesPerDevice)
        }
        buffersByUUID[newUUID] = Buffer(points: merged, head: 0)
    }

    func prune(keeping validUUIDs: Set<UUID>) {
        buffersByUUID = buffersByUUID.filter { validUUIDs.contains($0.key) }
    }
}

// MARK: - URL Scheme Actions (bleunlock://...)

enum BLEUnlockURLAction: Equatable {
    case lock
    case pause(minutes: Int?) // nil => use default preset; 0 => indefinite; >0 => minutes
    case resume
    case togglePause
    case openLogs
    case openSettings
    case togglePopover
    case runScript(name: String)
    case passive(enabled: Bool?) // nil => toggle
    case webdavBackup
    case profile(name: String?) // nil or "default" => reset to base
    case openScripts
    case openNotifications
    case openActivityHistory
    case openCalibration
    case exportStatus

    static func parse(_ url: URL) -> BLEUnlockURLAction? {
        guard url.scheme?.lowercased() == "bleunlock" else { return nil }
        let host = (url.host ?? "").lowercased()
        let pathPart = url.path.trimmingCharacters(in: CharacterSet(charactersIn: "/")).lowercased()
        let command = !host.isEmpty ? host : pathPart
        let queryItems = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []

        switch command {
        case "lock", "locknow":
            return .lock
        case "pause":
            if let rawMins = queryItems.first(where: { $0.name.lowercased() == "minutes" || $0.name.lowercased() == "m" })?.value {
                if rawMins.lowercased() == "indefinite" || rawMins.lowercased() == "forever" || rawMins == "0" {
                    return .pause(minutes: 0)
                }
                if let mins = Int(rawMins), mins > 0 {
                    return .pause(minutes: min(24 * 60, mins))
                }
            }
            return .pause(minutes: nil)
        case "resume", "unpause":
            return .resume
        case "toggle-pause", "togglepause":
            return .togglePause
        case "logs", "diagnostics", "log":
            return .openLogs
        case "settings", "preferences", "prefs":
            return .openSettings
        case "toggle", "popover", "open":
            return .togglePopover
        case "run-script", "runscript", "script":
            let name = queryItems.first(where: { $0.name.lowercased() == "name" || $0.name.lowercased() == "script" })?.value?
                .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            guard !name.isEmpty else { return nil }
            return .runScript(name: name)
        case "passive":
            if let raw = queryItems.first(where: { $0.name.lowercased() == "on" || $0.name.lowercased() == "enabled" || $0.name.lowercased() == "state" })?.value?.lowercased() {
                if ["1", "true", "on", "yes"].contains(raw) {
                    return .passive(enabled: true)
                }
                if ["0", "false", "off", "no"].contains(raw) {
                    return .passive(enabled: false)
                }
            }
            return .passive(enabled: nil)
        case "webdav-backup", "backup", "sync-webdav":
            return .webdavBackup
        case "profile":
            let raw = queryItems.first(where: { $0.name.lowercased() == "name" })?.value?
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if let raw = raw, !raw.isEmpty, raw.lowercased() != "default" {
                return .profile(name: raw)
            }
            return .profile(name: nil)
        case "scripts":
            return .openScripts
        case "notifications", "notify":
            return .openNotifications
        case "events", "history", "activity":
            return .openActivityHistory
        case "calibrate", "calibration":
            return .openCalibration
        case "status", "export-status":
            return .exportStatus
        default:
            return nil
        }
    }
}

// MARK: - Configuration Backup Schema (JSON Export / Import, excludes Keychain password)

struct BLEUnlockBackupConfig: Codable, Equatable {
    var schemaVersion: Int = 1
    var exportedAt: Date = Date()

    // Proximity
    var unlockRSSI: Int
    var lockRSSI: Int
    var unlockDeviceLogic: String
    var lockDeviceLogic: String
    var lockDelay: Int
    var signalTimeout: Int
    var lockOnSignalLoss: Bool
    var thresholdRSSI: Int
    var passiveMode: Bool

    // Behavior & Guards
    var preventLockWhileActive: Bool
    var userActivityGraceSeconds: Int? = nil
    var preventLockDuringPresentation: Bool
    var ignoredAssertionProcesses: [String]
    var preventLockDuringCall: Bool
    var trustedAudioGuardEnabled: Bool? = nil
    var trustedAudioDevices: [String]? = nil
    var showPreLockCountdown: Bool
    var preLockCountdownSeconds: Int
    var preLockSnoozeSeconds: Int
    var manualLockGraceSeconds: Int
    var wakeOnProximity: Bool
    var wakeWithoutUnlocking: Bool
    var triggerWatchUnlock: Bool
    var adaptiveUnlockFallback: Bool? = nil
    var adaptiveWatchFallbackSeconds: Int? = nil
    var pauseNowPlaying: Bool
    var enabledMediaApps: [String]? = nil
    var muteAudioOnLock: Bool
    var useScreensaver: Bool
    var sleepDisplay: Bool
    var trustedWiFiSSIDs: [String]
    var autoLockSchedule: AutoLockSchedule

    // Scripts & UI
    var customScriptEnabled: Bool
    var customScriptsData: Data?
    var notifyOnScriptFailure: Bool?
    var notifyOnScriptSuccess: Bool? = nil
    var eventNotificationsEnabled: Bool?
    var eventNotificationChannelsData: Data?
    var notificationQuietHours: NotificationQuietHours?
    var notificationTemplate: NotificationTemplateConfig?
    var intrudedOnlyWhenAway: Bool?
    var wifiProfilesData: Data?
    var appLockGuardRulesData: Data? = nil
    var intruderSnapshotEnabled: Bool? = nil
    var intruderSnapshotSendToNotifications: Bool? = nil
    var antiTamperPlayAlarmSound: Bool? = nil
    var antiTamperRelockOnIntruder: Bool? = nil
    var powerUnplugAlertEnabled: Bool? = nil
    var returnBriefSettings: ReturnBriefSettings? = nil
    var weeklyReportConfig: WeeklyReportConfig? = nil
    var externalStatusExportEnabled: Bool? = nil
    var sanitizedSensitiveTokens: Bool?
    var defaultPausePreset: Int
    var menuBarDisplayStyle: String
    var showInDock: Bool
    var autoCheckUpdates: Bool
    var topQuickActionsData: Data?

    // Device Customizations (by canonical MAC)
    var deviceAliases: [String: String]
    var deviceRSSIOffsets: [String: Int]
    var deviceRoles: [String: String]

    // Shortcuts (action rawValue -> KeyCombo JSON Data)
    var shortcutsData: [String: Data]
}

// MARK: - Script Argument Parsing & Device Model Label Formatting

enum ScriptArgumentParser {
    /// Splits a shell-style argument string into tokens, respecting single quotes, double quotes,
    /// and backslash escapes, then expands `{event}`, `{rssi}`, `{device}`, and `{id}` placeholders.
    static func parse(
        _ raw: String,
        event: String,
        rssi: String = "",
        device: String = "",
        deviceID: String = ""
    ) -> [String] {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }

        var tokens: [String] = []
        var current = ""
        var inSingleQuote = false
        var inDoubleQuote = false
        var escaping = false
        var hasContent = false

        for ch in trimmed {
            if escaping {
                current.append(ch)
                escaping = false
                hasContent = true
                continue
            }
            if inSingleQuote {
                if ch == "'" {
                    inSingleQuote = false
                } else {
                    current.append(ch)
                    hasContent = true
                }
                continue
            }
            if inDoubleQuote {
                if ch == "\\" {
                    escaping = true
                } else if ch == "\"" {
                    inDoubleQuote = false
                } else {
                    current.append(ch)
                    hasContent = true
                }
                continue
            }

            if ch == "\\" {
                escaping = true
                hasContent = true
            } else if ch == "'" {
                inSingleQuote = true
                hasContent = true
            } else if ch == "\"" {
                inDoubleQuote = true
                hasContent = true
            } else if ch.isWhitespace {
                if hasContent {
                    tokens.append(current)
                    current = ""
                    hasContent = false
                }
            } else {
                current.append(ch)
                hasContent = true
            }
        }
        if escaping {
            current.append("\\")
        }
        if hasContent {
            tokens.append(current)
        }

        return tokens.map { token in
            token
                .replacingOccurrences(of: "{event}", with: event)
                .replacingOccurrences(of: "{rssi}", with: rssi)
                .replacingOccurrences(of: "{device}", with: device)
                .replacingOccurrences(of: "{id}", with: deviceID)
        }
    }
}

enum DeviceModelFormatter {
    /// Produces a compact model tag for tight spaces (like pill tabs), avoiding redundancy when the
    /// device name already includes the product family (e.g. "Mr.Kong Iphone" + "iPhone 13 Pro" -> "13 Pro").
    static func compactModelLabel(model: String?, deviceName: String) -> String? {
        guard let rawModel = model?.trimmingCharacters(in: .whitespacesAndNewlines),
              !rawModel.isEmpty else { return nil }
        let lowerName = deviceName.lowercased()
        let lowerModel = rawModel.lowercased()
        if lowerName.contains(lowerModel) {
            return nil
        }
        let prefixes: [(prefix: String, familyKeyword: String)] = [
            ("Apple Watch ", "watch"),
            ("iPhone ", "iphone"),
            ("iPad ", "ipad"),
            ("AirPods ", "airpods"),
            ("MacBook ", "macbook")
        ]
        for item in prefixes {
            if lowerModel.hasPrefix(item.prefix.lowercased()) && lowerName.contains(item.familyKeyword) {
                let suffix = String(rawModel.dropFirst(item.prefix.count)).trimmingCharacters(in: .whitespacesAndNewlines)
                if !suffix.isEmpty {
                    return suffix
                }
            }
        }
        return rawModel
    }
}

// MARK: - Script Output ANSI Cleaner & Execution History Model

enum ANSITextCleaner {
    private static let ansiRegex: NSRegularExpression? = {
        // Matches CSI (\e[...m), OSC (\e]...\a or \e]...\e\\), and 2-byte ESC sequences.
        let pattern = #"\x1B(?:\[[0-9;?]*[ -/]*[@-~]|\][^\x07\x1B]*(?:\x07|\x1B\\)|[@-Z\\-_])"#
        return try? NSRegularExpression(pattern: pattern, options: [])
    }()

    static func strip(_ raw: String) -> String {
        guard !raw.isEmpty else { return "" }
        var text = raw
        if let regex = ansiRegex {
            let range = NSRange(text.startIndex..<text.endIndex, in: text)
            text = regex.stringByReplacingMatches(in: text, options: [], range: range, withTemplate: "")
        }
        // Normalize CRLF -> LF, and resolve bare CR progress overwrites per line.
        text = text.replacingOccurrences(of: "\r\n", with: "\n")
        if text.contains("\r") {
            text = text
                .components(separatedBy: "\n")
                .map { line -> String in
                    guard line.contains("\r") else { return line }
                    let parts = line.components(separatedBy: "\r")
                    return parts.last(where: { !$0.isEmpty }) ?? ""
                }
                .joined(separator: "\n")
        }
        return text
    }
}

struct ScriptExecutionRecord: Codable, Identifiable, Equatable {
    var id: UUID
    var scriptId: UUID?
    var scriptName: String
    var scriptPath: String
    var eventLabel: String
    var arguments: [String]
    var startedAt: Date
    var finishedAt: Date?
    var exitCode: Int32?
    var output: String

    init(
        id: UUID = UUID(),
        scriptId: UUID?,
        scriptName: String,
        scriptPath: String,
        eventLabel: String,
        arguments: [String],
        startedAt: Date = Date(),
        finishedAt: Date? = nil,
        exitCode: Int32? = nil,
        output: String = ""
    ) {
        self.id = id
        self.scriptId = scriptId
        self.scriptName = scriptName
        self.scriptPath = scriptPath
        self.eventLabel = eventLabel
        self.arguments = arguments
        self.startedAt = startedAt
        self.finishedAt = finishedAt
        self.exitCode = exitCode
        self.output = output
    }

    var isRunning: Bool {
        finishedAt == nil
    }

    var isSuccess: Bool {
        exitCode == 0
    }

    var durationSeconds: TimeInterval? {
        guard let end = finishedAt else { return nil }
        return max(0, end.timeIntervalSince(startedAt))
    }

    var formattedDuration: String? {
        guard let sec = durationSeconds else { return nil }
        if sec < 1.0 {
            return String(format: "%.1fs", sec)
        }
        let total = Int(sec.rounded())
        if total < 60 {
            return "\(total)s"
        }
        let mins = total / 60
        let rem = total % 60
        return rem > 0 ? "\(mins)m \(rem)s" : "\(mins)m"
    }

    var summaryLine: String {
        let lines = output
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        guard let last = lines.last else { return "" }
        return last.count > 120 ? String(last.prefix(120)) + "…" : last
    }
}


// MARK: - Script Environment Variable Parser

enum ScriptEnvParser {
    /// Parses `KEY=VALUE` lines (ignoring blank lines and `#` comments) into an env dictionary.
    static func parse(_ raw: String) -> [String: String] {
        var result: [String: String] = [:]
        for rawLine in raw.components(separatedBy: .newlines) {
            let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !line.isEmpty, !line.hasPrefix("#") else { continue }
            guard let eqIdx = line.firstIndex(of: "=") else { continue }
            let key = String(line[..<eqIdx]).trimmingCharacters(in: .whitespacesAndNewlines)
            guard !key.isEmpty else { continue }
            var val = String(line[line.index(after: eqIdx)...]).trimmingCharacters(in: .whitespacesAndNewlines)
            if (val.hasPrefix("\"") && val.hasSuffix("\"") && val.count >= 2)
                || (val.hasPrefix("'") && val.hasSuffix("'") && val.count >= 2) {
                val = String(val.dropFirst().dropLast())
            }
            result[key] = val
        }
        return result
    }
}

// MARK: - Wi-Fi Context Profiles

enum ProfilePowerRequirement: String, CaseIterable, Codable, Identifiable {
    case any = "any"
    case acPower = "ac"
    case battery = "battery"

    var id: String { rawValue }
}

struct WiFiProfile: Codable, Identifiable, Equatable {
    var id: UUID
    var name: String
    var enabled: Bool
    var ssids: [String]
    var displayNames: [String]
    var audioDeviceNames: [String]
    var powerRequirement: ProfilePowerRequirement
    var schedule: AutoLockSchedule?
    var onEnterScriptID: UUID?
    var unlockRSSI: Int
    var lockRSSI: Int
    var lockDelay: Int
    var pauseAutoLock: Bool
    var unlockModeRaw: String? // Optional ProximityUnlockMode.rawValue override
    var intrudedOnlyWhenAway: Bool

    init(
        id: UUID = UUID(),
        name: String,
        enabled: Bool = true,
        ssids: [String] = [],
        displayNames: [String] = [],
        audioDeviceNames: [String] = [],
        powerRequirement: ProfilePowerRequirement = .any,
        schedule: AutoLockSchedule? = nil,
        onEnterScriptID: UUID? = nil,
        unlockRSSI: Int = -50,
        lockRSSI: Int = -60,
        lockDelay: Int = 5,
        pauseAutoLock: Bool = false,
        unlockModeRaw: String? = nil,
        intrudedOnlyWhenAway: Bool = true
    ) {
        self.id = id
        self.name = name
        self.enabled = enabled
        self.ssids = ssids
        self.displayNames = displayNames
        self.audioDeviceNames = audioDeviceNames
        self.powerRequirement = powerRequirement
        self.schedule = schedule
        self.onEnterScriptID = onEnterScriptID
        self.unlockRSSI = unlockRSSI
        self.lockRSSI = lockRSSI
        self.lockDelay = lockDelay
        self.pauseAutoLock = pauseAutoLock
        self.unlockModeRaw = unlockModeRaw
        self.intrudedOnlyWhenAway = intrudedOnlyWhenAway
    }

    enum CodingKeys: String, CodingKey {
        case id, name, enabled, ssids, displayNames, audioDeviceNames, powerRequirement, schedule, onEnterScriptID
        case unlockRSSI, lockRSSI, lockDelay, pauseAutoLock, unlockModeRaw, intrudedOnlyWhenAway
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        self.name = try c.decode(String.self, forKey: .name)
        self.enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? true
        self.ssids = try c.decodeIfPresent([String].self, forKey: .ssids) ?? []
        self.displayNames = try c.decodeIfPresent([String].self, forKey: .displayNames) ?? []
        self.audioDeviceNames = try c.decodeIfPresent([String].self, forKey: .audioDeviceNames) ?? []
        self.powerRequirement = try c.decodeIfPresent(ProfilePowerRequirement.self, forKey: .powerRequirement) ?? .any
        self.schedule = try c.decodeIfPresent(AutoLockSchedule.self, forKey: .schedule)
        self.onEnterScriptID = try c.decodeIfPresent(UUID.self, forKey: .onEnterScriptID)
        self.unlockRSSI = try c.decodeIfPresent(Int.self, forKey: .unlockRSSI) ?? -50
        self.lockRSSI = try c.decodeIfPresent(Int.self, forKey: .lockRSSI) ?? -60
        self.lockDelay = try c.decodeIfPresent(Int.self, forKey: .lockDelay) ?? 5
        self.pauseAutoLock = try c.decodeIfPresent(Bool.self, forKey: .pauseAutoLock) ?? false
        self.unlockModeRaw = try c.decodeIfPresent(String.self, forKey: .unlockModeRaw)
        self.intrudedOnlyWhenAway = try c.decodeIfPresent(Bool.self, forKey: .intrudedOnlyWhenAway) ?? true
    }

    func matches(ssid: String) -> Bool {
        matches(ssid: ssid, connectedDisplays: [], connectedAudioDevices: [], onACPower: nil, date: Date())
    }

    func matches(ssid: String, connectedDisplays: [String], onACPower: Bool?) -> Bool {
        matches(ssid: ssid, connectedDisplays: connectedDisplays, connectedAudioDevices: [], onACPower: onACPower, date: Date())
    }

    func matches(
        ssid: String,
        connectedDisplays: [String],
        connectedAudioDevices: [String],
        onACPower: Bool?,
        date: Date = Date()
    ) -> Bool {
        guard enabled else { return false }
        let cleanSSIDs = ssids
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        let cleanDisplays = displayNames
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        let cleanAudio = audioDeviceNames
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        let hasActiveSchedule = schedule?.enabled == true

        guard !cleanSSIDs.isEmpty || !cleanDisplays.isEmpty || !cleanAudio.isEmpty || powerRequirement != .any || hasActiveSchedule else {
            return false
        }

        if !cleanSSIDs.isEmpty {
            let trimmedSSID = ssid.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmedSSID.isEmpty,
                  cleanSSIDs.contains(where: { $0.caseInsensitiveCompare(trimmedSSID) == .orderedSame }) else {
                return false
            }
        }

        if !cleanDisplays.isEmpty {
            let trimmedConnected = connectedDisplays
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
            let displayHit = cleanDisplays.contains { target in
                trimmedConnected.contains { $0.caseInsensitiveCompare(target) == .orderedSame }
            }
            guard displayHit else { return false }
        }

        if !cleanAudio.isEmpty {
            let trimmedAudio = connectedAudioDevices
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
            let audioHit = cleanAudio.contains { target in
                trimmedAudio.contains { $0.caseInsensitiveCompare(target) == .orderedSame }
            }
            guard audioHit else { return false }
        }

        switch powerRequirement {
        case .any:
            break
        case .acPower:
            guard onACPower == true else { return false }
        case .battery:
            guard onACPower == false else { return false }
        }

        if let sched = schedule, sched.enabled {
            guard sched.isActive(at: date) else { return false }
        }

        return true
    }
}

struct BaseProfileSnapshot: Codable, Equatable {
    var unlockRSSI: Int
    var lockRSSI: Int
    var lockDelay: Int
    var wakeWithoutUnlocking: Bool
    var triggerWatchUnlock: Bool
    var adaptiveUnlockFallback: Bool? = nil
    var intrudedOnlyWhenAway: Bool
}

// MARK: - Semantic Version Comparator

enum SemVerComparator {
    static func normalized(_ version: String) -> String {
        let trimmed = version.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.lowercased().hasPrefix("v") {
            return String(trimmed.dropFirst())
        }
        return trimmed
    }

    /// Parses numeric dot-separated version components (ignoring any `-prerelease` / `+build` suffix).
    static func numericComponents(_ version: String) -> [Int] {
        let norm = normalized(version)
        let core = norm.split(whereSeparator: { $0 == "-" || $0 == "+" }).first.map(String.init) ?? norm
        return core.split(separator: ".").map { Int($0) ?? 0 }
    }

    /// Returns true strictly when `remote` is a newer semantic version than `current`.
    static func isNewer(remote: String, than current: String) -> Bool {
        let rParts = numericComponents(remote)
        let cParts = numericComponents(current)
        let count = max(rParts.count, cParts.count)
        guard count > 0 else { return false }
        for i in 0..<count {
            let rv = i < rParts.count ? rParts[i] : 0
            let cv = i < cParts.count ? cParts[i] : 0
            if rv != cv {
                return rv > cv
            }
        }
        // Equal numeric core: a stable release (no prerelease tag) is newer than a prerelease
        let rNorm = normalized(remote)
        let cNorm = normalized(current)
        let rIsPre = rNorm.contains("-")
        let cIsPre = cNorm.contains("-")
        if cIsPre && !rIsPre {
            return true
        }
        return false
    }
}

// MARK: - Interactive Distance Calibration Wizard Calculator

enum DistanceCalibrationQuality: Equatable {
    case good
    case smallGap
    case noisy
}

struct DistanceCalibrationRecommendation: Equatable {
    let nearMedian: Int
    let farMedian: Int
    let nearJitter: Int
    let farJitter: Int
    let recommendedUnlockRSSI: Int
    let recommendedLockRSSI: Int
    let recommendedAwayDelay: Int
    let quality: DistanceCalibrationQuality
}

enum DistanceCalibrationCalculator {
    static func median(of values: [Int]) -> Int? {
        guard !values.isEmpty else { return nil }
        let sorted = values.sorted()
        let mid = sorted.count / 2
        if sorted.count % 2 == 1 {
            return sorted[mid]
        }
        return Int(round(Double(sorted[mid - 1] + sorted[mid]) / 2.0))
    }

    static func jitter(of values: [Int]) -> Int {
        guard values.count >= 2 else { return 0 }
        let sorted = values.sorted()
        let q1 = sorted[sorted.count / 4]
        let q3 = sorted[(sorted.count * 3) / 4]
        return max(0, q3 - q1)
    }

    static func compute(nearSamples: [Int], farSamples: [Int]) -> DistanceCalibrationRecommendation? {
        guard let rawNear = median(of: nearSamples),
              let rawFar = median(of: farSamples) else {
            return nil
        }
        let nearMed = max(rawNear, rawFar)
        let farMed = min(rawNear, rawFar)
        let nearJit = jitter(of: nearSamples)
        let farJit = jitter(of: farSamples)
        let gap = nearMed - farMed

        // Place unlock threshold slightly below near median so normal posture shifts stay unlocked.
        let nearMargin = max(3, min(8, nearJit / 2 + 3))
        var unlockRSSI = max(-90, min(-30, nearMed - nearMargin))

        // Place lock threshold slightly above far median (or with hysteresis below unlock).
        let farMargin = max(2, min(6, farJit / 2 + 2))
        var lockRSSI = max(-98, min(-38, farMed + farMargin))

        let minHysteresis = max(6, min(14, (nearJit + farJit) / 2 + 6))
        if unlockRSSI - lockRSSI < minHysteresis {
            let mid = Int(round(Double(nearMed + farMed) / 2.0))
            unlockRSSI = max(-90, min(-30, mid + minHysteresis / 2))
            lockRSSI = max(-98, min(unlockRSSI - 6, mid - (minHysteresis - minHysteresis / 2)))
        }
        if lockRSSI >= unlockRSSI {
            lockRSSI = max(-98, unlockRSSI - 6)
        }

        let delay: Int
        if farJit >= 10 {
            delay = 15
        } else if farJit >= 5 {
            delay = 5
        } else {
            delay = 2
        }

        let quality: DistanceCalibrationQuality
        if gap < 8 {
            quality = .smallGap
        } else if nearJit >= 10 || farJit >= 10 {
            quality = .noisy
        } else {
            quality = .good
        }

        return DistanceCalibrationRecommendation(
            nearMedian: nearMed,
            farMedian: farMed,
            nearJitter: nearJit,
            farJitter: farJit,
            recommendedUnlockRSSI: unlockRSSI,
            recommendedLockRSSI: lockRSSI,
            recommendedAwayDelay: delay,
            quality: quality
        )
    }

    /// Computes a per-device RSSI offset (clamped to -20...+20 dBm) that aligns
    /// this device's raw near/far midpoint with the global unlock/lock threshold midpoint.
    static func recommendedDeviceOffset(
        nearMedian: Int,
        farMedian: Int,
        currentOffset: Int,
        globalUnlockRSSI: Int,
        globalLockRSSI: Int
    ) -> Int {
        let measuredMid = Int(round(Double(nearMedian + farMedian) / 2.0))
        let rawMid = measuredMid - currentOffset
        let globalMid = Int(round(Double(globalUnlockRSSI + globalLockRSSI) / 2.0))
        return max(-20, min(20, globalMid - rawMid))
    }
}

// MARK: - Running / Frontmost App Lock-Guard Whitelist

enum AppGuardMatchMode: String, CaseIterable, Codable, Identifiable {
    case frontmost = "frontmost"
    case running = "running"

    var id: String { rawValue }
}

struct AppLockGuardRule: Codable, Equatable, Identifiable {
    var id: UUID
    var bundleIdentifier: String
    var appName: String
    var matchMode: AppGuardMatchMode
    var enabled: Bool

    init(
        id: UUID = UUID(),
        bundleIdentifier: String,
        appName: String,
        matchMode: AppGuardMatchMode = .frontmost,
        enabled: Bool = true
    ) {
        self.id = id
        self.bundleIdentifier = bundleIdentifier
        self.appName = appName
        self.matchMode = matchMode
        self.enabled = enabled
    }
}

enum AppLockGuardEvaluator {
    static func matchedRule(
        rules: [AppLockGuardRule],
        frontmostBundleID: String?,
        runningBundleIDs: Set<String>
    ) -> AppLockGuardRule? {
        let lowerFront = frontmostBundleID?.lowercased()
        let lowerRunning = Set(runningBundleIDs.map { $0.lowercased() })
        for rule in rules where rule.enabled {
            let target = rule.bundleIdentifier.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            guard !target.isEmpty else { continue }
            switch rule.matchMode {
            case .frontmost:
                if lowerFront == target {
                    return rule
                }
            case .running:
                if lowerRunning.contains(target) {
                    return rule
                }
            }
        }
        return nil
    }
}

// MARK: - External Ecosystem Status Snapshot (status.json)

struct ExternalDeviceStatus: Codable, Equatable {
    let id: String
    let name: String
    let model: String?
    let deviceKind: String
    let rssi: Int?
    let effectiveRSSI: Int?
    let offset: Int
    let role: String
    let present: Bool
}

struct ExternalWiFiProfileSummary: Codable, Equatable {
    let name: String
    let ssids: [String]
    let displayNames: [String]
    let powerRequirement: String
    let enabled: Bool
    let isActive: Bool
    let unlockRSSI: Int
    let lockRSSI: Int
    let lockDelay: Int
    let pauseAutoLock: Bool
}

struct ExternalScriptSummary: Codable, Equatable {
    let name: String
    let path: String
    let enabled: Bool
    let triggers: [String]
}

struct ExternalStatusSnapshot: Codable, Equatable {
    let schemaVersion: Int
    let updatedAt: String
    let appVersion: String
    let state: String
    let screenLocked: Bool
    let autoLockPaused: Bool
    let pauseRemainingMinutes: Int?
    let passiveMode: Bool
    let unlockRSSI: Int
    let lockRSSI: Int
    let lockDelay: Int
    let signalTimeout: Int
    let lockOnSignalLoss: Bool
    let unlockLogic: String
    let lockLogic: String
    let activeWiFiSSID: String?
    let activeWiFiProfile: String?
    let trustedWiFiActive: Bool
    let trustedWiFiSSIDs: [String]
    let lockGuardReason: String?
    let nearestEffectiveRSSI: Int?
    let monitoredDevices: [ExternalDeviceStatus]
    let wifiProfiles: [ExternalWiFiProfileSummary]
    let customScriptsEnabled: Bool
    let customScripts: [ExternalScriptSummary]
    let eventNotificationsEnabled: Bool
    let enabledNotificationChannels: Int
    let webdavConfigured: Bool
    let webdavLastSyncAt: String?
    let webdavLastSyncSummary: String?
    let appLockGuardCount: Int
    let intruderSnapshotEnabled: Bool
    let intruderSnapshotCount: Int
    let powerUnplugAlertEnabled: Bool
    let unlockMode: String?
    let accessibilityTrusted: Bool?
    let bluetoothAuthorized: Bool?
    let keychainSilentAccessOK: Bool?
    let passwordBreakerTripped: Bool?
    let clamshellClosedWithoutExternalDisplay: Bool?
}

// MARK: - Activity History Insights Aggregator

struct ActivityInsightsDeviceShare: Equatable, Identifiable {
    var id: String { name }
    let name: String
    let count: Int
    let share: Double
}

struct ActivityHistoryInsights: Equatable {
    let todayUnlocks: Int
    let todayLocks: Int
    let weekUnlocks: Int
    let weekLocks: Int
    let weekCanceledLocks: Int
    let weekAlerts: Int
    let topDevices: [ActivityInsightsDeviceShare]
    let highCancelRateHint: Bool
}

enum ActivityHistoryInsightsBuilder {
    /// Extracts the actual trigger device from aggregate labels such as
    /// "全部 4 台设备（最后：Mr.Kong Apple Watch）" / "All 4 devices (last: X)".
    static func normalizedTriggerDeviceName(_ raw: String?) -> String? {
        guard let raw = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else { return nil }
        let patterns = [
            #"（最后：(.+)）$"#,
            #"\(最后[:：]\s*(.+)\)$"#,
            #"\(last:\s*(.+)\)$"#,
        ]
        for pattern in patterns {
            guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { continue }
            let ns = raw as NSString
            if let m = regex.firstMatch(in: raw, range: NSRange(location: 0, length: ns.length)), m.numberOfRanges > 1 {
                let inner = ns.substring(with: m.range(at: 1)).trimmingCharacters(in: .whitespacesAndNewlines)
                if !inner.isEmpty { return inner }
            }
        }
        return raw
    }

    static func build(
        from events: [ActivityEvent],
        now: Date = Date(),
        calendar: Calendar = .current
    ) -> ActivityHistoryInsights {
        let startOfToday = calendar.startOfDay(for: now)
        let sevenDaysAgo = calendar.date(byAdding: .day, value: -7, to: now) ?? now.addingTimeInterval(-7 * 86400)

        var todayUnlocks = 0
        var todayLocks = 0
        var weekUnlocks = 0
        var weekLocks = 0
        var weekCanceledLocks = 0
        var weekAlerts = 0
        var deviceCounts: [String: Int] = [:]

        for ev in events {
            let inToday = ev.date >= startOfToday
            let inWeek = ev.date >= sevenDaysAgo
            guard inWeek else { continue }

            switch ev.kind {
            case .unlocked, .woke:
                weekUnlocks += 1
                if inToday { todayUnlocks += 1 }
                if let name = normalizedTriggerDeviceName(ev.deviceName) {
                    deviceCounts[name, default: 0] += 1
                }
            case .lockedAway, .lockedSignalLost, .lockedManual, .lockedAntiTamper:
                weekLocks += 1
                if inToday { todayLocks += 1 }
                if let name = normalizedTriggerDeviceName(ev.deviceName) {
                    deviceCounts[name, default: 0] += 1
                }
            case .lockCanceled:
                weekCanceledLocks += 1
            case .intruded, .powerUnplugged, .lockUnconfirmed:
                weekAlerts += 1
            default:
                break
            }
        }

        let totalDevTriggers = deviceCounts.values.reduce(0, +)
        let topDevices = deviceCounts
            .sorted { lhs, rhs in
                if lhs.value != rhs.value { return lhs.value > rhs.value }
                return lhs.key.localizedStandardCompare(rhs.key) == .orderedAscending
            }
            .prefix(3)
            .map { name, count in
                ActivityInsightsDeviceShare(
                    name: name,
                    count: count,
                    share: totalDevTriggers > 0 ? Double(count) / Double(totalDevTriggers) : 0
                )
            }

        let totalAutoLockAttempts = weekLocks + weekCanceledLocks
        let highCancel = weekCanceledLocks >= 3 && totalAutoLockAttempts > 0
            && (Double(weekCanceledLocks) / Double(totalAutoLockAttempts)) >= 0.35

        return ActivityHistoryInsights(
            todayUnlocks: todayUnlocks,
            todayLocks: todayLocks,
            weekUnlocks: weekUnlocks,
            weekLocks: weekLocks,
            weekCanceledLocks: weekCanceledLocks,
            weekAlerts: weekAlerts,
            topDevices: topDevices,
            highCancelRateHint: highCancel
        )
    }
}

// MARK: - Diagnostic Bundle Text Redaction

enum DiagnosticTextRedactor {
    /// Masks secrets, tokens, URLs with query parameters/credentials, and local user paths
    /// before exporting a shareable diagnostic bundle.
    static func redact(_ text: String, username: String = NSUserName()) -> String {
        var out = text
        let patterns: [(String, String)] = [
            // URLs with embedded basic auth user:pass@host
            (#"(https?://)([^/\s:@]+):([^/\s@]+)@"#, "$1<redacted>@"),
            // Sensitive query params (token, key, secret, password, access_token, sign)
            (#"([?&](?:token|key|secret|password|passphrase|access_token|sign|webhook|chat_id)=)[^&\s]+"#, "$1<redacted>"),
            // Telegram bot tokens bot123456:ABC...
            (#"bot\d+:[A-Za-z0-9_-]{10,}"#, "bot<redacted>"),
            // Bearer / Basic authorization headers
            (#"(?i)(Authorization:\s*(?:Bearer|Basic)\s+)\S+"#, "$1<redacted>"),
        ]
        for (pattern, template) in patterns {
            if let regex = try? NSRegularExpression(pattern: pattern, options: []) {
                let range = NSRange(location: 0, length: (out as NSString).length)
                out = regex.stringByReplacingMatches(in: out, options: [], range: range, withTemplate: template)
            }
        }
        if !username.isEmpty {
            out = out.replacingOccurrences(of: "/Users/\(username)/", with: "/Users/<user>/")
        }
        return out
    }
}

// MARK: - Debug Console Logging (no-op in Release builds)

@inline(__always)
func bleDebugLog(_ message: @autoclosure () -> String) {
    #if DEBUG
    print(message())
    #endif
}
