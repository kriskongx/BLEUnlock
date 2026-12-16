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
    private var samplesByUUID: [UUID: [RSSISamplePoint]] = [:]
    private let windowSeconds: TimeInterval
    private let maxSamplesPerDevice: Int

    init(windowSeconds: TimeInterval = RSSIChartTimeRange.maxWindowSeconds, maxSamplesPerDevice: Int = 3600) {
        self.windowSeconds = windowSeconds
        self.maxSamplesPerDevice = maxSamplesPerDevice
    }

    func append(uuid: UUID, rssi: Int, uptime: TimeInterval) {
        var list = samplesByUUID[uuid] ?? []
        // Avoid spamming duplicate timestamps faster than 0.35s unless value changed significantly
        if let last = list.last, uptime - last.uptime < 0.35 && last.rssi == rssi {
            return
        }
        list.append(RSSISamplePoint(uptime: uptime, rssi: rssi))
        let cutoff = uptime - windowSeconds
        if let firstValid = list.firstIndex(where: { $0.uptime >= cutoff }), firstValid > 0 {
            list.removeFirst(firstValid)
        }
        if list.count > maxSamplesPerDevice {
            list.removeFirst(list.count - maxSamplesPerDevice)
        }
        samplesByUUID[uuid] = list
    }

    func samples(for uuid: UUID, now: TimeInterval, windowSeconds customWindow: TimeInterval? = nil) -> [RSSISamplePoint] {
        guard let list = samplesByUUID[uuid] else { return [] }
        let effectiveWindow = min(windowSeconds, max(1.0, customWindow ?? windowSeconds))
        let cutoff = now - effectiveWindow
        return list.filter { $0.uptime >= cutoff }
    }

    func remap(from oldUUID: UUID, to newUUID: UUID) {
        guard oldUUID != newUUID, let existing = samplesByUUID.removeValue(forKey: oldUUID) else { return }
        // Merge instead of overwrite: the new UUID may already hold samples
        // collected before the remap happened.
        var merged = existing + (samplesByUUID[newUUID] ?? [])
        merged.sort { $0.uptime < $1.uptime }
        if merged.count > maxSamplesPerDevice {
            merged.removeFirst(merged.count - maxSamplesPerDevice)
        }
        samplesByUUID[newUUID] = merged
    }

    func prune(keeping validUUIDs: Set<UUID>) {
        samplesByUUID = samplesByUUID.filter { validUUIDs.contains($0.key) }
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
    var preventLockDuringPresentation: Bool
    var ignoredAssertionProcesses: [String]
    var preventLockDuringCall: Bool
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
    var muteAudioOnLock: Bool
    var useScreensaver: Bool
    var sleepDisplay: Bool
    var trustedWiFiSSIDs: [String]
    var autoLockSchedule: AutoLockSchedule

    // Scripts & UI
    var customScriptEnabled: Bool
    var customScriptsData: Data?
    var notifyOnScriptFailure: Bool?
    var eventNotificationsEnabled: Bool?
    var eventNotificationChannelsData: Data?
    var notificationQuietHours: NotificationQuietHours?
    var notificationTemplate: NotificationTemplateConfig?
    var intrudedOnlyWhenAway: Bool?
    var wifiProfilesData: Data?
    var appLockGuardRulesData: Data? = nil
    var intruderSnapshotEnabled: Bool? = nil
    var intruderSnapshotSendToNotifications: Bool? = nil
    var powerUnplugAlertEnabled: Bool? = nil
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

// MARK: - Call / Media Active Detector (Microphone & Camera)

enum CallMediaDetector {
    /// Returns a human-readable reason if a microphone or camera is actively in use by any app.
    static func activeCallMediaKind() -> (micActive: Bool, cameraActive: Bool) {
        (isAnyMicrophoneRunning(), isAnyCameraRunning())
    }

    static func isAnyMicrophoneRunning() -> Bool {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDevices,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: 0
        )
        var dataSize: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &dataSize) == noErr,
              dataSize > 0 else {
            return false
        }
        let deviceCount = Int(dataSize) / MemoryLayout<AudioDeviceID>.size
        var deviceIDs = [AudioDeviceID](repeating: 0, count: deviceCount)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &dataSize, &deviceIDs) == noErr else {
            return false
        }

        for deviceID in deviceIDs {
            // Confirm device has at least one input stream
            var streamAddr = AudioObjectPropertyAddress(
                mSelector: kAudioDevicePropertyStreams,
                mScope: kAudioDevicePropertyScopeInput,
                mElement: 0
            )
            var streamSize: UInt32 = 0
            guard AudioObjectGetPropertyDataSize(deviceID, &streamAddr, 0, nil, &streamSize) == noErr,
                  streamSize > 0 else {
                continue
            }

            // Check if the input device is actively running somewhere
            var runningAddr = AudioObjectPropertyAddress(
                mSelector: kAudioDevicePropertyDeviceIsRunningSomewhere,
                mScope: kAudioDevicePropertyScopeInput,
                mElement: 0
            )
            var isRunning: UInt32 = 0
            var runningSize = UInt32(MemoryLayout<UInt32>.size)
            if AudioObjectGetPropertyData(deviceID, &runningAddr, 0, nil, &runningSize, &isRunning) == noErr,
               isRunning != 0 {
                return true
            }
        }
        return false
    }

    static func isAnyCameraRunning() -> Bool {
        var address = CMIOObjectPropertyAddress(
            mSelector: CMIOObjectPropertySelector(kCMIOHardwarePropertyDevices),
            mScope: CMIOObjectPropertyScope(kCMIOObjectPropertyScopeGlobal),
            mElement: CMIOObjectPropertyElement(0)
        )
        var dataSize: UInt32 = 0
        guard CMIOObjectGetPropertyDataSize(CMIOObjectID(kCMIOObjectSystemObject), &address, 0, nil, &dataSize) == noErr,
              dataSize > 0 else {
            return false
        }
        let count = Int(dataSize) / MemoryLayout<CMIODeviceID>.size
        var devices = [CMIODeviceID](repeating: 0, count: count)
        var used: UInt32 = 0
        guard CMIOObjectGetPropertyData(CMIOObjectID(kCMIOObjectSystemObject), &address, 0, nil, dataSize, &used, &devices) == noErr else {
            return false
        }

        for deviceID in devices {
            var runningAddr = CMIOObjectPropertyAddress(
                mSelector: CMIOObjectPropertySelector(kCMIODevicePropertyDeviceIsRunningSomewhere),
                mScope: CMIOObjectPropertyScope(kCMIOObjectPropertyScopeWildcard),
                mElement: CMIOObjectPropertyElement(0)
            )
            var isRunning: UInt32 = 0
            var propUsed: UInt32 = 0
            let propSize = UInt32(MemoryLayout<UInt32>.size)
            if CMIOObjectGetPropertyData(deviceID, &runningAddr, 0, nil, propSize, &propUsed, &isRunning) == noErr,
               isRunning != 0 {
                return true
            }
        }
        return false
    }
}

// MARK: - CoreAudio System Output Mute Controller

enum SystemAudioController {
    private static func defaultOutputDeviceID() -> AudioDeviceID? {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: 0
        )
        var deviceID: AudioDeviceID = 0
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        let status = AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &deviceID)
        guard status == noErr, deviceID != kAudioObjectUnknown else { return nil }
        return deviceID
    }

    static func isMuted() -> Bool? {
        guard let deviceID = defaultOutputDeviceID() else { return nil }
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyMute,
            mScope: kAudioDevicePropertyScopeOutput,
            mElement: 0
        )
        guard AudioObjectHasProperty(deviceID, &address) else { return nil }
        var muted: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        guard AudioObjectGetPropertyData(deviceID, &address, 0, nil, &size, &muted) == noErr else {
            return nil
        }
        return muted != 0
    }

    @discardableResult
    static func setMuted(_ mute: Bool) -> Bool {
        guard let deviceID = defaultOutputDeviceID() else { return false }
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyMute,
            mScope: kAudioDevicePropertyScopeOutput,
            mElement: 0
        )
        guard AudioObjectHasProperty(deviceID, &address) else { return false }
        var settable: DarwinBoolean = false
        guard AudioObjectIsPropertySettable(deviceID, &address, &settable) == noErr, settable.boolValue else {
            return false
        }
        var value: UInt32 = mute ? 1 : 0
        let size = UInt32(MemoryLayout<UInt32>.size)
        return AudioObjectSetPropertyData(deviceID, &address, 0, nil, size, &value) == noErr
    }
}

// MARK: - WebDAV Backup Configuration & Client

struct WebDAVConfig: Codable, Equatable {
    var serverURL: String
    var username: String
    var remoteFileName: String
    var allowInsecureSSL: Bool
    var autoBackupEnabled: Bool
    var keepVersionsCount: Int
    var encryptBackup: Bool
    var excludeSensitiveTokens: Bool
    var lastSyncAt: Date?
    var lastSyncSummary: String?

    init(
        serverURL: String,
        username: String,
        remoteFileName: String,
        allowInsecureSSL: Bool = false,
        autoBackupEnabled: Bool = false,
        keepVersionsCount: Int = 5,
        encryptBackup: Bool = false,
        excludeSensitiveTokens: Bool = false,
        lastSyncAt: Date? = nil,
        lastSyncSummary: String? = nil
    ) {
        self.serverURL = serverURL
        self.username = username
        self.remoteFileName = remoteFileName
        self.allowInsecureSSL = allowInsecureSSL
        self.autoBackupEnabled = autoBackupEnabled
        self.keepVersionsCount = keepVersionsCount
        self.encryptBackup = encryptBackup
        self.excludeSensitiveTokens = excludeSensitiveTokens
        self.lastSyncAt = lastSyncAt
        self.lastSyncSummary = lastSyncSummary
    }

    private enum CodingKeys: String, CodingKey {
        case serverURL, username, remoteFileName, allowInsecureSSL
        case autoBackupEnabled, keepVersionsCount, encryptBackup, excludeSensitiveTokens
        case lastSyncAt, lastSyncSummary
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.serverURL = try c.decodeIfPresent(String.self, forKey: .serverURL) ?? ""
        self.username = try c.decodeIfPresent(String.self, forKey: .username) ?? ""
        self.remoteFileName = try c.decodeIfPresent(String.self, forKey: .remoteFileName) ?? "BLEUnlock-config.json"
        self.allowInsecureSSL = try c.decodeIfPresent(Bool.self, forKey: .allowInsecureSSL) ?? false
        self.autoBackupEnabled = try c.decodeIfPresent(Bool.self, forKey: .autoBackupEnabled) ?? false
        self.keepVersionsCount = try c.decodeIfPresent(Int.self, forKey: .keepVersionsCount) ?? 5
        self.encryptBackup = try c.decodeIfPresent(Bool.self, forKey: .encryptBackup) ?? false
        self.excludeSensitiveTokens = try c.decodeIfPresent(Bool.self, forKey: .excludeSensitiveTokens) ?? false
        self.lastSyncAt = try c.decodeIfPresent(Date.self, forKey: .lastSyncAt)
        self.lastSyncSummary = try c.decodeIfPresent(String.self, forKey: .lastSyncSummary)
    }

    static let defaultConfig = WebDAVConfig(
        serverURL: "",
        username: "",
        remoteFileName: "BLEUnlock-config.json",
        allowInsecureSSL: false,
        autoBackupEnabled: false,
        keepVersionsCount: 5,
        encryptBackup: false,
        excludeSensitiveTokens: false,
        lastSyncAt: nil,
        lastSyncSummary: nil
    )

    var normalizedFileName: String {
        let trimmed = remoteFileName.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? "BLEUnlock-config.json" : trimmed
    }

    /// Resolves the final remote JSON file URL from either a directory URL or a full `.json` URL.
    func resolvedFileURL(fileNameOverride: String? = nil) -> URL? {
        let trimmed = serverURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              let base = URL(string: trimmed),
              let scheme = base.scheme?.lowercased(),
              scheme == "https" || scheme == "http",
              base.host != nil else {
            return nil
        }
        if let overrideName = fileNameOverride, !overrideName.isEmpty {
            let dir = base.pathExtension.lowercased() == "json" ? base.deletingLastPathComponent() : base
            return dir.appendingPathComponent(overrideName)
        }
        if base.pathExtension.lowercased() == "json" {
            return base
        }
        return base.appendingPathComponent(normalizedFileName)
    }

    func resolvedDirectoryURL() -> URL? {
        guard let fileURL = resolvedFileURL() else { return nil }
        return fileURL.deletingLastPathComponent()
    }
}

struct WebDAVVersionItem: Identifiable, Equatable {
    var id: String { fileName }
    let fileName: String
    let isLatest: Bool
    let displayLabel: String
}

enum WebDAVClientError: LocalizedError {
    case invalidURL
    case missingCredentials
    case unauthorized
    case notFound
    case serverStatus(Int, String? = nil)
    case emptyResponse
    case network(String)

    var errorDescription: String? {
        switch self {
        case .invalidURL:
            return "Invalid WebDAV server URL (must start with http:// or https://)."
        case .missingCredentials:
            return "WebDAV username or password is missing."
        case .unauthorized:
            return "Authentication failed (HTTP 401/403). Please verify username and app password."
        case .notFound:
            return "Remote backup file or directory not found (HTTP 404)."
        case .serverStatus(let code, let detail):
            var base = "WebDAV server returned HTTP \(code)."
            if let detail = detail, !detail.isEmpty {
                base += " (\(detail))"
            }
            if code == 500 {
                let hint = NSLocalizedString(
                    "ui_webdav_err_http_500_hint",
                    value: "If you use AList/OpenList with a cloud drive (e.g. Aliyun Drive) and manually deleted the file/folder, refresh that directory in AList/OpenList to clear its cache and retry.",
                    comment: "WebDAV HTTP 500 stale cache diagnostic hint"
                )
                base += "\n" + hint
            }
            return base
        case .emptyResponse:
            return "Remote backup file is empty."
        case .network(let msg):
            return msg
        }
    }
}

private final class WebDAVSessionDelegate: NSObject, URLSessionDelegate, URLSessionTaskDelegate {
    let allowInsecureSSL: Bool

    init(allowInsecureSSL: Bool) {
        self.allowInsecureSSL = allowInsecureSSL
    }

    func urlSession(
        _ session: URLSession,
        didReceive challenge: URLAuthenticationChallenge,
        completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void
    ) {
        if allowInsecureSSL,
           challenge.protectionSpace.authenticationMethod == NSURLAuthenticationMethodServerTrust,
           let trust = challenge.protectionSpace.serverTrust {
            completionHandler(.useCredential, URLCredential(trust: trust))
            return
        }
        completionHandler(.performDefaultHandling, nil)
    }

    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping (URLRequest?) -> Void
    ) {
        var redirected = request
        if let orig = task.originalRequest,
           let origURL = orig.url,
           let newURL = request.url,
           origURL.host?.lowercased() == newURL.host?.lowercased(),
           origURL.scheme?.lowercased() == newURL.scheme?.lowercased() {
            if let auth = orig.value(forHTTPHeaderField: "Authorization"),
               redirected.value(forHTTPHeaderField: "Authorization") == nil {
                redirected.setValue(auth, forHTTPHeaderField: "Authorization")
            }
            if response.statusCode == 307 || response.statusCode == 308,
               let method = orig.httpMethod {
                redirected.httpMethod = method
                redirected.httpBody = orig.httpBody
            }
        }
        completionHandler(redirected)
    }
}

enum WebDAVClient {
    private static let strictDelegate = WebDAVSessionDelegate(allowInsecureSSL: false)
    private static let insecureDelegate = WebDAVSessionDelegate(allowInsecureSSL: true)

    private static let strictSession: URLSession = {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = 15
        cfg.timeoutIntervalForResource = 30
        return URLSession(configuration: cfg, delegate: strictDelegate, delegateQueue: nil)
    }()

    private static let insecureSession: URLSession = {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = 15
        cfg.timeoutIntervalForResource = 30
        return URLSession(configuration: cfg, delegate: insecureDelegate, delegateQueue: nil)
    }()

    private static func session(for config: WebDAVConfig) -> URLSession {
        config.allowInsecureSSL ? insecureSession : strictSession
    }

    static func describeNetworkError(_ error: Error, allowInsecureSSL: Bool) -> String {
        let ns = error as NSError
        let streamCode = (ns.userInfo["_kCFStreamErrorCodeKey"] as? Int)
            ?? ((ns.userInfo[NSUnderlyingErrorKey] as? NSError)?.userInfo["_kCFStreamErrorCodeKey"] as? Int)

        if ns.domain == NSURLErrorDomain {
            switch ns.code {
            case NSURLErrorSecureConnectionFailed:
                if streamCode == -9816 {
                    return NSLocalizedString(
                        "ui_webdav_err_ssl_reset",
                        value: "SSL handshake was reset by the server or network (-9816). If this domain works in a browser, it may be hitting SNI reset on a direct route — try routing this domain through your proxy or checking server TLS settings.",
                        comment: "WebDAV SSL handshake reset (-9816) diagnostic hint"
                    )
                }
            case NSURLErrorServerCertificateUntrusted,
                 NSURLErrorServerCertificateHasBadDate,
                 NSURLErrorServerCertificateNotYetValid,
                 NSURLErrorServerCertificateHasUnknownRoot:
                if !allowInsecureSSL {
                    return NSLocalizedString(
                        "ui_webdav_err_ssl_untrusted",
                        value: "Server SSL certificate is not trusted. If you use a self-signed certificate on your NAS/server, enable \"Allow self-signed SSL\" and try again.",
                        comment: "WebDAV untrusted certificate hint"
                    )
                }
            default:
                break
            }
        }
        return error.localizedDescription
    }

    private static func makeRequest(
        url: URL,
        method: String,
        username: String,
        password: String
    ) -> URLRequest {
        var req = URLRequest(url: url)
        req.httpMethod = method
        req.timeoutInterval = 15
        let user = username.trimmingCharacters(in: .whitespacesAndNewlines)
        if !user.isEmpty || !password.isEmpty {
            let token = Data("\(user):\(password)".utf8).base64EncodedString()
            req.setValue("Basic \(token)", forHTTPHeaderField: "Authorization")
        }
        req.setValue("BLEUnlock", forHTTPHeaderField: "User-Agent")
        return req
    }

    static func testConnection(
        config: WebDAVConfig,
        password: String,
        completion: @escaping (Result<Void, WebDAVClientError>) -> Void
    ) {
        guard let dirURL = config.resolvedDirectoryURL() else {
            DispatchQueue.main.async { completion(.failure(.invalidURL)) }
            return
        }
        let activeSession = session(for: config)
        var req = makeRequest(url: dirURL, method: "PROPFIND", username: config.username, password: password)
        req.setValue("0", forHTTPHeaderField: "Depth")

        activeSession.dataTask(with: req) { data, response, error in
            if let error = error {
                let msg = describeNetworkError(error, allowInsecureSSL: config.allowInsecureSSL)
                DispatchQueue.main.async { completion(.failure(.network(msg))) }
                return
            }
            guard let http = response as? HTTPURLResponse else {
                DispatchQueue.main.async { completion(.failure(.network("Invalid server response"))) }
                return
            }
            let code = http.statusCode
            if (200...299).contains(code) {
                DispatchQueue.main.async { completion(.success(())) }
            } else if code == 401 || code == 403 {
                DispatchQueue.main.async { completion(.failure(.unauthorized)) }
            } else if code == 404 {
                // Directory might not exist yet; attempt MKCOL test or report 404 clearly
                var mkcol = makeRequest(url: dirURL, method: "MKCOL", username: config.username, password: password)
                mkcol.timeoutInterval = 15
                activeSession.dataTask(with: mkcol) { _, mkResp, mkErr in
                    if let mkErr = mkErr {
                        let msg = describeNetworkError(mkErr, allowInsecureSSL: config.allowInsecureSSL)
                        DispatchQueue.main.async { completion(.failure(.network(msg))) }
                        return
                    }
                    let mkCode = (mkResp as? HTTPURLResponse)?.statusCode ?? 0
                    if (200...299).contains(mkCode) || mkCode == 405 {
                        DispatchQueue.main.async { completion(.success(())) }
                    } else if mkCode == 401 || mkCode == 403 {
                        DispatchQueue.main.async { completion(.failure(.unauthorized)) }
                    } else {
                        DispatchQueue.main.async { completion(.failure(.notFound)) }
                    }
                }.resume()
            } else if code == 405 {
                // Some WebDAV gateways disallow PROPFIND on root but allow OPTIONS
                let opt = makeRequest(url: dirURL, method: "OPTIONS", username: config.username, password: password)
                activeSession.dataTask(with: opt) { optData, optResp, optErr in
                    if let optErr = optErr {
                        let msg = describeNetworkError(optErr, allowInsecureSSL: config.allowInsecureSSL)
                        DispatchQueue.main.async { completion(.failure(.network(msg))) }
                        return
                    }
                    let optCode = (optResp as? HTTPURLResponse)?.statusCode ?? 0
                    if (200...299).contains(optCode) {
                        DispatchQueue.main.async { completion(.success(())) }
                    } else if optCode == 401 || optCode == 403 {
                        DispatchQueue.main.async { completion(.failure(.unauthorized)) }
                    } else {
                        DispatchQueue.main.async { completion(.failure(.serverStatus(optCode, extractErrorSnippet(from: optData)))) }
                    }
                }.resume()
            } else {
                DispatchQueue.main.async { completion(.failure(.serverStatus(code, extractErrorSnippet(from: data)))) }
            }
        }.resume()
    }

    private static let snapshotDateFormatter: DateFormatter = {
        let df = DateFormatter()
        df.locale = Locale(identifier: "en_US_POSIX")
        df.timeZone = TimeZone.current
        df.dateFormat = "yyyyMMdd-HHmmss"
        return df
    }()

    static func snapshotFileName(baseFileName: String, date: Date = Date()) -> String {
        let base = baseFileName.trimmingCharacters(in: .whitespacesAndNewlines)
        let effective = base.isEmpty ? "BLEUnlock-config.json" : base
        let stamp = snapshotDateFormatter.string(from: date)
        if effective.lowercased().hasSuffix(".json") {
            let stem = String(effective.dropLast(5))
            return "\(stem)-\(stamp).json"
        }
        return "\(effective)-\(stamp).json"
    }

    static func parsePropfindVersionFileNames(xml: String, baseFileName: String) -> [WebDAVVersionItem] {
        let effective = baseFileName.trimmingCharacters(in: .whitespacesAndNewlines)
        let targetBase = effective.isEmpty ? "BLEUnlock-config.json" : effective
        let stem = targetBase.lowercased().hasSuffix(".json") ? String(targetBase.dropLast(5)) : targetBase
        let pattern = #"<(?:[A-Za-z0-9_-]+:)?href[^>]*>([^<]+)</(?:[A-Za-z0-9_-]+:)?href>"#
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else {
            return []
        }
        let nsRange = NSRange(xml.startIndex..<xml.endIndex, in: xml)
        var seen = Set<String>()
        var snapshots: [WebDAVVersionItem] = []
        var latestItem: WebDAVVersionItem? = nil

        for match in regex.matches(in: xml, options: [], range: nsRange) {
            guard match.numberOfRanges >= 2, let r = Range(match.range(at: 1), in: xml) else { continue }
            let rawHref = String(xml[r]).trimmingCharacters(in: .whitespacesAndNewlines)
            let decoded = rawHref.removingPercentEncoding ?? rawHref
            let fileName = (decoded as NSString).lastPathComponent
            guard !fileName.isEmpty, fileName.lowercased().hasSuffix(".json"), seen.insert(fileName).inserted else {
                continue
            }
            if fileName == targetBase {
                latestItem = WebDAVVersionItem(fileName: fileName, isLatest: true, displayLabel: fileName)
            } else if fileName.hasPrefix("\(stem)-") {
                let suffix = String(fileName.dropFirst(stem.count + 1).dropLast(5))
                let label: String
                if suffix.count == 15, suffix.contains("-") {
                    // yyyyMMdd-HHmmss -> yyyy-MM-dd HH:mm:ss
                    let y = suffix.prefix(4)
                    let m = suffix.dropFirst(4).prefix(2)
                    let d = suffix.dropFirst(6).prefix(2)
                    let hh = suffix.dropFirst(9).prefix(2)
                    let mm = suffix.dropFirst(11).prefix(2)
                    let ss = suffix.dropFirst(13).prefix(2)
                    label = "\(y)-\(m)-\(d) \(hh):\(mm):\(ss)"
                } else {
                    label = fileName
                }
                snapshots.append(WebDAVVersionItem(fileName: fileName, isLatest: false, displayLabel: label))
            }
        }
        snapshots.sort { $0.fileName > $1.fileName }
        if let latest = latestItem {
            return [latest] + snapshots
        }
        return snapshots
    }

    static func listVersions(
        config: WebDAVConfig,
        password: String,
        completion: @escaping (Result<[WebDAVVersionItem], WebDAVClientError>) -> Void
    ) {
        guard let dirURL = config.resolvedDirectoryURL() else {
            DispatchQueue.main.async { completion(.failure(.invalidURL)) }
            return
        }
        let activeSession = session(for: config)
        var req = makeRequest(url: dirURL, method: "PROPFIND", username: config.username, password: password)
        req.setValue("1", forHTTPHeaderField: "Depth")

        activeSession.dataTask(with: req) { data, response, error in
            if let error = error {
                let msg = describeNetworkError(error, allowInsecureSSL: config.allowInsecureSSL)
                DispatchQueue.main.async { completion(.failure(.network(msg))) }
                return
            }
            guard let http = response as? HTTPURLResponse else {
                DispatchQueue.main.async { completion(.failure(.network("Invalid server response"))) }
                return
            }
            let code = http.statusCode
            if (200...299).contains(code) {
                let xml = data.flatMap { String(data: $0, encoding: .utf8) } ?? ""
                let baseName = config.resolvedFileURL()?.lastPathComponent ?? config.normalizedFileName
                let items = parsePropfindVersionFileNames(xml: xml, baseFileName: baseName)
                DispatchQueue.main.async { completion(.success(items)) }
            } else if code == 401 || code == 403 {
                DispatchQueue.main.async { completion(.failure(.unauthorized)) }
            } else if code == 404 {
                DispatchQueue.main.async { completion(.success([])) }
            } else {
                DispatchQueue.main.async { completion(.failure(.serverStatus(code, extractErrorSnippet(from: data)))) }
            }
        }.resume()
    }

    static func delete(
        fileName: String,
        config: WebDAVConfig,
        password: String,
        completion: @escaping (Result<Void, WebDAVClientError>) -> Void
    ) {
        guard let fileURL = config.resolvedFileURL(fileNameOverride: fileName) else {
            DispatchQueue.main.async { completion(.failure(.invalidURL)) }
            return
        }
        let activeSession = session(for: config)
        let req = makeRequest(url: fileURL, method: "DELETE", username: config.username, password: password)
        activeSession.dataTask(with: req) { data, response, error in
            if let error = error {
                let msg = describeNetworkError(error, allowInsecureSSL: config.allowInsecureSSL)
                DispatchQueue.main.async { completion(.failure(.network(msg))) }
                return
            }
            let code = (response as? HTTPURLResponse)?.statusCode ?? 0
            if (200...299).contains(code) || code == 404 {
                DispatchQueue.main.async { completion(.success(())) }
            } else {
                DispatchQueue.main.async { completion(.failure(.serverStatus(code, extractErrorSnippet(from: data)))) }
            }
        }.resume()
    }

    private static func extractErrorSnippet(from data: Data?) -> String? {
        guard let data = data, !data.isEmpty,
              let raw = String(data: data.prefix(512), encoding: .utf8) else {
            return nil
        }
        // Strip basic HTML/XML tags if the WebDAV server returned an error page
        let noTags = raw.replacingOccurrences(of: "<[^>]+>", with: " ", options: .regularExpression)
        let compact = noTags
            .components(separatedBy: .whitespacesAndNewlines)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
        guard !compact.isEmpty else { return nil }
        return compact.count > 160 ? String(compact.prefix(160)) + "…" : compact
    }

    static func upload(
        data: Data,
        fileNameOverride: String? = nil,
        config: WebDAVConfig,
        password: String,
        completion: @escaping (Result<Void, WebDAVClientError>) -> Void
    ) {
        guard let fileURL = config.resolvedFileURL(fileNameOverride: fileNameOverride),
              let dirURL = config.resolvedDirectoryURL() else {
            DispatchQueue.main.async { completion(.failure(.invalidURL)) }
            return
        }
        let activeSession = session(for: config)

        func performPut(allowRecoveryRetry: Bool) {
            var req = makeRequest(url: fileURL, method: "PUT", username: config.username, password: password)
            req.setValue("application/json; charset=utf-8", forHTTPHeaderField: "Content-Type")
            req.setValue("\(data.count)", forHTTPHeaderField: "Content-Length")
            req.httpBody = data

            activeSession.dataTask(with: req) { respData, response, error in
                if let error = error {
                    let msg = describeNetworkError(error, allowInsecureSSL: config.allowInsecureSSL)
                    DispatchQueue.main.async { completion(.failure(.network(msg))) }
                    return
                }
                guard let http = response as? HTTPURLResponse else {
                    DispatchQueue.main.async { completion(.failure(.network("Invalid server response"))) }
                    return
                }
                let code = http.statusCode
                if (200...299).contains(code) {
                    DispatchQueue.main.async { completion(.success(())) }
                } else if code == 401 || code == 403 {
                    DispatchQueue.main.async { completion(.failure(.unauthorized)) }
                } else if (code == 404 || code == 409) && allowRecoveryRetry {
                    let mkcol = makeRequest(url: dirURL, method: "MKCOL", username: config.username, password: password)
                    activeSession.dataTask(with: mkcol) { _, _, _ in
                        performPut(allowRecoveryRetry: false)
                    }.resume()
                } else if code == 500 && allowRecoveryRetry {
                    // AList/OpenList mounted on cloud drives (e.g. Aliyun Drive) can return HTTP 500 on PUT
                    // when a file or folder was manually deleted and the server's directory cache is stale.
                    // Attempt DELETE (evicts stale file entry) + MKCOL (ensures folder exists) then retry PUT once.
                    let del = makeRequest(url: fileURL, method: "DELETE", username: config.username, password: password)
                    activeSession.dataTask(with: del) { _, _, _ in
                        let mkcol = makeRequest(url: dirURL, method: "MKCOL", username: config.username, password: password)
                        activeSession.dataTask(with: mkcol) { _, _, _ in
                            performPut(allowRecoveryRetry: false)
                        }.resume()
                    }.resume()
                } else if code == 404 {
                    DispatchQueue.main.async { completion(.failure(.notFound)) }
                } else {
                    let snippet = extractErrorSnippet(from: respData)
                    DispatchQueue.main.async { completion(.failure(.serverStatus(code, snippet))) }
                }
            }.resume()
        }

        performPut(allowRecoveryRetry: true)
    }

    static func download(
        fileNameOverride: String? = nil,
        config: WebDAVConfig,
        password: String,
        completion: @escaping (Result<Data, WebDAVClientError>) -> Void
    ) {
        guard let fileURL = config.resolvedFileURL(fileNameOverride: fileNameOverride) else {
            DispatchQueue.main.async { completion(.failure(.invalidURL)) }
            return
        }
        let activeSession = session(for: config)
        let req = makeRequest(url: fileURL, method: "GET", username: config.username, password: password)
        activeSession.dataTask(with: req) { data, response, error in
            if let error = error {
                let msg = describeNetworkError(error, allowInsecureSSL: config.allowInsecureSSL)
                DispatchQueue.main.async { completion(.failure(.network(msg))) }
                return
            }
            guard let http = response as? HTTPURLResponse else {
                DispatchQueue.main.async { completion(.failure(.network("Invalid server response"))) }
                return
            }
            let code = http.statusCode
            if (200...299).contains(code) {
                guard let data = data, !data.isEmpty else {
                    DispatchQueue.main.async { completion(.failure(.emptyResponse)) }
                    return
                }
                DispatchQueue.main.async { completion(.success(data)) }
            } else if code == 401 || code == 403 {
                DispatchQueue.main.async { completion(.failure(.unauthorized)) }
            } else if code == 404 {
                DispatchQueue.main.async { completion(.failure(.notFound)) }
            } else {
                DispatchQueue.main.async { completion(.failure(.serverStatus(code, extractErrorSnippet(from: data)))) }
            }
        }.resume()
    }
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

// MARK: - Event Push Notifications (Bark, Telegram, Feishu, DingTalk, WeCom, PushDeer, ntfy, Webhook)

enum NotificationProviderKind: String, Codable, CaseIterable, Identifiable {
    case bark
    case telegram
    case feishu
    case dingtalk
    case wecom
    case pushdeer
    case ntfy
    case webhook

    var id: String { rawValue }

    var symbolName: String {
        switch self {
        case .bark: return "bell.badge.fill"
        case .telegram: return "paperplane.fill"
        case .feishu: return "bubble.left.and.bubble.right.fill"
        case .dingtalk: return "bolt.horizontal.circle.fill"
        case .wecom: return "building.2.fill"
        case .pushdeer: return "antenna.radiowaves.left.and.right"
        case .ntfy: return "megaphone.fill"
        case .webhook: return "network"
        }
    }

    var defaultDisplayName: String {
        switch self {
        case .bark: return "Bark"
        case .telegram: return "Telegram Bot"
        case .feishu: return NSLocalizedString("ui_notif_provider_feishu", value: "Feishu Bot", comment: "")
        case .dingtalk: return NSLocalizedString("ui_notif_provider_dingtalk", value: "DingTalk Bot", comment: "")
        case .wecom: return NSLocalizedString("ui_notif_provider_wecom", value: "WeCom Bot", comment: "")
        case .pushdeer: return "PushDeer"
        case .ntfy: return "ntfy"
        case .webhook: return NSLocalizedString("ui_notif_provider_webhook", value: "Webhook", comment: "")
        }
    }

    var defaultEndpointURL: String {
        switch self {
        case .bark: return "https://api.day.app/"
        case .telegram: return "https://api.telegram.org"
        case .feishu: return ""
        case .dingtalk: return ""
        case .wecom: return ""
        case .pushdeer: return "https://api2.pushdeer.com/message/push"
        case .ntfy: return "https://ntfy.sh/"
        case .webhook: return ""
        }
    }
}

struct EventNotificationChannel: Codable, Identifiable, Equatable {
    var id: UUID
    var name: String
    var provider: NotificationProviderKind
    var enabled: Bool
    var endpointURL: String
    var tokenOrKey: String
    var chatIDOrTarget: String
    var triggers: Set<ScriptTriggerEvent>
    var allowInsecureSSL: Bool
    // Bark advanced options
    var barkSound: String
    var barkLevel: String // "" / "auto" / "active" / "timeSensitive" / "passive"
    var barkIcon: String
    var barkArchive: Bool

    init(
        id: UUID = UUID(),
        name: String,
        provider: NotificationProviderKind,
        enabled: Bool = true,
        endpointURL: String = "",
        tokenOrKey: String = "",
        chatIDOrTarget: String = "",
        triggers: Set<ScriptTriggerEvent> = ScriptTriggerEvent.allSet,
        allowInsecureSSL: Bool = false,
        barkSound: String = "",
        barkLevel: String = "auto",
        barkIcon: String = "",
        barkArchive: Bool = false
    ) {
        self.id = id
        self.name = name
        self.provider = provider
        self.enabled = enabled
        self.endpointURL = endpointURL
        self.tokenOrKey = tokenOrKey
        self.chatIDOrTarget = chatIDOrTarget
        self.triggers = triggers
        self.allowInsecureSSL = allowInsecureSSL
        self.barkSound = barkSound
        self.barkLevel = barkLevel
        self.barkIcon = barkIcon
        self.barkArchive = barkArchive
    }

    enum CodingKeys: String, CodingKey {
        case id, name, provider, enabled, endpointURL, tokenOrKey, chatIDOrTarget, triggers, allowInsecureSSL
        case barkSound, barkLevel, barkIcon, barkArchive
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        provider = try c.decodeIfPresent(NotificationProviderKind.self, forKey: .provider) ?? .bark
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? provider.defaultDisplayName
        enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? true
        endpointURL = try c.decodeIfPresent(String.self, forKey: .endpointURL) ?? ""
        tokenOrKey = try c.decodeIfPresent(String.self, forKey: .tokenOrKey) ?? ""
        chatIDOrTarget = try c.decodeIfPresent(String.self, forKey: .chatIDOrTarget) ?? ""
        triggers = try c.decodeIfPresent(Set<ScriptTriggerEvent>.self, forKey: .triggers) ?? ScriptTriggerEvent.allSet
        allowInsecureSSL = try c.decodeIfPresent(Bool.self, forKey: .allowInsecureSSL) ?? false
        barkSound = try c.decodeIfPresent(String.self, forKey: .barkSound) ?? ""
        barkLevel = try c.decodeIfPresent(String.self, forKey: .barkLevel) ?? "auto"
        barkIcon = try c.decodeIfPresent(String.self, forKey: .barkIcon) ?? ""
        barkArchive = try c.decodeIfPresent(Bool.self, forKey: .barkArchive) ?? false
    }

    var effectiveDisplayName: String {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? provider.defaultDisplayName : trimmed
    }

    func redactedForBackup() -> EventNotificationChannel {
        var copy = self
        copy.tokenOrKey = ""
        if provider == .feishu || provider == .dingtalk || provider == .wecom || provider == .bark {
            if let comps = URLComponents(string: copy.endpointURL), let host = comps.host, let scheme = comps.scheme {
                copy.endpointURL = "\(scheme)://\(host)/<redacted>"
            }
        }
        return copy
    }
}

struct EventNotificationPayload: Equatable {
    let event: String
    let title: String
    let body: String
    let deviceName: String
    let deviceID: String
    let rssi: Int?
    let hostName: String
    let timestampISO8601: String
}

enum EventNotificationError: LocalizedError {
    case invalidConfig(String)
    case serverStatus(Int, String?)
    case network(String)

    var errorDescription: String? {
        switch self {
        case .invalidConfig(let msg):
            return msg
        case .serverStatus(let code, let snippet):
            if let snippet = snippet, !snippet.isEmpty {
                return "HTTP \(code): \(snippet)"
            }
            return "HTTP \(code)"
        case .network(let msg):
            return msg
        }
    }
}

enum EventNotificationClient {
    private static let strictDelegate = WebDAVSessionDelegate(allowInsecureSSL: false)
    private static let insecureDelegate = WebDAVSessionDelegate(allowInsecureSSL: true)

    private static let strictSession: URLSession = {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = 12
        cfg.timeoutIntervalForResource = 20
        return URLSession(configuration: cfg, delegate: strictDelegate, delegateQueue: nil)
    }()

    private static let insecureSession: URLSession = {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = 12
        cfg.timeoutIntervalForResource = 20
        return URLSession(configuration: cfg, delegate: insecureDelegate, delegateQueue: nil)
    }()

    private static func validHTTPURL(_ raw: String) -> URL? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              let url = URL(string: trimmed),
              let scheme = url.scheme?.lowercased(),
              scheme == "https" || scheme == "http",
              url.host != nil else {
            return nil
        }
        return url
    }

    static func buildRequest(
        for channel: EventNotificationChannel,
        payload: EventNotificationPayload
    ) -> Result<URLRequest, EventNotificationError> {
        let endpoint = channel.endpointURL.trimmingCharacters(in: .whitespacesAndNewlines)
        let token = channel.tokenOrKey.trimmingCharacters(in: .whitespacesAndNewlines)
        let target = channel.chatIDOrTarget.trimmingCharacters(in: .whitespacesAndNewlines)

        func jsonRequest(url: URL, dict: [String: Any], authHeader: String? = nil) -> Result<URLRequest, EventNotificationError> {
            guard let bodyData = try? JSONSerialization.data(withJSONObject: dict, options: []) else {
                return .failure(.invalidConfig("Failed to encode JSON payload."))
            }
            var req = URLRequest(url: url)
            req.httpMethod = "POST"
            req.timeoutInterval = 12
            req.setValue("application/json; charset=utf-8", forHTTPHeaderField: "Content-Type")
            req.setValue("BLEUnlock", forHTTPHeaderField: "User-Agent")
            if let auth = authHeader, !auth.isEmpty {
                req.setValue(auth, forHTTPHeaderField: "Authorization")
            }
            req.httpBody = bodyData
            return .success(req)
        }

        func hmacSHA256Base64(key: Data, message: Data) -> String {
            var mac = [UInt8](repeating: 0, count: Int(CC_SHA256_DIGEST_LENGTH))
            key.withUnsafeBytes { keyPtr in
                message.withUnsafeBytes { msgPtr in
                    CCHmac(
                        CCHmacAlgorithm(kCCHmacAlgSHA256),
                        keyPtr.baseAddress, key.count,
                        msgPtr.baseAddress, message.count,
                        &mac
                    )
                }
            }
            return Data(mac).base64EncodedString()
        }

        switch channel.provider {
        case .bark:
            guard var url = validHTTPURL(endpoint) else {
                return .failure(.invalidConfig("Invalid Bark URL (e.g. https://api.day.app/YOUR_KEY)."))
            }
            let group = target.isEmpty ? "BLEUnlock" : target
            var barkBody: [String: Any] = [
                "title": payload.title,
                "body": payload.body,
                "group": group
            ]
            let sound = channel.barkSound.trimmingCharacters(in: .whitespacesAndNewlines)
            if !sound.isEmpty {
                barkBody["sound"] = sound
            }
            let level = channel.barkLevel.trimmingCharacters(in: .whitespacesAndNewlines)
            if level == "auto" {
                if payload.event == "intruded" || payload.event == "script_failed" || payload.event == "power_unplugged" {
                    barkBody["level"] = "timeSensitive"
                }
            } else if !level.isEmpty {
                barkBody["level"] = level
            }
            let icon = channel.barkIcon.trimmingCharacters(in: .whitespacesAndNewlines)
            if !icon.isEmpty {
                barkBody["icon"] = icon
            }
            if channel.barkArchive {
                barkBody["isArchive"] = "1"
            }
            let lowerPath = url.path.lowercased()
            if lowerPath.hasSuffix("/push") {
                guard !token.isEmpty else {
                    return .failure(.invalidConfig("Bark /push endpoint requires a Device Key."))
                }
                barkBody["device_key"] = token
                return jsonRequest(url: url, dict: barkBody)
            }
            if (url.path.isEmpty || url.path == "/") {
                guard !token.isEmpty else {
                    return .failure(.invalidConfig("Please include your Bark Device Key in the URL or Key field."))
                }
                url = url.appendingPathComponent(token)
            }
            return jsonRequest(url: url, dict: barkBody)

        case .telegram:
            let baseStr = endpoint.isEmpty ? "https://api.telegram.org" : endpoint
            guard let base = validHTTPURL(baseStr) else {
                return .failure(.invalidConfig("Invalid Telegram API URL."))
            }
            guard !token.isEmpty else {
                return .failure(.invalidConfig("Telegram Bot Token is required."))
            }
            guard !target.isEmpty else {
                return .failure(.invalidConfig("Telegram Chat ID is required."))
            }
            let url = base
                .appendingPathComponent("bot\(token)")
                .appendingPathComponent("sendMessage")
            return jsonRequest(url: url, dict: [
                "chat_id": target,
                "text": "\(payload.title)\n\(payload.body)"
            ])

        case .feishu:
            guard let url = validHTTPURL(endpoint) else {
                return .failure(.invalidConfig("Invalid Feishu Webhook URL."))
            }
            var body: [String: Any] = [
                "msg_type": "text",
                "content": ["text": "\(payload.title)\n\(payload.body)"]
            ]
            if !token.isEmpty {
                let ts = Int64(Date().timeIntervalSince1970)
                let keyStr = "\(ts)\n\(token)"
                let sign = hmacSHA256Base64(key: Data(keyStr.utf8), message: Data())
                body["timestamp"] = String(ts)
                body["sign"] = sign
            }
            return jsonRequest(url: url, dict: body)

        case .dingtalk:
            guard var url = validHTTPURL(endpoint) else {
                return .failure(.invalidConfig("Invalid DingTalk Webhook URL."))
            }
            if !token.isEmpty, var comps = URLComponents(url: url, resolvingAgainstBaseURL: false) {
                let ts = Int64(Date().timeIntervalSince1970 * 1000)
                let stringToSign = "\(ts)\n\(token)"
                let sign = hmacSHA256Base64(key: Data(token.utf8), message: Data(stringToSign.utf8))
                var items = comps.queryItems ?? []
                items.removeAll { $0.name == "timestamp" || $0.name == "sign" }
                items.append(URLQueryItem(name: "timestamp", value: String(ts)))
                items.append(URLQueryItem(name: "sign", value: sign))
                comps.queryItems = items
                if let signedURL = comps.url {
                    url = signedURL
                }
            }
            return jsonRequest(url: url, dict: [
                "msgtype": "text",
                "text": ["content": "\(payload.title)\n\(payload.body)"]
            ])

        case .wecom:
            guard let url = validHTTPURL(endpoint) else {
                return .failure(.invalidConfig("Invalid WeCom Webhook URL."))
            }
            return jsonRequest(url: url, dict: [
                "msgtype": "text",
                "text": ["content": "\(payload.title)\n\(payload.body)"]
            ])

        case .pushdeer:
            let urlStr = endpoint.isEmpty ? "https://api2.pushdeer.com/message/push" : endpoint
            guard let url = validHTTPURL(urlStr) else {
                return .failure(.invalidConfig("Invalid PushDeer URL."))
            }
            guard !token.isEmpty else {
                return .failure(.invalidConfig("PushDeer PushKey is required."))
            }
            return jsonRequest(url: url, dict: [
                "pushkey": token,
                "text": payload.title,
                "desp": payload.body,
                "type": "markdown"
            ])

        case .ntfy:
            guard let url = validHTTPURL(endpoint), !url.path.isEmpty, url.path != "/" else {
                return .failure(.invalidConfig("Invalid ntfy topic URL (e.g. https://ntfy.sh/your-topic)."))
            }
            var req = URLRequest(url: url)
            req.httpMethod = "POST"
            req.timeoutInterval = 12
            req.setValue("text/plain; charset=utf-8", forHTTPHeaderField: "Content-Type")
            req.setValue("BLEUnlock", forHTTPHeaderField: "Title")
            req.setValue("BLEUnlock", forHTTPHeaderField: "User-Agent")
            if !token.isEmpty {
                let auth = (token.lowercased().hasPrefix("bearer ") || token.lowercased().hasPrefix("basic "))
                    ? token
                    : "Bearer \(token)"
                req.setValue(auth, forHTTPHeaderField: "Authorization")
            }
            req.httpBody = Data("\(payload.title)\n\(payload.body)".utf8)
            return .success(req)

        case .webhook:
            guard let url = validHTTPURL(endpoint) else {
                return .failure(.invalidConfig("Invalid Webhook URL (must start with http:// or https://)."))
            }
            var dict: [String: Any] = [
                "app": "BLEUnlock",
                "event": payload.event,
                "title": payload.title,
                "body": payload.body,
                "device": payload.deviceName,
                "device_id": payload.deviceID,
                "host": payload.hostName,
                "timestamp": payload.timestampISO8601
            ]
            if let rssi = payload.rssi {
                dict["rssi"] = rssi
            }
            let authHeader: String?
            if token.isEmpty {
                authHeader = nil
            } else if token.lowercased().hasPrefix("bearer ") || token.lowercased().hasPrefix("basic ") {
                authHeader = token
            } else {
                authHeader = "Bearer \(token)"
            }
            return jsonRequest(url: url, dict: dict, authHeader: authHeader)
        }
    }

    static func send(
        channel: EventNotificationChannel,
        payload: EventNotificationPayload,
        completion: @escaping (Result<Int, EventNotificationError>) -> Void
    ) {
        let req: URLRequest
        switch buildRequest(for: channel, payload: payload) {
        case .success(let built):
            req = built
        case .failure(let err):
            DispatchQueue.main.async { completion(.failure(err)) }
            return
        }

        let session = channel.allowInsecureSSL ? insecureSession : strictSession
        session.dataTask(with: req) { data, response, error in
            if let error = error {
                let msg = WebDAVClient.describeNetworkError(error, allowInsecureSSL: channel.allowInsecureSSL)
                DispatchQueue.main.async { completion(.failure(.network(msg))) }
                return
            }
            guard let http = response as? HTTPURLResponse else {
                DispatchQueue.main.async { completion(.failure(.network("Invalid server response"))) }
                return
            }
            let code = http.statusCode
            let snippet = data.flatMap { String(data: $0.prefix(160), encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) }
            if (200...299).contains(code) {
                DispatchQueue.main.async { completion(.success(code)) }
            } else {
                DispatchQueue.main.async { completion(.failure(.serverStatus(code, snippet))) }
            }
        }.resume()
    }

    /// Sends a security photo attachment on providers that natively support direct image upload
    /// (Telegram `sendPhoto`, WeCom `image`, ntfy binary PUT). Returns `false` synchronously if the
    /// channel does not support direct image uploads (caller should send a regular text alert).
    @discardableResult
    static func sendPhotoIfSupported(
        channel: EventNotificationChannel,
        caption: String,
        jpegData: Data,
        completion: @escaping (Result<Int, EventNotificationError>) -> Void
    ) -> Bool {
        let endpoint = channel.endpointURL.trimmingCharacters(in: .whitespacesAndNewlines)
        let token = channel.tokenOrKey.trimmingCharacters(in: .whitespacesAndNewlines)
        let extra = channel.chatIDOrTarget.trimmingCharacters(in: .whitespacesAndNewlines)

        let request: URLRequest
        switch channel.provider {
        case .telegram:
            guard !token.isEmpty, !extra.isEmpty else { return false }
            let base = endpoint.isEmpty ? "https://api.telegram.org" : endpoint.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            guard let url = URL(string: "\(base)/bot\(token)/sendPhoto") else { return false }
            let boundary = "BLEUnlockBoundary-\(UUID().uuidString)"
            var body = Data()
            func appendField(_ name: String, _ value: String) {
                body.append(Data("--\(boundary)\r\n".utf8))
                body.append(Data("Content-Disposition: form-data; name=\"\(name)\"\r\n\r\n".utf8))
                body.append(Data("\(value)\r\n".utf8))
            }
            appendField("chat_id", extra)
            appendField("caption", String(caption.prefix(900)))
            body.append(Data("--\(boundary)\r\n".utf8))
            body.append(Data("Content-Disposition: form-data; name=\"photo\"; filename=\"intruder.jpg\"\r\n".utf8))
            body.append(Data("Content-Type: image/jpeg\r\n\r\n".utf8))
            body.append(jpegData)
            body.append(Data("\r\n--\(boundary)--\r\n".utf8))
            var req = URLRequest(url: url)
            req.httpMethod = "POST"
            req.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
            req.httpBody = body
            request = req

        case .wecom:
            // WeCom webhook image message limit is 2 MiB before base64
            guard jpegData.count <= 2_000_000 else { return false }
            let urlStr: String
            if endpoint.lowercased().hasPrefix("http://") || endpoint.lowercased().hasPrefix("https://") {
                urlStr = endpoint
            } else if !token.isEmpty {
                urlStr = "https://qyapi.weixin.qq.com/cgi-bin/webhook/send?key=\(token)"
            } else {
                return false
            }
            guard let url = URL(string: urlStr) else { return false }
            let dict: [String: Any] = [
                "msgtype": "image",
                "image": [
                    "base64": jpegData.base64EncodedString(),
                    "md5": PureMD5.hexDigest(of: jpegData),
                ],
            ]
            guard let data = try? JSONSerialization.data(withJSONObject: dict) else { return false }
            var req = URLRequest(url: url)
            req.httpMethod = "POST"
            req.setValue("application/json; charset=utf-8", forHTTPHeaderField: "Content-Type")
            req.httpBody = data
            request = req

        case .ntfy:
            let base = (endpoint.isEmpty ? "https://ntfy.sh" : endpoint).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            guard !extra.isEmpty, let url = URL(string: "\(base)/\(extra)") else { return false }
            var req = URLRequest(url: url)
            req.httpMethod = "PUT"
            req.httpBody = jpegData
            req.setValue("intruder.jpg", forHTTPHeaderField: "Filename")
            req.setValue("5", forHTTPHeaderField: "Priority")
            let asciiCaption = String(caption.replacingOccurrences(of: "\n", with: " ").prefix(180))
            if asciiCaption.canBeConverted(to: .ascii) {
                req.setValue(asciiCaption, forHTTPHeaderField: "Message")
            }
            if !token.isEmpty {
                if token.lowercased().hasPrefix("bearer ") || token.lowercased().hasPrefix("basic ") {
                    req.setValue(token, forHTTPHeaderField: "Authorization")
                } else {
                    req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
                }
            }
            request = req

        default:
            return false
        }

        let session = channel.allowInsecureSSL ? insecureSession : strictSession
        session.dataTask(with: request) { data, response, error in
            if let error = error {
                let msg = WebDAVClient.describeNetworkError(error, allowInsecureSSL: channel.allowInsecureSSL)
                DispatchQueue.main.async { completion(.failure(.network(msg))) }
                return
            }
            guard let http = response as? HTTPURLResponse else {
                DispatchQueue.main.async { completion(.failure(.network("Invalid server response"))) }
                return
            }
            let code = http.statusCode
            let snippet = data.flatMap { String(data: $0.prefix(160), encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) }
            if (200...299).contains(code) {
                DispatchQueue.main.async { completion(.success(code)) }
            } else {
                DispatchQueue.main.async { completion(.failure(.serverStatus(code, snippet))) }
            }
        }.resume()
        return true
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


// MARK: - Notification Quiet Hours, Templates & Delivery History

struct NotificationQuietHours: Codable, Equatable {
    var enabled: Bool
    var startHour: Int
    var startMinute: Int
    var endHour: Int
    var endMinute: Int
    /// When true, high-priority security alerts (`intruded`, `script_failed`) still bypass quiet hours.
    var allowUrgentBypass: Bool

    static let defaultQuietHours = NotificationQuietHours(
        enabled: false,
        startHour: 23,
        startMinute: 0,
        endHour: 7,
        endMinute: 30,
        allowUrgentBypass: true
    )

    var formattedRange: String {
        String(format: "%02d:%02d – %02d:%02d",
               max(0, min(23, startHour)),
               max(0, min(59, startMinute)),
               max(0, min(23, endHour)),
               max(0, min(59, endMinute)))
    }

    func isSilenced(event: String, at date: Date = Date(), calendar: Calendar = .current) -> Bool {
        guard enabled else { return false }
        if allowUrgentBypass && (event == "intruded" || event == "script_failed" || event == "power_unplugged" || event == "test") {
            return false
        }
        let comps = calendar.dateComponents([.hour, .minute], from: date)
        guard let hour = comps.hour, let minute = comps.minute else { return false }
        let nowMin = hour * 60 + minute
        let start = max(0, min(23, startHour)) * 60 + max(0, min(59, startMinute))
        let end = max(0, min(23, endHour)) * 60 + max(0, min(59, endMinute))
        if start == end {
            return true
        }
        if start < end {
            return nowMin >= start && nowMin < end
        } else {
            return nowMin >= start || nowMin < end
        }
    }
}

struct NotificationTemplateConfig: Codable, Equatable {
    var titleTemplate: String
    var bodyTemplate: String

    static let defaultTemplate = NotificationTemplateConfig(titleTemplate: "", bodyTemplate: "")

    func render(
        defaultTitle: String,
        defaultBody: String,
        variables: [String: String]
    ) -> (title: String, body: String) {
        func apply(_ template: String, fallback: String) -> String {
            let trimmed = template.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { return fallback }
            var result = trimmed
            for (k, v) in variables {
                result = result.replacingOccurrences(of: "{\(k)}", with: v)
            }
            return result
        }
        return (
            title: apply(titleTemplate, fallback: defaultTitle),
            body: apply(bodyTemplate, fallback: defaultBody)
        )
    }
}

struct NotificationDeliveryRecord: Codable, Identifiable, Equatable {
    var id: UUID
    var channelId: UUID
    var channelName: String
    var provider: NotificationProviderKind
    var event: String
    var title: String
    var body: String
    var date: Date
    var succeeded: Bool
    var statusMessage: String

    init(
        id: UUID = UUID(),
        channelId: UUID,
        channelName: String,
        provider: NotificationProviderKind,
        event: String,
        title: String,
        body: String,
        date: Date = Date(),
        succeeded: Bool,
        statusMessage: String
    ) {
        self.id = id
        self.channelId = channelId
        self.channelName = channelName
        self.provider = provider
        self.event = event
        self.title = title
        self.body = body
        self.date = date
        self.succeeded = succeeded
        self.statusMessage = statusMessage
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

struct WiFiProfile: Codable, Identifiable, Equatable {
    var id: UUID
    var name: String
    var enabled: Bool
    var ssids: [String]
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
        self.unlockRSSI = unlockRSSI
        self.lockRSSI = lockRSSI
        self.lockDelay = lockDelay
        self.pauseAutoLock = pauseAutoLock
        self.unlockModeRaw = unlockModeRaw
        self.intrudedOnlyWhenAway = intrudedOnlyWhenAway
    }

    func matches(ssid: String) -> Bool {
        let trimmed = ssid.trimmingCharacters(in: .whitespacesAndNewlines)
        guard enabled, !trimmed.isEmpty else { return false }
        return ssids.contains { $0.trimmingCharacters(in: .whitespacesAndNewlines).caseInsensitiveCompare(trimmed) == .orderedSame }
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

// MARK: - Authenticated Backup Encryption (PBKDF2-HMAC-SHA256 + AES-256-CBC + HMAC-SHA256)

struct EncryptedBackupEnvelope: Codable, Equatable {
    var bleunlockEncryptedBackup: Bool
    var version: Int
    var salt: String
    var iv: String
    var ciphertext: String
    var mac: String
}

enum BackupCryptoError: LocalizedError {
    case emptyPassphrase
    case invalidEnvelope
    case wrongPassphraseOrTampered
    case cryptoFailed(Int32)

    var errorDescription: String? {
        switch self {
        case .emptyPassphrase:
            return "Encryption passphrase is required."
        case .invalidEnvelope:
            return "Encrypted backup payload is malformed."
        case .wrongPassphraseOrTampered:
            return "Decryption failed: incorrect passphrase or corrupted backup."
        case .cryptoFailed(let status):
            return "Cryptographic operation failed (status \(status))."
        }
    }
}

enum BackupCrypto {
    private static let pbkdf2Rounds: UInt32 = 100_000

    static func isEncryptedEnvelope(_ data: Data) -> Bool {
        guard let envelope = try? JSONDecoder().decode(EncryptedBackupEnvelope.self, from: data) else {
            return false
        }
        return envelope.bleunlockEncryptedBackup && envelope.version == 1
    }

    private static func randomBytes(_ count: Int) throws -> Data {
        var bytes = [UInt8](repeating: 0, count: count)
        let status = SecRandomCopyBytes(kSecRandomDefault, count, &bytes)
        guard status == errSecSuccess else {
            throw BackupCryptoError.cryptoFailed(status)
        }
        return Data(bytes)
    }

    private static func deriveKeys(passphrase: String, salt: Data) throws -> (encKey: Data, macKey: Data) {
        let passData = Data(passphrase.utf8)
        guard !passData.isEmpty else { throw BackupCryptoError.emptyPassphrase }
        var derived = [UInt8](repeating: 0, count: 64)
        let status = passData.withUnsafeBytes { passPtr in
            salt.withUnsafeBytes { saltPtr in
                CCKeyDerivationPBKDF(
                    CCPBKDFAlgorithm(kCCPBKDF2),
                    passPtr.bindMemory(to: Int8.self).baseAddress,
                    passData.count,
                    saltPtr.bindMemory(to: UInt8.self).baseAddress,
                    salt.count,
                    CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA256),
                    pbkdf2Rounds,
                    &derived,
                    derived.count
                )
            }
        }
        guard status == kCCSuccess else {
            throw BackupCryptoError.cryptoFailed(status)
        }
        return (Data(derived[0..<32]), Data(derived[32..<64]))
    }

    private static func computeHMAC(key: Data, data: Data) -> Data {
        var mac = [UInt8](repeating: 0, count: Int(CC_SHA256_DIGEST_LENGTH))
        key.withUnsafeBytes { keyPtr in
            data.withUnsafeBytes { dataPtr in
                CCHmac(
                    CCHmacAlgorithm(kCCHmacAlgSHA256),
                    keyPtr.baseAddress, key.count,
                    dataPtr.baseAddress, data.count,
                    &mac
                )
            }
        }
        return Data(mac)
    }

    private static func constantTimeEqual(_ a: Data, _ b: Data) -> Bool {
        guard a.count == b.count else { return false }
        var diff: UInt8 = 0
        for i in 0..<a.count {
            diff |= a[i] ^ b[i]
        }
        return diff == 0
    }

    static func encrypt(_ plaintext: Data, passphrase: String) throws -> Data {
        let trimmed = passphrase.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw BackupCryptoError.emptyPassphrase }

        let salt = try randomBytes(16)
        let iv = try randomBytes(kCCBlockSizeAES128)
        let (encKey, macKey) = try deriveKeys(passphrase: trimmed, salt: salt)

        var outBuffer = [UInt8](repeating: 0, count: plaintext.count + kCCBlockSizeAES128)
        var outMoved: Int = 0
        let status = encKey.withUnsafeBytes { keyPtr in
            iv.withUnsafeBytes { ivPtr in
                plaintext.withUnsafeBytes { plainPtr in
                    CCCrypt(
                        CCOperation(kCCEncrypt),
                        CCAlgorithm(kCCAlgorithmAES),
                        CCOptions(kCCOptionPKCS7Padding),
                        keyPtr.baseAddress, encKey.count,
                        ivPtr.baseAddress,
                        plainPtr.baseAddress, plaintext.count,
                        &outBuffer, outBuffer.count,
                        &outMoved
                    )
                }
            }
        }
        guard status == kCCSuccess else {
            throw BackupCryptoError.cryptoFailed(status)
        }
        let ciphertext = Data(outBuffer.prefix(outMoved))
        var macInput = Data()
        macInput.append(salt)
        macInput.append(iv)
        macInput.append(ciphertext)
        let mac = computeHMAC(key: macKey, data: macInput)

        let envelope = EncryptedBackupEnvelope(
            bleunlockEncryptedBackup: true,
            version: 1,
            salt: salt.base64EncodedString(),
            iv: iv.base64EncodedString(),
            ciphertext: ciphertext.base64EncodedString(),
            mac: mac.base64EncodedString()
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try encoder.encode(envelope)
    }

    static func decrypt(_ envelopeData: Data, passphrase: String) throws -> Data {
        let trimmed = passphrase.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw BackupCryptoError.emptyPassphrase }
        guard let envelope = try? JSONDecoder().decode(EncryptedBackupEnvelope.self, from: envelopeData),
              envelope.bleunlockEncryptedBackup,
              envelope.version == 1,
              let salt = Data(base64Encoded: envelope.salt),
              let iv = Data(base64Encoded: envelope.iv),
              let ciphertext = Data(base64Encoded: envelope.ciphertext),
              let expectedMac = Data(base64Encoded: envelope.mac),
              iv.count == kCCBlockSizeAES128 else {
            throw BackupCryptoError.invalidEnvelope
        }

        let (encKey, macKey) = try deriveKeys(passphrase: trimmed, salt: salt)
        var macInput = Data()
        macInput.append(salt)
        macInput.append(iv)
        macInput.append(ciphertext)
        let computedMac = computeHMAC(key: macKey, data: macInput)
        guard constantTimeEqual(computedMac, expectedMac) else {
            throw BackupCryptoError.wrongPassphraseOrTampered
        }

        var outBuffer = [UInt8](repeating: 0, count: ciphertext.count + kCCBlockSizeAES128)
        var outMoved: Int = 0
        let status = encKey.withUnsafeBytes { keyPtr in
            iv.withUnsafeBytes { ivPtr in
                ciphertext.withUnsafeBytes { cipherPtr in
                    CCCrypt(
                        CCOperation(kCCDecrypt),
                        CCAlgorithm(kCCAlgorithmAES),
                        CCOptions(kCCOptionPKCS7Padding),
                        keyPtr.baseAddress, encKey.count,
                        ivPtr.baseAddress,
                        cipherPtr.baseAddress, ciphertext.count,
                        &outBuffer, outBuffer.count,
                        &outMoved
                    )
                }
            }
        }
        guard status == kCCSuccess else {
            throw BackupCryptoError.wrongPassphraseOrTampered
        }
        return Data(outBuffer.prefix(outMoved))
    }
}

// MARK: - Backup Diff Preview Builder

struct BackupDiffItem: Identifiable, Equatable {
    let id = UUID()
    let category: String
    let field: String
    let oldValue: String
    let newValue: String
}

enum BackupDiffBuilder {
    private static func loc(_ key: String, _ fallback: String) -> String {
        NSLocalizedString(key, value: fallback, comment: "")
    }

    static func diff(current: BLEUnlockBackupConfig, incoming: BLEUnlockBackupConfig) -> [BackupDiffItem] {
        var items: [BackupDiffItem] = []

        func compare(_ cat: String, _ field: String, _ oldVal: String, _ newVal: String) {
            if oldVal != newVal {
                items.append(BackupDiffItem(category: cat, field: field, oldValue: oldVal, newValue: newVal))
            }
        }

        let offText = loc("ui_off", "Off")
        let onText = loc("ui_on", "On")

        func rssiLabel(_ val: Int) -> String {
            (val <= -100 || val > 0) ? offText : "\(val) dBm"
        }

        func unlockModeLabel(wakeNoUnlock: Bool, watch: Bool, adaptive: Bool?) -> String {
            switch ProximityUnlockMode.from(
                wakeWithoutUnlocking: wakeNoUnlock,
                triggerWatchUnlock: watch,
                adaptiveWatchFallback: adaptive ?? false
            ) {
            case .adaptive: return loc("ui_unlock_mode_adaptive", "Adaptive (Watch → Password)")
            case .password: return loc("ui_unlock_mode_password", "Password")
            case .appleWatch: return loc("ui_unlock_mode_watch", "Apple Watch")
            case .wakeOnly: return loc("ui_unlock_mode_wake_only", "Wake Only")
            }
        }

        let catProx = loc("ui_tab_proximity", "Proximity")
        let catBeh = loc("ui_tab_behavior", "Behavior")
        let catAuto = loc("ui_diff_cat_automation", "Automation")
        let catProf = loc("ui_profiles_row_title", "Profiles")
        let catShort = loc("ui_tab_shortcuts", "Shortcuts")
        let catDev = loc("ui_diff_cat_devices", "Devices")

        compare(catProx, loc("unlock_rssi", "Unlock RSSI"), rssiLabel(current.unlockRSSI), rssiLabel(incoming.unlockRSSI))
        compare(catProx, loc("lock_rssi", "Lock RSSI"), rssiLabel(current.lockRSSI), rssiLabel(incoming.lockRSSI))
        compare(catProx, loc("lock_delay", "Lock Delay"), "\(current.lockDelay)s", "\(incoming.lockDelay)s")
        compare(catProx, loc("ui_diff_signal_loss_lock", "Signal Loss Lock"),
                current.lockOnSignalLoss ? "\(current.signalTimeout)s" : offText,
                incoming.lockOnSignalLoss ? "\(incoming.signalTimeout)s" : offText)
        compare(catProx, loc("passive_mode", "Passive Mode"), current.passiveMode ? onText : offText, incoming.passiveMode ? onText : offText)

        compare(catBeh, loc("ui_unlock_mode_title", "Unlock Mode"),
                unlockModeLabel(wakeNoUnlock: current.wakeWithoutUnlocking, watch: current.triggerWatchUnlock, adaptive: current.adaptiveUnlockFallback),
                unlockModeLabel(wakeNoUnlock: incoming.wakeWithoutUnlocking, watch: incoming.triggerWatchUnlock, adaptive: incoming.adaptiveUnlockFallback))
        compare(catBeh, loc("ui_trusted_wifi_section", "Trusted Wi-Fi"),
                "\(current.trustedWiFiSSIDs.count)", "\(incoming.trustedWiFiSSIDs.count)")
        compare(catBeh, loc("ui_schedule_row_title", "Active Schedule"),
                current.autoLockSchedule.enabled ? current.autoLockSchedule.formattedRange : offText,
                incoming.autoLockSchedule.enabled ? incoming.autoLockSchedule.formattedRange : offText)

        let curScriptsCount = (current.customScriptsData.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [[String: Any]] })?.count ?? 0
        let newScriptsCount = (incoming.customScriptsData.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [[String: Any]] })?.count ?? 0
        compare(catAuto, loc("ui_custom_script_section", "Custom Scripts"),
                "\(current.customScriptEnabled ? onText : offText) (\(curScriptsCount))",
                "\(incoming.customScriptEnabled ? onText : offText) (\(newScriptsCount))")

        let curChCount = (incoming.eventNotificationChannelsData != nil)
            ? ((current.eventNotificationChannelsData.flatMap { try? JSONDecoder().decode([EventNotificationChannel].self, from: $0) })?.count ?? 0)
            : 0
        let newChCount = (incoming.eventNotificationChannelsData.flatMap { try? JSONDecoder().decode([EventNotificationChannel].self, from: $0) })?.count ?? 0
        if current.eventNotificationsEnabled != incoming.eventNotificationsEnabled || curChCount != newChCount {
            compare(catAuto, loc("ui_event_notif_section", "Push Channels"),
                    "\((current.eventNotificationsEnabled ?? false) ? onText : offText) (\(curChCount))",
                    "\((incoming.eventNotificationsEnabled ?? false) ? onText : offText) (\(newChCount))")
        }

        let curProfilesCount = (current.wifiProfilesData.flatMap { try? JSONDecoder().decode([WiFiProfile].self, from: $0) })?.count ?? 0
        let newProfilesCount = (incoming.wifiProfilesData.flatMap { try? JSONDecoder().decode([WiFiProfile].self, from: $0) })?.count ?? 0
        compare(catProf, loc("ui_profiles_row_title", "Wi-Fi Profiles"), "\(curProfilesCount)", "\(newProfilesCount)")

        let curAppGuards = (current.appLockGuardRulesData.flatMap { try? JSONDecoder().decode([AppLockGuardRule].self, from: $0) })?.count ?? 0
        let newAppGuards = (incoming.appLockGuardRulesData.flatMap { try? JSONDecoder().decode([AppLockGuardRule].self, from: $0) })?.count ?? 0
        if curAppGuards != newAppGuards {
            compare(catBeh, loc("ui_app_guard_section", "App Lock Guard"), "\(curAppGuards)", "\(newAppGuards)")
        }
        if (current.intruderSnapshotEnabled ?? false) != (incoming.intruderSnapshotEnabled ?? false) {
            compare(catBeh, loc("ui_intruder_snapshot_toggle", "Intruder Snapshot"),
                    (current.intruderSnapshotEnabled ?? false) ? onText : offText,
                    (incoming.intruderSnapshotEnabled ?? false) ? onText : offText)
        }
        if (current.powerUnplugAlertEnabled ?? false) != (incoming.powerUnplugAlertEnabled ?? false) {
            compare(catBeh, loc("ui_power_unplug_alert_toggle", "Away Power-Unplug Alert"),
                    (current.powerUnplugAlertEnabled ?? false) ? onText : offText,
                    (incoming.powerUnplugAlertEnabled ?? false) ? onText : offText)
        }

        compare(catShort, loc("ui_global_shortcuts", "Global Hotkeys"), "\(current.shortcutsData.count)", "\(incoming.shortcutsData.count)")
        compare(catDev, loc("ui_diff_device_custom", "Aliases / Offsets"),
                "\(current.deviceAliases.count) / \(current.deviceRSSIOffsets.count)",
                "\(incoming.deviceAliases.count) / \(incoming.deviceRSSIOffsets.count)")

        return items
    }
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

// MARK: - Pure Swift RFC 1321 MD5 (macOS 10.13+ compatible, zero deprecation warnings)

enum PureMD5 {
    private static let shifts: [UInt32] = [
        7, 12, 17, 22,  7, 12, 17, 22,  7, 12, 17, 22,  7, 12, 17, 22,
        5,  9, 14, 20,  5,  9, 14, 20,  5,  9, 14, 20,  5,  9, 14, 20,
        4, 11, 16, 23,  4, 11, 16, 23,  4, 11, 16, 23,  4, 11, 16, 23,
        6, 10, 15, 21,  6, 10, 15, 21,  6, 10, 15, 21,  6, 10, 15, 21,
    ]
    private static let table: [UInt32] = (0..<64).map { i in
        UInt32(floor(abs(sin(Double(i + 1))) * 4294967296.0))
    }

    static func hexDigest(of data: Data) -> String {
        var bytes = [UInt8](data)
        let bitLen = UInt64(bytes.count) * 8
        bytes.append(0x80)
        while (bytes.count % 64) != 56 {
            bytes.append(0)
        }
        var leLen = bitLen.littleEndian
        withUnsafeBytes(of: &leLen) { bytes.append(contentsOf: $0) }

        var a0: UInt32 = 0x67452301
        var b0: UInt32 = 0xefcdab89
        var c0: UInt32 = 0x98badcfe
        var d0: UInt32 = 0x10325476

        for chunkStart in stride(from: 0, to: bytes.count, by: 64) {
            var m = [UInt32](repeating: 0, count: 16)
            for j in 0..<16 {
                let idx = chunkStart + j * 4
                m[j] = UInt32(bytes[idx])
                    | (UInt32(bytes[idx + 1]) << 8)
                    | (UInt32(bytes[idx + 2]) << 16)
                    | (UInt32(bytes[idx + 3]) << 24)
            }
            var a = a0, b = b0, c = c0, d = d0
            for i in 0..<64 {
                let f: UInt32
                let g: Int
                if i < 16 {
                    f = (b & c) | ((~b) & d)
                    g = i
                } else if i < 32 {
                    f = (d & b) | ((~d) & c)
                    g = (5 * i + 1) % 16
                } else if i < 48 {
                    f = b ^ c ^ d
                    g = (3 * i + 5) % 16
                } else {
                    f = c ^ (b | (~d))
                    g = (7 * i) % 16
                }
                let temp = d
                d = c
                c = b
                let sum = a &+ f &+ table[i] &+ m[g]
                let s = shifts[i]
                let rotated = (sum << s) | (sum >> (32 - s))
                b = b &+ rotated
                a = temp
            }
            a0 = a0 &+ a
            b0 = b0 &+ b
            c0 = c0 &+ c
            d0 = d0 &+ d
        }

        func toLEHex(_ v: UInt32) -> String {
            String(format: "%02x%02x%02x%02x", v & 0xff, (v >> 8) & 0xff, (v >> 16) & 0xff, (v >> 24) & 0xff)
        }
        return toLEHex(a0) + toLEHex(b0) + toLEHex(c0) + toLEHex(d0)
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
            case .lockedAway, .lockedSignalLost, .lockedManual:
                weekLocks += 1
                if inToday { todayLocks += 1 }
                if let name = normalizedTriggerDeviceName(ev.deviceName) {
                    deviceCounts[name, default: 0] += 1
                }
            case .lockCanceled:
                weekCanceledLocks += 1
            case .intruded, .powerUnplugged:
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

// MARK: - Debug Console Logging (no-op in Release builds)

@inline(__always)
func bleDebugLog(_ message: @autoclosure () -> String) {
    #if DEBUG
    print(message())
    #endif
}
