import Cocoa

enum QuickActionItem: String, CaseIterable, Identifiable, Codable {
    case lockNow = "lock"
    case pauseAutoLock = "pause"
    case behavior = "behavior"
    case shortcuts = "shortcuts"
    case logs = "logs"
    case settings = "prefs"
    case about = "about"
    case quit = "quit"

    var id: String { rawValue }

    static let defaultOrder: [QuickActionItem] = [
        .lockNow, .pauseAutoLock, .behavior, .shortcuts, .logs, .settings, .about, .quit
    ]

    var defaultSymbol: String {
        switch self {
        case .lockNow: return "lock.fill"
        case .pauseAutoLock: return "pause.circle"
        case .behavior: return "bolt.fill"
        case .shortcuts: return "command"
        case .logs: return "doc.text.magnifyingglass"
        case .settings: return "gearshape"
        case .about: return "info.circle"
        case .quit: return "power"
        }
    }

    var title: String {
        switch self {
        case .lockNow: return t("lock_now")
        case .pauseAutoLock: return t("ui_pause_autolock_menu")
        case .behavior: return t("ui_tab_behavior")
        case .shortcuts: return t("ui_tab_shortcuts")
        case .logs: return t("ui_view_logs")
        case .settings: return t("ui_preferences_plain")
        case .about: return t("about")
        case .quit: return t("quit")
        }
    }
}

struct QuickActionConfig: Codable, Equatable, Identifiable {
    let item: QuickActionItem
    var enabled: Bool

    var id: String { item.rawValue }

    static var defaultConfigs: [QuickActionConfig] {
        QuickActionItem.defaultOrder.map { QuickActionConfig(item: $0, enabled: true) }
    }

    static func normalized(_ list: [QuickActionConfig]) -> [QuickActionConfig] {
        var result: [QuickActionConfig] = []
        var seen = Set<QuickActionItem>()
        for entry in list {
            if !seen.contains(entry.item) {
                seen.insert(entry.item)
                result.append(entry)
            }
        }
        for item in QuickActionItem.defaultOrder where !seen.contains(item) {
            result.append(QuickActionConfig(item: item, enabled: true))
        }
        return result
    }
}

enum MenuBarDisplayStyle: String, CaseIterable, Identifiable {
    case iconOnly = "iconOnly"
    case iconAndBars = "iconAndBars"
    case compactStacked = "compactStacked"
    case iconAndNumber = "iconAndNumber"

    var id: String { rawValue }
}

enum PausePreset: Int, CaseIterable, Identifiable {
    case minutes15 = 15
    case minutes30 = 30
    case minutes60 = 60
    case indefinite = 0

    var id: Int { rawValue }

    var durationSeconds: TimeInterval? {
        rawValue > 0 ? TimeInterval(rawValue * 60) : nil
    }
}

struct CustomScriptItem: Codable, Identifiable, Equatable {
    var id: UUID
    var path: String
    var enabled: Bool
    var triggers: Set<ScriptTriggerEvent>
    var arguments: String
    var useLoginShell: Bool
    var timeoutSeconds: Int
    var cooldownSeconds: Int
    var customEnv: String

    init(
        id: UUID = UUID(),
        path: String,
        enabled: Bool = true,
        triggers: Set<ScriptTriggerEvent> = ScriptTriggerEvent.allSet,
        arguments: String = "",
        useLoginShell: Bool = false,
        timeoutSeconds: Int = 120,
        cooldownSeconds: Int = 0,
        customEnv: String = ""
    ) {
        self.id = id
        self.path = path
        self.enabled = enabled
        self.triggers = triggers
        self.arguments = arguments
        self.useLoginShell = useLoginShell
        self.timeoutSeconds = timeoutSeconds
        self.cooldownSeconds = cooldownSeconds
        self.customEnv = customEnv
    }

    enum CodingKeys: String, CodingKey {
        case id, path, enabled, triggers, arguments
        case useLoginShell, timeoutSeconds, cooldownSeconds, customEnv
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        path = try c.decode(String.self, forKey: .path)
        enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? true
        triggers = try c.decodeIfPresent(Set<ScriptTriggerEvent>.self, forKey: .triggers) ?? ScriptTriggerEvent.allSet
        arguments = try c.decodeIfPresent(String.self, forKey: .arguments) ?? ""
        useLoginShell = try c.decodeIfPresent(Bool.self, forKey: .useLoginShell) ?? false
        timeoutSeconds = try c.decodeIfPresent(Int.self, forKey: .timeoutSeconds) ?? 120
        cooldownSeconds = try c.decodeIfPresent(Int.self, forKey: .cooldownSeconds) ?? 0
        customEnv = try c.decodeIfPresent(String.self, forKey: .customEnv) ?? ""
    }

    var displayName: String {
        URL(fileURLWithPath: (path as NSString).expandingTildeInPath).lastPathComponent
    }

    var displayLabel: String {
        let trimmedArgs = arguments.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedArgs.isEmpty else { return displayName }
        let clipped = trimmedArgs.count > 36 ? String(trimmedArgs.prefix(36)) + "…" : trimmedArgs
        return "\(displayName) (\(clipped))"
    }
}

enum AppLogCategory: String, CaseIterable, Identifiable {
    case lock = "lock"
    case bluetooth = "bluetooth"
    case hotkey = "hotkey"
    case system = "system"

    var id: String { rawValue }
}

struct AppLogEntry: Identifiable, Equatable {
    let id = UUID()
    let date: Date
    let category: AppLogCategory
    let message: String
}

final class AppLogger {
    static let shared = AppLogger()
    static let didAppendNotification = Notification.Name("BLEUnlockAppLoggerDidAppend")

    private let lock = NSLock()
    private var entries: [AppLogEntry] = []
    private let maxEntries = 400
    private let maxLogFileBytes: UInt64 = 1_048_576 // 1 MB rolling cap
    private let ioQueue = DispatchQueue(label: "com.github.Skyearn.BLEUnlock.logger-io", qos: .utility)
    private var lastDedupMessage: String? = nil
    private var lastDedupUptime: TimeInterval = 0

    private static let fileDateFormatter: DateFormatter = {
        let df = DateFormatter()
        df.locale = Locale(identifier: "en_US_POSIX")
        df.dateFormat = "yyyy-MM-dd HH:mm:ss.SSS"
        return df
    }()

    private init() {
        loadPersistedTail()
    }

    func logFileURL() -> URL? {
        guard let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else {
            return nil
        }
        let dir = appSupport.appendingPathComponent("BLEUnlock", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("runtime.log")
    }

    private func loadPersistedTail() {
        guard let url = logFileURL(),
              let text = try? String(contentsOf: url, encoding: .utf8),
              !text.isEmpty else {
            return
        }
        let rawLines = text.split(whereSeparator: \.isNewline).suffix(maxEntries)
        var restored: [AppLogEntry] = []
        restored.reserveCapacity(rawLines.count)
        for raw in rawLines {
            let line = String(raw)
            // Expected format: "yyyy-MM-dd HH:mm:ss.SSS [category] message"
            if line.count > 26,
               let openIdx = line.firstIndex(of: "["),
               let closeIdx = line[openIdx...].firstIndex(of: "]"),
               closeIdx > openIdx {
                let dateStr = String(line[..<openIdx]).trimmingCharacters(in: .whitespaces)
                let catStr = String(line[line.index(after: openIdx)..<closeIdx])
                let msgStart = line.index(after: closeIdx)
                let msg = msgStart < line.endIndex ? String(line[msgStart...]).trimmingCharacters(in: .whitespaces) : ""
                let date = Self.fileDateFormatter.date(from: dateStr) ?? Date()
                let category = AppLogCategory(rawValue: catStr) ?? .system
                restored.append(AppLogEntry(date: date, category: category, message: msg))
            }
        }
        if !restored.isEmpty {
            lock.lock()
            entries = restored
            lock.unlock()
        }
    }

    private func appendLineToDisk(_ entry: AppLogEntry) {
        ioQueue.async { [weak self] in
            guard let self = self, let url = self.logFileURL() else { return }
            let formatted = "\(Self.fileDateFormatter.string(from: entry.date)) [\(entry.category.rawValue)] \(entry.message.replacingOccurrences(of: "\n", with: " "))\n"
            guard let data = formatted.data(using: .utf8) else { return }
            let fm = FileManager.default
            if let attrs = try? fm.attributesOfItem(atPath: url.path),
               let size = attrs[.size] as? UInt64,
               size >= self.maxLogFileBytes {
                let archiveURL = url.deletingLastPathComponent().appendingPathComponent("runtime.log.1")
                try? fm.removeItem(at: archiveURL)
                try? fm.moveItem(at: url, to: archiveURL)
            }
            if !fm.fileExists(atPath: url.path) {
                try? data.write(to: url, options: .atomic)
            } else if let handle = try? FileHandle(forWritingTo: url) {
                defer { try? handle.close() }
                _ = try? handle.seekToEnd()
                try? handle.write(contentsOf: data)
            }
        }
    }

    func log(_ category: AppLogCategory, _ message: String, dedupWindow: TimeInterval = 0) {
        let now = ProcessInfo.processInfo.systemUptime
        lock.lock()
        if dedupWindow > 0, lastDedupMessage == message, now - lastDedupUptime < dedupWindow {
            lock.unlock()
            return
        }
        lastDedupMessage = message
        lastDedupUptime = now
        let entry = AppLogEntry(date: Date(), category: category, message: message)
        entries.append(entry)
        if entries.count > maxEntries {
            entries.removeFirst(entries.count - maxEntries)
        }
        appendLineToDisk(entry)
        lock.unlock()

        DispatchQueue.main.async {
            NotificationCenter.default.post(name: Self.didAppendNotification, object: nil)
        }
    }

    func snapshot() -> [AppLogEntry] {
        lock.lock()
        defer { lock.unlock() }
        return entries
    }

    func clear() {
        lock.lock()
        entries.removeAll()
        lastDedupMessage = nil
        lock.unlock()
        ioQueue.async { [weak self] in
            guard let self = self, let url = self.logFileURL() else { return }
            try? Data().write(to: url, options: .atomic)
        }
        DispatchQueue.main.async {
            NotificationCenter.default.post(name: Self.didAppendNotification, object: nil)
        }
    }

    func revealLogFileInFinder() {
        guard let url = logFileURL() else { return }
        if !FileManager.default.fileExists(atPath: url.path) {
            try? Data().write(to: url, options: .atomic)
        }
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }
}

struct DeviceLockDiagnostic: Identifiable, Equatable {
    let id: UUID
    let name: String
    let rssi: Int?
    let offset: Int
    let role: DeviceRole
    let presence: Bool
    let weakSeconds: Double?
    let sampleAge: Double?
    let isWeakEnough: Bool
    let statusText: String
    let samples: [RSSISamplePoint]
}

struct LockDiagnosticSnapshot: Equatable {
    let summary: String
    let isBlocked: Bool
    let blockedAssertionProcess: String?
    let lockEnabled: Bool
    let lockRSSI: Int
    let unlockRSSI: Int
    let lockLogicText: String
    let awayDelay: Int
    let shouldLockFlag: Bool
    let timerRunning: Bool
    let idleSeconds: Int
    let devices: [DeviceLockDiagnostic]
}

enum AppNotificationKind: String {
    case lock
    case update
}

enum ManagedMediaApp: String, CaseIterable, Hashable, Identifiable, Codable {
    case music
    case tv
    case quickTimePlayer
    case spotify
    case vlc
    case safari
    case chrome
    case arc
    case edge
    case brave

    var id: String { rawValue }

    static let defaultEnabled: Set<ManagedMediaApp> = [.music, .quickTimePlayer, .spotify, .safari]

    var bundleIdentifier: String {
        switch self {
        case .music: return "com.apple.Music"
        case .tv: return "com.apple.TV"
        case .quickTimePlayer: return "com.apple.QuickTimePlayerX"
        case .spotify: return "com.spotify.client"
        case .vlc: return "org.videolan.vlc"
        case .safari: return "com.apple.Safari"
        case .chrome: return "com.google.Chrome"
        case .arc: return "company.thebrowser.Browser"
        case .edge: return "com.microsoft.edgemac"
        case .brave: return "com.brave.Browser"
        }
    }

    var displayName: String {
        switch self {
        case .music: return "Music"
        case .tv: return "Apple TV"
        case .quickTimePlayer: return "QuickTime Player"
        case .spotify: return "Spotify"
        case .vlc: return "VLC"
        case .safari: return "Safari"
        case .chrome: return "Google Chrome"
        case .arc: return "Arc"
        case .edge: return "Microsoft Edge"
        case .brave: return "Brave Browser"
        }
    }

    var appleScriptApplicationName: String {
        switch self {
        case .tv: return "TV"
        default: return displayName
        }
    }

    var isChromiumBrowser: Bool {
        switch self {
        case .chrome, .arc, .edge, .brave:
            return true
        default:
            return false
        }
    }

    var requiresBrowserJavaScriptSetting: Bool {
        self == .safari || isChromiumBrowser
    }
}

