import Foundation

// MARK: - Weekly Report & AI Analysis Models

enum AIProviderFormat: String, Codable, CaseIterable, Identifiable {
    case openAI
    case claude

    var id: String { rawValue }

    var defaultEndpointURL: String {
        switch self {
        case .openAI: return "https://api.openai.com/v1"
        case .claude: return "https://api.anthropic.com/v1"
        }
    }

    var defaultModel: String {
        switch self {
        case .openAI: return "gpt-4o-mini"
        case .claude: return "claude-sonnet-4-5"
        }
    }
}

struct AIAnalysisConfig: Codable, Equatable {
    var enabled: Bool
    var format: AIProviderFormat
    var endpointURL: String
    var apiKey: String
    var model: String
    var customPrompt: String
    var allowInsecureSSL: Bool

    static let defaultConfig = AIAnalysisConfig(
        enabled: false,
        format: .openAI,
        endpointURL: AIProviderFormat.openAI.defaultEndpointURL,
        apiKey: "",
        model: AIProviderFormat.openAI.defaultModel,
        customPrompt: "",
        allowInsecureSSL: false
    )

    init(
        enabled: Bool = false,
        format: AIProviderFormat = .openAI,
        endpointURL: String = AIProviderFormat.openAI.defaultEndpointURL,
        apiKey: String = "",
        model: String = AIProviderFormat.openAI.defaultModel,
        customPrompt: String = "",
        allowInsecureSSL: Bool = false
    ) {
        self.enabled = enabled
        self.format = format
        self.endpointURL = endpointURL
        self.apiKey = apiKey
        self.model = model
        self.customPrompt = customPrompt
        self.allowInsecureSSL = allowInsecureSSL
    }

    enum CodingKeys: String, CodingKey {
        case enabled, format, endpointURL, apiKey, model, customPrompt, allowInsecureSSL
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? false
        format = try c.decodeIfPresent(AIProviderFormat.self, forKey: .format) ?? .openAI
        endpointURL = try c.decodeIfPresent(String.self, forKey: .endpointURL) ?? format.defaultEndpointURL
        apiKey = try c.decodeIfPresent(String.self, forKey: .apiKey) ?? ""
        model = try c.decodeIfPresent(String.self, forKey: .model) ?? format.defaultModel
        customPrompt = try c.decodeIfPresent(String.self, forKey: .customPrompt) ?? ""
        allowInsecureSSL = try c.decodeIfPresent(Bool.self, forKey: .allowInsecureSSL) ?? false
    }

    func redactedForBackup() -> AIAnalysisConfig {
        var copy = self
        copy.apiKey = ""
        let trimmed = copy.endpointURL.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty, var comps = URLComponents(string: trimmed) {
            comps.user = nil
            comps.password = nil
            comps.query = nil
            if let clean = comps.string {
                copy.endpointURL = clean
            }
        }
        return copy
    }
}

enum WeeklyReportRange: Int, Codable, CaseIterable, Identifiable {
    case days7 = 7
    case days15 = 15
    case days30 = 30

    var id: Int { rawValue }
}

struct WeeklyReportConfig: Codable, Equatable {
    /// Whether periodic weekly report pushing is enabled.
    var enabled: Bool
    /// Calendar weekday: 1 = Sun, 2 = Mon, ..., 7 = Sat.
    var weekday: Int
    /// Scheduled hour (0...23).
    var hour: Int
    /// Scheduled minute (0 or 30).
    var minute: Int
    /// Selected summary window in days (7, 15, or 30).
    var reportDays: Int
    /// Specific channel UUIDs to send to; empty means all enabled push channels.
    var selectedChannelIDs: [UUID]
    /// When true and AI is enabled & valid, attach AI analysis to scheduled pushes.
    var includeAIAnalysis: Bool
    /// Timestamp of the last scheduled or manual push.
    var lastSentAt: Date?
    /// Period identifier (e.g. "2026-12-28-09:00") of the last scheduled push to prevent duplicates.
    var lastSentPeriodKey: String?
    /// AI API settings (OpenAI compatible / Claude Anthropic).
    var ai: AIAnalysisConfig

    static let defaultConfig = WeeklyReportConfig(
        enabled: false,
        weekday: 2, // Monday
        hour: 9,
        minute: 0,
        reportDays: 7,
        selectedChannelIDs: [],
        includeAIAnalysis: true,
        lastSentAt: nil,
        lastSentPeriodKey: nil,
        ai: .defaultConfig
    )

    init(
        enabled: Bool = false,
        weekday: Int = 2,
        hour: Int = 9,
        minute: Int = 0,
        reportDays: Int = 7,
        selectedChannelIDs: [UUID] = [],
        includeAIAnalysis: Bool = true,
        lastSentAt: Date? = nil,
        lastSentPeriodKey: String? = nil,
        ai: AIAnalysisConfig = .defaultConfig
    ) {
        self.enabled = enabled
        self.weekday = min(7, max(1, weekday))
        self.hour = min(23, max(0, hour))
        self.minute = minute >= 30 ? 30 : 0
        self.reportDays = WeeklyReportRange(rawValue: reportDays)?.rawValue ?? 7
        self.selectedChannelIDs = selectedChannelIDs
        self.includeAIAnalysis = includeAIAnalysis
        self.lastSentAt = lastSentAt
        self.lastSentPeriodKey = lastSentPeriodKey
        self.ai = ai
    }

    enum CodingKeys: String, CodingKey {
        case enabled, weekday, hour, minute, reportDays, selectedChannelIDs
        case includeAIAnalysis, lastSentAt, lastSentPeriodKey, ai
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? false
        weekday = min(7, max(1, try c.decodeIfPresent(Int.self, forKey: .weekday) ?? 2))
        hour = min(23, max(0, try c.decodeIfPresent(Int.self, forKey: .hour) ?? 9))
        let rawMin = try c.decodeIfPresent(Int.self, forKey: .minute) ?? 0
        minute = rawMin >= 30 ? 30 : 0
        let rawDays = try c.decodeIfPresent(Int.self, forKey: .reportDays) ?? 7
        reportDays = WeeklyReportRange(rawValue: rawDays)?.rawValue ?? 7
        selectedChannelIDs = try c.decodeIfPresent([UUID].self, forKey: .selectedChannelIDs) ?? []
        includeAIAnalysis = try c.decodeIfPresent(Bool.self, forKey: .includeAIAnalysis) ?? true
        lastSentAt = try c.decodeIfPresent(Date.self, forKey: .lastSentAt)
        lastSentPeriodKey = try c.decodeIfPresent(String.self, forKey: .lastSentPeriodKey)
        ai = try c.decodeIfPresent(AIAnalysisConfig.self, forKey: .ai) ?? .defaultConfig
    }

    var formattedTime: String {
        String(format: "%02d:%02d", hour, minute)
    }

    func redactedForBackup() -> WeeklyReportConfig {
        var copy = self
        copy.ai = ai.redactedForBackup()
        return copy
    }
}

struct WeeklyReportDayStat: Codable, Equatable, Identifiable {
    let dayStart: Date
    let unlocks: Int
    let locks: Int
    let awayCount: Int
    let awaySeconds: TimeInterval
    let alerts: Int

    var id: Date { dayStart }
}

struct WeeklyReportDeviceRank: Codable, Equatable, Identifiable {
    let name: String
    let count: Int
    var id: String { name }
}

struct WeeklyReportConfigContext: Codable, Equatable {
    let unlockRSSI: Int
    let lockRSSI: Int
    let lockDelay: Int
    let passiveMode: Bool
    let unlockMode: String
}

struct WeeklyReportSnapshot: Codable, Equatable, Identifiable {
    let id: UUID
    let generatedAt: Date
    let periodStart: Date
    let periodEnd: Date
    let periodDays: Int

    let totalUnlocks: Int
    let totalAutoLocks: Int
    let totalManualLocks: Int
    let totalAwayLocks: Int
    let totalLostLocks: Int
    let totalCanceledLocks: Int
    let totalUnconfirmedLocks: Int
    let totalIntruderAlerts: Int
    let totalPowerUnplugAlerts: Int
    let totalScriptsOK: Int
    let totalScriptsFailed: Int

    let awaySessionsCount: Int
    let totalAwaySeconds: TimeInterval
    let averageAwaySeconds: TimeInterval
    let longestAwaySeconds: TimeInterval
    let overnightSessionsCount: Int
    let averageLockDelaySeconds: Int?

    let topDevices: [WeeklyReportDeviceRank]
    let dailyStats: [WeeklyReportDayStat]
    let configContext: WeeklyReportConfigContext?

    var aiSummary: String?
    var aiModelUsed: String?

    var totalAlerts: Int {
        totalIntruderAlerts + totalPowerUnplugAlerts + totalUnconfirmedLocks
    }

    var cancelRatePercent: Int {
        let attempts = totalAutoLocks + totalCanceledLocks
        guard attempts > 0 else { return 0 }
        return Int((Double(totalCanceledLocks) * 100.0 / Double(attempts)).rounded())
    }

    var hasAnyActivity: Bool {
        totalUnlocks > 0 || totalAutoLocks > 0 || totalManualLocks > 0 ||
        awaySessionsCount > 0 || totalAlerts > 0 || totalScriptsOK > 0 || totalScriptsFailed > 0
    }

    init(
        id: UUID,
        generatedAt: Date,
        periodStart: Date,
        periodEnd: Date,
        periodDays: Int = 7,
        totalUnlocks: Int,
        totalAutoLocks: Int,
        totalManualLocks: Int,
        totalAwayLocks: Int,
        totalLostLocks: Int,
        totalCanceledLocks: Int,
        totalUnconfirmedLocks: Int,
        totalIntruderAlerts: Int,
        totalPowerUnplugAlerts: Int,
        totalScriptsOK: Int,
        totalScriptsFailed: Int,
        awaySessionsCount: Int,
        totalAwaySeconds: TimeInterval,
        averageAwaySeconds: TimeInterval,
        longestAwaySeconds: TimeInterval,
        overnightSessionsCount: Int,
        averageLockDelaySeconds: Int?,
        topDevices: [WeeklyReportDeviceRank],
        dailyStats: [WeeklyReportDayStat],
        configContext: WeeklyReportConfigContext?,
        aiSummary: String?,
        aiModelUsed: String?
    ) {
        self.id = id
        self.generatedAt = generatedAt
        self.periodStart = periodStart
        self.periodEnd = periodEnd
        self.periodDays = periodDays
        self.totalUnlocks = totalUnlocks
        self.totalAutoLocks = totalAutoLocks
        self.totalManualLocks = totalManualLocks
        self.totalAwayLocks = totalAwayLocks
        self.totalLostLocks = totalLostLocks
        self.totalCanceledLocks = totalCanceledLocks
        self.totalUnconfirmedLocks = totalUnconfirmedLocks
        self.totalIntruderAlerts = totalIntruderAlerts
        self.totalPowerUnplugAlerts = totalPowerUnplugAlerts
        self.totalScriptsOK = totalScriptsOK
        self.totalScriptsFailed = totalScriptsFailed
        self.awaySessionsCount = awaySessionsCount
        self.totalAwaySeconds = totalAwaySeconds
        self.averageAwaySeconds = averageAwaySeconds
        self.longestAwaySeconds = longestAwaySeconds
        self.overnightSessionsCount = overnightSessionsCount
        self.averageLockDelaySeconds = averageLockDelaySeconds
        self.topDevices = topDevices
        self.dailyStats = dailyStats
        self.configContext = configContext
        self.aiSummary = aiSummary
        self.aiModelUsed = aiModelUsed
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        generatedAt = try c.decode(Date.self, forKey: .generatedAt)
        periodStart = try c.decode(Date.self, forKey: .periodStart)
        periodEnd = try c.decode(Date.self, forKey: .periodEnd)
        dailyStats = try c.decode([WeeklyReportDayStat].self, forKey: .dailyStats)
        periodDays = try c.decodeIfPresent(Int.self, forKey: .periodDays) ?? max(7, dailyStats.count)
        totalUnlocks = try c.decode(Int.self, forKey: .totalUnlocks)
        totalAutoLocks = try c.decode(Int.self, forKey: .totalAutoLocks)
        totalManualLocks = try c.decode(Int.self, forKey: .totalManualLocks)
        totalAwayLocks = try c.decode(Int.self, forKey: .totalAwayLocks)
        totalLostLocks = try c.decode(Int.self, forKey: .totalLostLocks)
        totalCanceledLocks = try c.decode(Int.self, forKey: .totalCanceledLocks)
        totalUnconfirmedLocks = try c.decode(Int.self, forKey: .totalUnconfirmedLocks)
        totalIntruderAlerts = try c.decode(Int.self, forKey: .totalIntruderAlerts)
        totalPowerUnplugAlerts = try c.decode(Int.self, forKey: .totalPowerUnplugAlerts)
        totalScriptsOK = try c.decode(Int.self, forKey: .totalScriptsOK)
        totalScriptsFailed = try c.decode(Int.self, forKey: .totalScriptsFailed)
        awaySessionsCount = try c.decode(Int.self, forKey: .awaySessionsCount)
        totalAwaySeconds = try c.decode(TimeInterval.self, forKey: .totalAwaySeconds)
        averageAwaySeconds = try c.decode(TimeInterval.self, forKey: .averageAwaySeconds)
        longestAwaySeconds = try c.decode(TimeInterval.self, forKey: .longestAwaySeconds)
        overnightSessionsCount = try c.decode(Int.self, forKey: .overnightSessionsCount)
        averageLockDelaySeconds = try c.decodeIfPresent(Int.self, forKey: .averageLockDelaySeconds)
        topDevices = try c.decode([WeeklyReportDeviceRank].self, forKey: .topDevices)
        configContext = try c.decodeIfPresent(WeeklyReportConfigContext.self, forKey: .configContext)
        aiSummary = try c.decodeIfPresent(String.self, forKey: .aiSummary)
        aiModelUsed = try c.decodeIfPresent(String.self, forKey: .aiModelUsed)
    }
}

// MARK: - Weekly Report Builder & Formatter

enum WeeklyReportBuilder {
    private static let formatterQueue = DispatchQueue(label: "com.bleunlock.weeklyreport.fmt")
    private static let shortDateFormatter: DateFormatter = {
        let df = DateFormatter()
        df.locale = Locale(identifier: "en_US_POSIX")
        df.dateFormat = "MM/dd"
        return df
    }()

    private static let footerTimestampFormatter: DateFormatter = {
        let df = DateFormatter()
        df.locale = Locale(identifier: "en_US_POSIX")
        df.dateFormat = "yyyy-MM-dd HH:mm:ss"
        return df
    }()

    static func build(
        events: [ActivityEvent],
        briefs: [ReturnBrief],
        scriptHistory: [ScriptExecutionRecord],
        configContext: WeeklyReportConfigContext?,
        periodDays: Int = 7,
        now: Date = Date(),
        calendar: Calendar = .current
    ) -> WeeklyReportSnapshot {
        let normalizedDays = max(1, min(30, periodDays))
        let todayStart = calendar.startOfDay(for: now)
        let periodStart = calendar.date(byAdding: .day, value: -(normalizedDays - 1), to: todayStart)
            ?? now.addingTimeInterval(-Double(normalizedDays) * 86400)
        let windowCutoff = periodStart

        var totalUnlocks = 0
        var totalAwayLocks = 0
        var totalLostLocks = 0
        var totalManualLocks = 0
        var totalCanceledLocks = 0
        var totalUnconfirmedLocks = 0
        var totalIntruderAlerts = 0
        var totalPowerUnplugAlerts = 0
        var totalScriptsOK = 0
        var totalScriptsFailed = 0
        var deviceCounts: [String: Int] = [:]

        // Prepare daily buckets [periodStart ... todayStart]
        var dayStarts: [Date] = []
        for offset in 0..<normalizedDays {
            if let d = calendar.date(byAdding: .day, value: offset, to: periodStart) {
                dayStarts.append(calendar.startOfDay(for: d))
            }
        }
        var dayUnlocks = Array(repeating: 0, count: dayStarts.count)
        var dayLocks = Array(repeating: 0, count: dayStarts.count)
        var dayAwayCount = Array(repeating: 0, count: dayStarts.count)
        var dayAwaySec = Array(repeating: TimeInterval(0), count: dayStarts.count)
        var dayAlerts = Array(repeating: 0, count: dayStarts.count)

        func dayIndex(for date: Date) -> Int? {
            let d = calendar.startOfDay(for: date)
            return dayStarts.firstIndex(where: { calendar.isDate($0, inSameDayAs: d) })
        }

        for ev in events where ev.date >= windowCutoff && ev.date <= now.addingTimeInterval(60) {
            let idx = dayIndex(for: ev.date)
            switch ev.kind {
            case .unlocked, .woke:
                totalUnlocks += 1
                if let idx { dayUnlocks[idx] += 1 }
                if let norm = ActivityHistoryInsightsBuilder.normalizedTriggerDeviceName(ev.deviceName), !norm.isEmpty {
                    deviceCounts[norm, default: 0] += 1
                }
            case .lockedAway:
                totalAwayLocks += 1
                if let idx { dayLocks[idx] += 1 }
                if let norm = ActivityHistoryInsightsBuilder.normalizedTriggerDeviceName(ev.deviceName), !norm.isEmpty {
                    deviceCounts[norm, default: 0] += 1
                }
            case .lockedSignalLost:
                totalLostLocks += 1
                if let idx { dayLocks[idx] += 1 }
                if let norm = ActivityHistoryInsightsBuilder.normalizedTriggerDeviceName(ev.deviceName), !norm.isEmpty {
                    deviceCounts[norm, default: 0] += 1
                }
            case .lockedManual, .lockedAntiTamper:
                totalManualLocks += 1
                if let idx { dayLocks[idx] += 1 }
            case .lockCanceled:
                totalCanceledLocks += 1
            case .lockUnconfirmed:
                totalUnconfirmedLocks += 1
                if let idx { dayAlerts[idx] += 1 }
            case .intruded:
                totalIntruderAlerts += 1
                if let idx { dayAlerts[idx] += 1 }
            case .powerUnplugged:
                totalPowerUnplugAlerts += 1
                if let idx { dayAlerts[idx] += 1 }
            case .scriptExecuted:
                totalScriptsOK += 1
            case .scriptFailed:
                totalScriptsFailed += 1
            default:
                break
            }
        }

        // Cross-check scriptHistory if activity events were pruned or had fewer script records
        let recentScripts = scriptHistory.filter { $0.startedAt >= windowCutoff && $0.exitCode != nil && $0.eventLabel != "test" }
        let histOK = recentScripts.filter { $0.exitCode == 0 }.count
        let histFail = recentScripts.filter { ($0.exitCode ?? 0) != 0 }.count
        totalScriptsOK = max(totalScriptsOK, histOK)
        totalScriptsFailed = max(totalScriptsFailed, histFail)

        // Aggregate completed ReturnBrief sessions overlapping the 7-day window
        let completedBriefs = briefs.filter { brief in
            guard let end = brief.endedAt else { return false }
            return end > windowCutoff && brief.startedAt <= now.addingTimeInterval(60)
        }
        var totalAwaySeconds: TimeInterval = 0
        var longestAwaySeconds: TimeInterval = 0
        var overnightCount = 0
        var lockDelays: [Int] = []

        for brief in completedBriefs {
            let dur = brief.duration
            totalAwaySeconds += dur
            if dur > longestAwaySeconds { longestAwaySeconds = dur }
            if let end = brief.endedAt, !calendar.isDate(brief.startedAt, inSameDayAs: end) {
                overnightCount += 1
            }
            if let delay = brief.lockDelay {
                lockDelays.append(delay)
            }
            // Count departure once on its starting day (or first day inside window if started earlier)
            if let startIdx = dayIndex(for: max(brief.startedAt, windowCutoff)) {
                dayAwayCount[startIdx] += 1
            }
            for (i, dayStart) in dayStarts.enumerated() {
                if let portion = brief.duration(within: dayStart, calendar: calendar), portion > 0 {
                    dayAwaySec[i] += portion
                }
            }
        }

        let avgAway = completedBriefs.isEmpty ? 0 : totalAwaySeconds / Double(completedBriefs.count)
        let avgLockDelay: Int? = lockDelays.isEmpty ? nil : Int((Double(lockDelays.reduce(0, +)) / Double(lockDelays.count)).rounded())

        let topDevices = deviceCounts
            .sorted { a, b in a.value != b.value ? a.value > b.value : a.key < b.key }
            .prefix(5)
            .map { WeeklyReportDeviceRank(name: $0.key, count: $0.value) }

        let dailyStats = dayStarts.enumerated().map { idx, d in
            WeeklyReportDayStat(
                dayStart: d,
                unlocks: dayUnlocks[idx],
                locks: dayLocks[idx],
                awayCount: dayAwayCount[idx],
                awaySeconds: dayAwaySec[idx],
                alerts: dayAlerts[idx]
            )
        }

        return WeeklyReportSnapshot(
            id: UUID(),
            generatedAt: now,
            periodStart: periodStart,
            periodEnd: now,
            periodDays: normalizedDays,
            totalUnlocks: totalUnlocks,
            totalAutoLocks: totalAwayLocks + totalLostLocks,
            totalManualLocks: totalManualLocks,
            totalAwayLocks: totalAwayLocks,
            totalLostLocks: totalLostLocks,
            totalCanceledLocks: totalCanceledLocks,
            totalUnconfirmedLocks: totalUnconfirmedLocks,
            totalIntruderAlerts: totalIntruderAlerts,
            totalPowerUnplugAlerts: totalPowerUnplugAlerts,
            totalScriptsOK: totalScriptsOK,
            totalScriptsFailed: totalScriptsFailed,
            awaySessionsCount: completedBriefs.count,
            totalAwaySeconds: totalAwaySeconds,
            averageAwaySeconds: avgAway,
            longestAwaySeconds: longestAwaySeconds,
            overnightSessionsCount: overnightCount,
            averageLockDelaySeconds: avgLockDelay,
            topDevices: topDevices,
            dailyStats: dailyStats,
            configContext: configContext,
            aiSummary: nil,
            aiModelUsed: nil
        )
    }

    static func formatDuration(_ seconds: TimeInterval, chinese: Bool) -> String {
        let clamped = max(0, seconds)
        let roundedSec = Int(clamped.rounded())
        if roundedSec < 60 {
            return chinese ? "\(roundedSec) 秒" : "\(roundedSec)s"
        }
        let totalMins = max(1, Int((clamped / 60.0).rounded()))
        if totalMins < 60 {
            return chinese ? "\(totalMins) 分钟" : "\(totalMins) min"
        }
        let h = totalMins / 60
        let m = totalMins % 60
        if m == 0 {
            return chinese ? "\(h) 小时" : "\(h) hr"
        }
        return chinese ? "\(h) 小时 \(m) 分钟" : "\(h) hr \(m) min"
    }

    static func formatPeriodRange(_ snapshot: WeeklyReportSnapshot) -> String {
        formatterQueue.sync {
            "\(shortDateFormatter.string(from: snapshot.periodStart)) – \(shortDateFormatter.string(from: snapshot.periodEnd))"
        }
    }

    static func isPreferredChinese() -> Bool {
        Locale.preferredLanguages.first?.lowercased().hasPrefix("zh") == true
    }

    /// Formats a clean plain-text weekly report body suitable for Email, Bark, Telegram, Feishu, etc.
    static func formatNotificationBody(
        snapshot: WeeklyReportSnapshot,
        hostName: String,
        chinese: Bool = isPreferredChinese()
    ) -> String {
        let range = formatPeriodRange(snapshot)
        let totalAwayStr = formatDuration(snapshot.totalAwaySeconds, chinese: chinese)
        let avgAwayStr = formatDuration(snapshot.averageAwaySeconds, chinese: chinese)
        let longestStr = formatDuration(snapshot.longestAwaySeconds, chinese: chinese)

        var lines: [String] = []
        if chinese {
            lines.append("统计周期：\(range)（\(hostName)）")
            lines.append("")
            lines.append("【核心数据】")
            lines.append("• 自动解锁：\(snapshot.totalUnlocks) 次")
            lines.append("• 自动锁屏：\(snapshot.totalAutoLocks) 次（远离 \(snapshot.totalAwayLocks) / 失联 \(snapshot.totalLostLocks)），手动锁屏 \(snapshot.totalManualLocks) 次")
            if snapshot.awaySessionsCount > 0 {
                lines.append("• 离座汇总：\(snapshot.awaySessionsCount) 次，累计 \(totalAwayStr)（均值 \(avgAwayStr)，最长 \(longestStr)\(snapshot.overnightSessionsCount > 0 ? "，跨日 \(snapshot.overnightSessionsCount) 次" : "")）")
            }
            lines.append("• 防误锁取消：\(snapshot.totalCanceledLocks) 次（取消率 \(snapshot.cancelRatePercent)%）")
            if snapshot.totalAlerts > 0 {
                lines.append("• 安全提醒：\(snapshot.totalAlerts) 次（异常解锁 \(snapshot.totalIntruderAlerts) / 离座断电 \(snapshot.totalPowerUnplugAlerts) / 锁屏未确认 \(snapshot.totalUnconfirmedLocks)）")
            } else {
                lines.append("• 安全状态：本周无异常告警")
            }
            if snapshot.totalScriptsOK + snapshot.totalScriptsFailed > 0 {
                lines.append("• 脚本执行：成功 \(snapshot.totalScriptsOK) 次，失败 \(snapshot.totalScriptsFailed) 次")
            }
            if !snapshot.topDevices.isEmpty {
                let topStr = snapshot.topDevices.prefix(3).map { "\($0.name)(\($0.count))" }.joined(separator: "、")
                lines.append("• 常用设备：\(topStr)")
            }
            if let ai = snapshot.aiSummary?.trimmingCharacters(in: .whitespacesAndNewlines), !ai.isEmpty {
                lines.append("")
                lines.append("【AI 智能分析】")
                lines.append(ai)
            }
        } else {
            lines.append("Period: \(range) (\(hostName))")
            lines.append("")
            lines.append("[Weekly Metrics]")
            lines.append("• Auto Unlocks: \(snapshot.totalUnlocks)")
            lines.append("• Auto Locks: \(snapshot.totalAutoLocks) (Away \(snapshot.totalAwayLocks) / Lost \(snapshot.totalLostLocks)), Manual Locks: \(snapshot.totalManualLocks)")
            if snapshot.awaySessionsCount > 0 {
                lines.append("• Away Sessions: \(snapshot.awaySessionsCount), Total \(totalAwayStr) (Avg \(avgAwayStr), Longest \(longestStr)\(snapshot.overnightSessionsCount > 0 ? ", Overnight \(snapshot.overnightSessionsCount)" : ""))")
            }
            lines.append("• Canceled Lock Countdowns: \(snapshot.totalCanceledLocks) (Cancel Rate \(snapshot.cancelRatePercent)%)")
            if snapshot.totalAlerts > 0 {
                lines.append("• Security Alerts: \(snapshot.totalAlerts) (Unusual Unlock \(snapshot.totalIntruderAlerts) / Power Unplug \(snapshot.totalPowerUnplugAlerts) / Unconfirmed Lock \(snapshot.totalUnconfirmedLocks))")
            } else {
                lines.append("• Security Status: No anomalies recorded this week")
            }
            if snapshot.totalScriptsOK + snapshot.totalScriptsFailed > 0 {
                lines.append("• Custom Scripts: \(snapshot.totalScriptsOK) succeeded, \(snapshot.totalScriptsFailed) failed")
            }
            if !snapshot.topDevices.isEmpty {
                let topStr = snapshot.topDevices.prefix(3).map { "\($0.name) (\($0.count))" }.joined(separator: ", ")
                lines.append("• Active Devices: \(topStr)")
            }
            if let ai = snapshot.aiSummary?.trimmingCharacters(in: .whitespacesAndNewlines), !ai.isEmpty {
                lines.append("")
                lines.append("[AI Insights]")
                lines.append(ai)
            }
        }
        return lines.joined(separator: "\n")
    }

    /// Formats a rich, mobile- and desktop-friendly HTML email for Weekly Reports.
    static func formatNotificationHTML(
        snapshot: WeeklyReportSnapshot,
        hostName: String,
        chinese: Bool = isPreferredChinese()
    ) -> String {
        let range = formatPeriodRange(snapshot)
        let totalAwayStr = snapshot.awaySessionsCount > 0
            ? formatDuration(snapshot.totalAwaySeconds, chinese: chinese)
            : "0"
        let avgAwayStr = formatDuration(snapshot.averageAwaySeconds, chinese: chinese)
        let longestStr = formatDuration(snapshot.longestAwaySeconds, chinese: chinese)
        let esc = EmailHTMLRenderer.escapeHTML

        let headingTitle = chinese ? "周期汇总报告" : "Weekly Summary Report"
        let periodBadge = chinese ? "近 \(snapshot.periodDays) 天 · \(range)" : "Last \(snapshot.periodDays) Days · \(range)"

        func kpiBox(label: String, value: String, sub: String, accent: String) -> String {
            """
            <td width="50%" style="padding:6px;vertical-align:top;">
              <div style="background:#f8fafc;border:1px solid #e2e8f0;border-radius:10px;padding:12px 14px;">
                <div style="font-size:11px;font-weight:600;color:\(accent);margin-bottom:5px;">\(esc(label))</div>
                <div style="font-size:18px;font-weight:700;color:#0f172a;line-height:1.25;font-variant-numeric:tabular-nums;">\(esc(value))</div>
                <div style="font-size:11px;color:#64748b;margin-top:4px;line-height:1.35;">\(esc(sub))</div>
              </div>
            </td>
            """
        }

        let kpi1 = kpiBox(
            label: chinese ? "累计离座" : "Time Away",
            value: totalAwayStr,
            sub: chinese
                ? "共 \(snapshot.awaySessionsCount) 次\(snapshot.overnightSessionsCount > 0 ? " · 跨日 \(snapshot.overnightSessionsCount) 次" : "")"
                : "\(snapshot.awaySessionsCount) sessions\(snapshot.overnightSessionsCount > 0 ? " · \(snapshot.overnightSessionsCount) overnight" : "")",
            accent: "#2563eb"
        )
        let kpi2 = kpiBox(
            label: chinese ? "解锁 / 自动锁屏" : "Unlocks / Auto Locks",
            value: "\(snapshot.totalUnlocks) / \(snapshot.totalAutoLocks)",
            sub: chinese
                ? "远离 \(snapshot.totalAwayLocks) · 失联 \(snapshot.totalLostLocks) · 手动 \(snapshot.totalManualLocks)"
                : "Away \(snapshot.totalAwayLocks) · Lost \(snapshot.totalLostLocks) · Manual \(snapshot.totalManualLocks)",
            accent: "#059669"
        )
        let kpi3 = kpiBox(
            label: chinese ? "防误锁取消" : "Canceled Locks",
            value: "\(snapshot.totalCanceledLocks)",
            sub: chinese ? "取消率 \(snapshot.cancelRatePercent)%" : "Cancel rate \(snapshot.cancelRatePercent)%",
            accent: snapshot.cancelRatePercent >= 35 ? "#d97706" : "#0891b2"
        )
        let kpi4 = kpiBox(
            label: chinese ? "安全与脚本" : "Security & Scripts",
            value: snapshot.totalAlerts > 0
                ? (chinese ? "\(snapshot.totalAlerts) 条提醒" : "\(snapshot.totalAlerts) alerts")
                : (chinese ? "安全正常" : "All Clear"),
            sub: chinese
                ? "脚本 \(snapshot.totalScriptsOK) 成功 / \(snapshot.totalScriptsFailed) 失败"
                : "Scripts \(snapshot.totalScriptsOK) ok / \(snapshot.totalScriptsFailed) fail",
            accent: snapshot.totalAlerts > 0 ? "#ea580c" : "#16a34a"
        )

        // Structured details card: Row 1 = 3-column away/lock stats, Row 2 = top devices with proportional bars
        var statsCells: [(label: String, value: String)] = []
        if snapshot.awaySessionsCount > 0 {
            statsCells.append((chinese ? "平均单次离座" : "Avg Away", avgAwayStr))
            statsCells.append((chinese ? "最长单次离座" : "Longest Away", longestStr))
        }
        if let delay = snapshot.averageLockDelaySeconds {
            statsCells.append((chinese ? "平均锁屏耗时" : "Avg Lock Delay", chinese ? "\(delay) 秒" : "\(delay)s"))
        }

        var statsRowHTML = ""
        if !statsCells.isEmpty {
            let colWidth = 100 / statsCells.count
            let cells = statsCells.enumerated().map { idx, item -> String in
                let borderLeft = idx > 0 ? "border-left:1px solid #e2e8f0;padding-left:14px;" : ""
                return """
                <td width="\(colWidth)%" style="vertical-align:top;\(borderLeft)padding-right:8px;">
                  <div style="font-size:11px;color:#64748b;margin-bottom:4px;">\(esc(item.label))</div>
                  <div style="font-size:13.5px;font-weight:700;color:#0f172a;font-variant-numeric:tabular-nums;">\(esc(item.value))</div>
                </td>
                """
            }.joined()
            statsRowHTML = """
            <table role="presentation" width="100%" cellspacing="0" cellpadding="0">
              <tr>\(cells)</tr>
            </table>
            """
        }

        var devicesHTML = ""
        let topDevs = Array(snapshot.topDevices.prefix(4))
        if !topDevs.isEmpty {
            let maxDevCount = max(1, topDevs.map(\.count).max() ?? 1)
            let totalDevCount = max(1, topDevs.reduce(0) { $0 + $1.count })
            var devRows = ""
            for dev in topDevs {
                let pct = max(6, Int((Double(dev.count) * 100.0 / Double(maxDevCount)).rounded()))
                let sharePct = Int((Double(dev.count) * 100.0 / Double(totalDevCount)).rounded())
                let countText = chinese ? "\(dev.count) 次" : "\(dev.count)"
                devRows += """
                <tr>
                  <td style="padding:5px 10px 5px 0;font-size:12.5px;font-weight:500;color:#1e293b;white-space:nowrap;max-width:190px;overflow:hidden;text-overflow:ellipsis;">\(esc(dev.name))</td>
                  <td width="100%" style="padding:5px 10px 5px 0;vertical-align:middle;">
                    <div style="height:7px;background:#e2e8f0;border-radius:999px;overflow:hidden;">
                      <div style="height:7px;width:\(pct)%;background:#3b82f6;border-radius:999px;"></div>
                    </div>
                  </td>
                  <td align="right" style="padding:5px 0;font-size:12px;color:#475569;white-space:nowrap;font-variant-numeric:tabular-nums;">
                    <strong style="color:#0f172a;font-weight:600;">\(esc(countText))</strong> <span style="color:#94a3b8;font-size:11px;">(\(sharePct)%)</span>
                  </td>
                </tr>
                """
            }
            let dividerTop = statsRowHTML.isEmpty ? "" : "margin-top:12px;padding-top:12px;border-top:1px solid #e2e8f0;"
            let devTitle = chinese ? "活跃设备分布" : "Active Devices"
            devicesHTML = """
            <div style="\(dividerTop)">
              <div style="font-size:11.5px;font-weight:600;color:#64748b;margin-bottom:6px;">\(esc(devTitle))</div>
              <table role="presentation" width="100%" cellspacing="0" cellpadding="0">
                \(devRows)
              </table>
            </div>
            """
        }

        let metaHTML: String = (statsRowHTML.isEmpty && devicesHTML.isEmpty) ? "" : """
        <div style="margin-top:16px;background:#f8fafc;border:1px solid #e2e8f0;border-radius:10px;padding:13px 14px;">
          \(statsRowHTML)
          \(devicesHTML)
        </div>
        """

        // Compact pure-HTML bar trend chart (up to 7/15/30 bars)
        let useAwayMetric = snapshot.totalAwaySeconds > 0
        let maxAway = max(60.0, snapshot.dailyStats.map(\.awaySeconds).max() ?? 60.0)
        let maxEvents = max(1, snapshot.dailyStats.map { $0.unlocks + $0.locks }.max() ?? 1)
        let dayCount = snapshot.dailyStats.count
        var barCells = ""
        for (idx, day) in snapshot.dailyStats.enumerated() {
            let frac = useAwayMetric
                ? min(1.0, day.awaySeconds / maxAway)
                : min(1.0, Double(day.unlocks + day.locks) / Double(maxEvents))
            let barHeight = max(frac > 0 ? 5 : 2, Int((frac * 54.0).rounded()))
            let barColor = day.alerts > 0 ? "#f97316" : "#3b82f6"
            let dayStr = formatterQueue.sync { shortDateFormatter.string(from: day.dayStart) }
            let showTick: Bool = {
                if dayCount <= 7 { return true }
                if dayCount <= 15 { return idx == 0 || idx == dayCount - 1 || idx % 3 == 0 }
                return idx == 0 || idx == dayCount - 1 || idx == dayCount / 3 || idx == (dayCount * 2) / 3
            }()
            let valLabel: String = {
                guard dayCount <= 7 else { return "" }
                if useAwayMetric {
                    if day.awaySeconds <= 0 { return "0" }
                    let hrs = day.awaySeconds / 3600.0
                    return hrs >= 1 ? String(format: "%.1fh", hrs) : "\(max(1, Int((day.awaySeconds / 60).rounded())))m"
                }
                return "\(day.unlocks + day.locks)"
            }()
            barCells += """
            <td style="vertical-align:bottom;text-align:center;padding:0 \(dayCount <= 15 ? 3 : 1)px;">
              \(valLabel.isEmpty ? "" : "<div style=\"font-size:10px;color:#64748b;margin-bottom:3px;\">\(esc(valLabel))</div>")
              <div style="height:56px;background:#f1f5f9;border-radius:4px;position:relative;overflow:hidden;">
                <table role="presentation" width="100%" height="56" cellspacing="0" cellpadding="0">
                  <tr><td style="height:\(56 - barHeight)px;font-size:1px;line-height:1px;">&nbsp;</td></tr>
                  <tr><td style="height:\(barHeight)px;background:\(barColor);border-radius:4px;font-size:1px;line-height:1px;">&nbsp;</td></tr>
                </table>
              </div>
              <div style="font-size:9.5px;color:#64748b;margin-top:4px;white-space:nowrap;">\(showTick ? esc(dayStr) : "&nbsp;")</div>
            </td>
            """
        }

        let trendTitle = chinese ? "近 \(snapshot.periodDays) 天趋势" : "Last \(snapshot.periodDays) Days Trend"
        let trendSub = useAwayMetric
            ? (chinese ? "每日离座时长" : "Daily time away")
            : (chinese ? "每日锁屏与解锁" : "Daily events")
        let trendHTML = """
        <div style="margin-top:16px;background:#ffffff;border:1px solid #e2e8f0;border-radius:10px;padding:13px 14px;">
          <table role="presentation" width="100%" cellspacing="0" cellpadding="0" style="margin-bottom:10px;">
            <tr>
              <td style="font-size:13px;font-weight:600;color:#0f172a;">\(esc(trendTitle))</td>
              <td align="right" style="font-size:11px;color:#64748b;">\(esc(trendSub))</td>
            </tr>
          </table>
          <table role="presentation" width="100%" cellspacing="0" cellpadding="0" style="table-layout:fixed;">
            <tr>\(barCells)</tr>
          </table>
        </div>
        """

        // Structured AI insights block (no concrete AI model name displayed)
        var aiHTML = ""
        if let rawAI = snapshot.aiSummary?.trimmingCharacters(in: .whitespacesAndNewlines), !rawAI.isEmpty {
            let sections = AIInsightParser.parse(rawAI)
            let aiHeaderTitle = chinese ? "AI 智能分析" : "AI Insights"
            var sectionCards = ""
            for sec in sections {
                let color: String = {
                    switch sec.kind {
                    case .overview: return "#2563eb"
                    case .security: return "#16a34a"
                    case .tuning: return "#7c3aed"
                    case .general: return "#2563eb"
                    }
                }()
                var bodyParts = ""
                for p in sec.paragraphs {
                    bodyParts += "<div style=\"font-size:13px;color:#334155;line-height:1.65;margin-top:4px;\">\(EmailHTMLRenderer.renderInlineMarkdown(p))</div>"
                }
                if !sec.bullets.isEmpty {
                    var liHTML = ""
                    for b in sec.bullets {
                        liHTML += """
                        <tr>
                          <td style="width:14px;vertical-align:top;padding:3px 0;color:\(color);font-size:13px;line-height:1.55;">•</td>
                          <td style="vertical-align:top;padding:3px 0;font-size:13px;color:#334155;line-height:1.6;">\(EmailHTMLRenderer.renderInlineMarkdown(b))</td>
                        </tr>
                        """
                    }
                    bodyParts += "<table role=\"presentation\" width=\"100%\" cellspacing=\"0\" cellpadding=\"0\" style=\"margin-top:4px;\">\(liHTML)</table>"
                }
                let titleBlock = sec.title.isEmpty ? "" : "<div style=\"font-size:13px;font-weight:700;color:#0f172a;margin-bottom:4px;\">\(esc(sec.title))</div>"
                sectionCards += """
                <div style="background:#f8fafc;border:1px solid #e2e8f0;border-left:3px solid \(color);border-radius:8px;padding:11px 13px;margin-top:10px;">
                  \(titleBlock)
                  \(bodyParts)
                </div>
                """
            }

            aiHTML = """
            <div style="margin-top:16px;background:#ffffff;border:1px solid #dbeafe;border-radius:10px;padding:14px;">
              <div style="font-size:13.5px;font-weight:700;color:#1e3a8a;">✦ \(esc(aiHeaderTitle))</div>
              \(sectionCards)
            </div>
            """
        }

        let genTimeStr = formatterQueue.sync { footerTimestampFormatter.string(from: snapshot.generatedAt) }
        let footerText = chinese
            ? "BLEUnlock · \(hostName) · \(genTimeStr)"
            : "BLEUnlock · \(hostName) · \(genTimeStr)"

        return """
        <!DOCTYPE html>
        <html>
        <head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"></head>
        <body style="margin:0;padding:24px 12px;background:#f1f5f9;font-family:-apple-system,BlinkMacSystemFont,'SF Pro Text','PingFang SC','Helvetica Neue',Arial,sans-serif;color:#0f172a;">
          <table role="presentation" width="100%" cellspacing="0" cellpadding="0" style="max-width:600px;margin:0 auto;background:#ffffff;border-radius:16px;overflow:hidden;border:1px solid #e2e8f0;box-shadow:0 6px 24px rgba(15,23,42,0.07);">
            <tr>
              <td style="padding:22px 24px;background:linear-gradient(135deg,#1e293b 0%,#1d4ed8 100%);color:#ffffff;">
                <div style="font-size:11px;font-weight:600;letter-spacing:0.6px;text-transform:uppercase;color:#bfdbfe;margin-bottom:6px;">BLEUnlock</div>
                <div style="font-size:20px;font-weight:700;line-height:1.3;">\(esc(headingTitle))</div>
                <div style="font-size:12.5px;color:#e0f2fe;margin-top:6px;">\(esc(periodBadge)) · \(esc(hostName))</div>
              </td>
            </tr>
            <tr>
              <td style="padding:18px 20px 18px 20px;">
                <table role="presentation" width="100%" cellspacing="0" cellpadding="0" style="margin:-6px;">
                  <tr>\(kpi1)\(kpi2)</tr>
                  <tr>\(kpi3)\(kpi4)</tr>
                </table>
                \(metaHTML)
                \(trendHTML)
                \(aiHTML)
                <div style="margin-top:18px;padding-top:12px;border-top:1px solid #e2e8f0;font-size:11.5px;color:#94a3b8;text-align:center;">
                  \(esc(footerText))
                </div>
              </td>
            </tr>
          </table>
        </body>
        </html>
        """
    }

    /// Structured, privacy-safe summary fed to the AI model (no credentials, MACs, or file paths).
    static func buildAIInputPrompt(snapshot: WeeklyReportSnapshot, chinese: Bool) -> String {
        let range = formatPeriodRange(snapshot)
        let dayLines: [String] = snapshot.dailyStats.map { day in
            let dayStr = formatterQueue.sync { shortDateFormatter.string(from: day.dayStart) }
            let awayMin = Int((day.awaySeconds / 60.0).rounded())
            return "  - \(dayStr): unlocks=\(day.unlocks), locks=\(day.locks), departures=\(day.awayCount), away_minutes=\(awayMin), alerts=\(day.alerts)"
        }
        var ctxLines: [String] = []
        if let ctx = snapshot.configContext {
            ctxLines.append("Current proximity settings: unlockRSSI=\(ctx.unlockRSSI) dBm, lockRSSI=\(ctx.lockRSSI) dBm, lockDelay=\(ctx.lockDelay)s, passiveMode=\(ctx.passiveMode), unlockMode=\(ctx.unlockMode)")
        }
        if snapshot.periodDays > 7 {
            ctxLines.append("Note: Local Return Brief away-session archive retains the most recent 7 days; activity unlock/lock/alert events cover up to \(snapshot.periodDays) days.")
        }
        let topDevText = snapshot.topDevices.isEmpty
            ? "none"
            : snapshot.topDevices.map { "\($0.name): \($0.count)" }.joined(separator: ", ")

        let langRule = chinese
            ? """
              请使用简洁、自然的简体中文输出，不要使用 Markdown 一级标题或客套话，控制在 220–320 字以内。
              严格按以下 3 个编号小节输出，每个小节下面必须拆成 2–3 条以 "- " 开头的独立要点（禁止把多句话挤成一整段），每条用「**关键词**：内容」格式，时长请用小时/分钟表示：
              1) 周期概览与使用规律
              2) 安全与自动化健康度
              3) 阈值与体验优化建议
              """
            : """
              Respond concisely in English (under 180 words), without H1 headings or filler.
              Use exactly these 3 numbered sections, and under each section write 2–3 separate bullet items starting with "- " (never combine multiple sentences into one dense paragraph), using "**Topic**: insight" format:
              1) Overview & Usage Pattern
              2) Security & Automation Health
              3) Tuning Suggestions
              """

        let totalAwayHuman = formatDuration(snapshot.totalAwaySeconds, chinese: chinese)
        let avgAwayHuman = formatDuration(snapshot.averageAwaySeconds, chinese: chinese)
        let longestAwayHuman = formatDuration(snapshot.longestAwaySeconds, chinese: chinese)

        return """
        Analyze this \(snapshot.periodDays)-day BLEUnlock macOS proximity lock/unlock usage summary:
        Period: \(range) (\(snapshot.periodDays) days)
        Totals:
        - Auto unlocks: \(snapshot.totalUnlocks)
        - Auto locks: \(snapshot.totalAutoLocks) (away=\(snapshot.totalAwayLocks), signal_lost=\(snapshot.totalLostLocks)), manual_locks=\(snapshot.totalManualLocks)
        - Canceled lock countdowns: \(snapshot.totalCanceledLocks) (cancel_rate=\(snapshot.cancelRatePercent)%)
        - Security alerts: intruder=\(snapshot.totalIntruderAlerts), power_unplugged=\(snapshot.totalPowerUnplugAlerts), unconfirmed_locks=\(snapshot.totalUnconfirmedLocks)
        - Custom scripts: succeeded=\(snapshot.totalScriptsOK), failed=\(snapshot.totalScriptsFailed)
        - Away sessions: count=\(snapshot.awaySessionsCount), total=\(totalAwayHuman), avg=\(avgAwayHuman), longest=\(longestAwayHuman), overnight=\(snapshot.overnightSessionsCount), avg_lock_delay_sec=\(snapshot.averageLockDelaySeconds.map(String.init) ?? "n/a")
        - Top devices: \(topDevText)
        \(ctxLines.joined(separator: "\n"))
        Daily breakdown:
        \(dayLines.joined(separator: "\n"))

        \(langRule)
        """
    }
}

// MARK: - Weekly Report Scheduler

enum WeeklyReportScheduler {
    private static let keyFormatterQueue = DispatchQueue(label: "com.bleunlock.weeklyreport.sched")
    private static let keyFormatter: DateFormatter = {
        let df = DateFormatter()
        df.locale = Locale(identifier: "en_US_POSIX")
        df.dateFormat = "yyyy-MM-dd"
        return df
    }()

    /// Returns the most recent scheduled trigger date at or before `now` (within 7 days).
    static func mostRecentScheduledDate(
        weekday: Int,
        hour: Int,
        minute: Int,
        atOrBefore now: Date,
        calendar: Calendar = .current
    ) -> Date? {
        let targetWeekday = min(7, max(1, weekday))
        let targetHour = min(23, max(0, hour))
        let targetMinute = minute >= 30 ? 30 : 0

        let currentWeekday = calendar.component(.weekday, from: now)
        var daysBack = (currentWeekday - targetWeekday + 7) % 7
        guard let candidateDay = calendar.date(byAdding: .day, value: -daysBack, to: calendar.startOfDay(for: now)) else {
            return nil
        }
        var comps = calendar.dateComponents([.year, .month, .day], from: candidateDay)
        comps.hour = targetHour
        comps.minute = targetMinute
        comps.second = 0
        guard let candidate = calendar.date(from: comps) else { return nil }
        if candidate <= now {
            return candidate
        }
        daysBack = 7
        return calendar.date(byAdding: .day, value: -daysBack, to: candidate)
    }

    /// Returns the next scheduled trigger date strictly after `now`.
    static func nextScheduledDate(
        config: WeeklyReportConfig,
        after now: Date = Date(),
        calendar: Calendar = .current
    ) -> Date? {
        guard let recent = mostRecentScheduledDate(
            weekday: config.weekday,
            hour: config.hour,
            minute: config.minute,
            atOrBefore: now,
            calendar: calendar
        ) else {
            return nil
        }
        return calendar.date(byAdding: .day, value: 7, to: recent)
    }

    /// Returns a unique period key if a scheduled weekly report is currently due
    /// (allowing up to 48 hours of sleep/offline catch-up) and has not yet been sent.
    static func duePeriodKey(
        config: WeeklyReportConfig,
        now: Date = Date(),
        calendar: Calendar = .current,
        catchUpWindow: TimeInterval = 48 * 3600
    ) -> String? {
        guard config.enabled else { return nil }
        guard let trigger = mostRecentScheduledDate(
            weekday: config.weekday,
            hour: config.hour,
            minute: config.minute,
            atOrBefore: now,
            calendar: calendar
        ) else {
            return nil
        }
        let elapsed = now.timeIntervalSince(trigger)
        guard elapsed >= 0, elapsed <= catchUpWindow else { return nil }

        let datePart = keyFormatterQueue.sync { keyFormatter.string(from: trigger) }
        let periodKey = "\(datePart)-\(config.formattedTime)"
        if config.lastSentPeriodKey == periodKey {
            return nil
        }
        if let lastSent = config.lastSentAt, lastSent >= trigger {
            return nil
        }
        return periodKey
    }
}

// MARK: - Universal OpenAI / Claude AI Analysis Client

enum AIAnalysisError: LocalizedError {
    case invalidConfig(String)
    case serverStatus(Int, String?)
    case network(String)
    case emptyResponse

    var errorDescription: String? {
        switch self {
        case .invalidConfig(let msg):
            return msg
        case .serverStatus(let code, let msg):
            if let msg = msg, !msg.isEmpty {
                return "HTTP \(code): \(msg)"
            }
            return "HTTP \(code)"
        case .network(let msg):
            return msg
        case .emptyResponse:
            return "AI API returned an empty response."
        }
    }
}

enum AIAnalysisClient {
    private static let strictDelegate = WebDAVSessionDelegate(allowInsecureSSL: false)
    private static let insecureDelegate = WebDAVSessionDelegate(allowInsecureSSL: true)

    private static let strictSession: URLSession = {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = 45
        cfg.timeoutIntervalForResource = 60
        return URLSession(configuration: cfg, delegate: strictDelegate, delegateQueue: nil)
    }()

    private static let insecureSession: URLSession = {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = 45
        cfg.timeoutIntervalForResource = 60
        return URLSession(configuration: cfg, delegate: insecureDelegate, delegateQueue: nil)
    }()

    static func isLocalHost(_ host: String) -> Bool {
        let h = host.lowercased()
        return h == "localhost" || h == "127.0.0.1" || h == "::1" || h.hasSuffix(".local")
    }

    /// Normalizes a user-supplied base URL or full endpoint URL for OpenAI or Claude formats.
    static func resolvedEndpointURL(format: AIProviderFormat, raw: String) -> URL? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              let url = URL(string: trimmed),
              let scheme = url.scheme?.lowercased(),
              scheme == "https" || scheme == "http",
              let host = url.host, !host.isEmpty else {
            return nil
        }

        let cleanPath = url.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let lowerPath = cleanPath.lowercased()

        switch format {
        case .openAI:
            if lowerPath.hasSuffix("chat/completions") || lowerPath.hasSuffix("completions") || lowerPath.hasSuffix("responses") {
                return url
            }
            if cleanPath.isEmpty {
                return url.appendingPathComponent("v1").appendingPathComponent("chat").appendingPathComponent("completions")
            }
            return url.appendingPathComponent("chat").appendingPathComponent("completions")

        case .claude:
            if lowerPath.hasSuffix("messages") {
                return url
            }
            if cleanPath.isEmpty {
                return url.appendingPathComponent("v1").appendingPathComponent("messages")
            }
            return url.appendingPathComponent("messages")
        }
    }

    static func buildRequest(
        config: AIAnalysisConfig,
        systemPrompt: String,
        userPrompt: String,
        maxTokens: Int = 700
    ) -> Result<URLRequest, AIAnalysisError> {
        let rawEndpoint = config.endpointURL.trimmingCharacters(in: .whitespacesAndNewlines)
        let effectiveRaw = rawEndpoint.isEmpty ? config.format.defaultEndpointURL : rawEndpoint
        guard let url = resolvedEndpointURL(format: config.format, raw: effectiveRaw) else {
            return .failure(.invalidConfig("Invalid AI API URL (must start with http:// or https://)."))
        }

        let model = config.model.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !model.isEmpty else {
            return .failure(.invalidConfig("Please specify an AI model name (e.g. gpt-4o-mini or claude-sonnet-4-5)."))
        }

        let apiKey = config.apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        if apiKey.isEmpty, let host = url.host, !isLocalHost(host) {
            return .failure(.invalidConfig("API Key is required for remote AI endpoints."))
        }

        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.timeoutInterval = 45
        req.setValue("application/json; charset=utf-8", forHTTPHeaderField: "Content-Type")
        req.setValue("BLEUnlock", forHTTPHeaderField: "User-Agent")

        let payloadDict: [String: Any]
        switch config.format {
        case .openAI:
            if !apiKey.isEmpty {
                let auth = apiKey.lowercased().hasPrefix("bearer ") ? apiKey : "Bearer \(apiKey)"
                req.setValue(auth, forHTTPHeaderField: "Authorization")
            }
            payloadDict = [
                "model": model,
                "temperature": 0.4,
                "max_tokens": maxTokens,
                "messages": [
                    ["role": "system", "content": systemPrompt],
                    ["role": "user", "content": userPrompt]
                ]
            ]

        case .claude:
            if !apiKey.isEmpty {
                req.setValue(apiKey, forHTTPHeaderField: "x-api-key")
            }
            req.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
            payloadDict = [
                "model": model,
                "max_tokens": maxTokens,
                "system": systemPrompt,
                "messages": [
                    ["role": "user", "content": userPrompt]
                ]
            ]
        }

        guard let bodyData = try? JSONSerialization.data(withJSONObject: payloadDict, options: []) else {
            return .failure(.invalidConfig("Failed to serialize AI request JSON."))
        }
        req.httpBody = bodyData
        return .success(req)
    }

    static func extractErrorMessage(from data: Data?) -> String? {
        guard let data, !data.isEmpty else { return nil }
        if let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            if let errObj = json["error"] as? [String: Any], let msg = errObj["message"] as? String, !msg.isEmpty {
                return msg
            }
            if let errStr = json["error"] as? String, !errStr.isEmpty {
                return errStr
            }
            if let msg = json["message"] as? String, !msg.isEmpty {
                return msg
            }
        }
        return String(data: data.prefix(200), encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func extractAssistantText(format: AIProviderFormat, data: Data) -> String? {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return nil
        }

        switch format {
        case .openAI:
            if let choices = json["choices"] as? [[String: Any]], let first = choices.first {
                if let message = first["message"] as? [String: Any] {
                    if let content = message["content"] as? String {
                        let trimmed = content.trimmingCharacters(in: .whitespacesAndNewlines)
                        if !trimmed.isEmpty { return trimmed }
                    }
                    if let parts = message["content"] as? [[String: Any]] {
                        let joined = parts.compactMap { part -> String? in
                            guard (part["type"] as? String) == "text" || part["type"] == nil else { return nil }
                            return part["text"] as? String
                        }.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
                        if !joined.isEmpty { return joined }
                    }
                }
                if let text = first["text"] as? String {
                    let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !trimmed.isEmpty { return trimmed }
                }
            }
            // Fallback for OpenAI Responses API style
            if let outputText = json["output_text"] as? String {
                let trimmed = outputText.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty { return trimmed }
            }
            return nil

        case .claude:
            if let blocks = json["content"] as? [[String: Any]] {
                let texts = blocks.compactMap { block -> String? in
                    guard (block["type"] as? String) == "text" else { return nil }
                    return block["text"] as? String
                }
                let joined = texts.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
                if !joined.isEmpty { return joined }
            }
            if let completion = json["completion"] as? String {
                let trimmed = completion.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty { return trimmed }
            }
            return nil
        }
    }

    static func analyze(
        snapshot: WeeklyReportSnapshot,
        config: AIAnalysisConfig,
        chinese: Bool = WeeklyReportBuilder.isPreferredChinese(),
        completion: @escaping (Result<String, AIAnalysisError>) -> Void
    ) {
        var systemPrompt = chinese
            ? "你是 BLEUnlock（macOS 蓝牙无感锁屏与解锁工具）的个人安全与效率分析助手。请基于脱敏后的周度统计数据给出客观、实用、精炼的分析与参数调优建议。"
            : "You are a concise security and ergonomics analyst for BLEUnlock, a macOS Bluetooth proximity lock/unlock utility. Provide clear, practical weekly insights and threshold advice based solely on the anonymized metrics provided."
        let extra = config.customPrompt.trimmingCharacters(in: .whitespacesAndNewlines)
        if !extra.isEmpty {
            systemPrompt += "\n\nAdditional user preference: \(extra)"
        }
        let userPrompt = WeeklyReportBuilder.buildAIInputPrompt(snapshot: snapshot, chinese: chinese)
        execute(config: config, systemPrompt: systemPrompt, userPrompt: userPrompt, maxTokens: 700, completion: completion)
    }

    static func testConnection(
        config: AIAnalysisConfig,
        completion: @escaping (Result<String, AIAnalysisError>) -> Void
    ) {
        execute(
            config: config,
            systemPrompt: "You are a connectivity probe.",
            userPrompt: "Reply with OK.",
            maxTokens: 24,
            completion: completion
        )
    }

    private static func execute(
        config: AIAnalysisConfig,
        systemPrompt: String,
        userPrompt: String,
        maxTokens: Int,
        completion: @escaping (Result<String, AIAnalysisError>) -> Void
    ) {
        let req: URLRequest
        switch buildRequest(config: config, systemPrompt: systemPrompt, userPrompt: userPrompt, maxTokens: maxTokens) {
        case .success(let built):
            req = built
        case .failure(let err):
            DispatchQueue.main.async { completion(.failure(err)) }
            return
        }

        let session = config.allowInsecureSSL ? insecureSession : strictSession
        session.dataTask(with: req) { data, response, error in
            if let error = error {
                let msg = WebDAVClient.describeNetworkError(error, allowInsecureSSL: config.allowInsecureSSL)
                DispatchQueue.main.async { completion(.failure(.network(msg))) }
                return
            }
            guard let http = response as? HTTPURLResponse else {
                DispatchQueue.main.async { completion(.failure(.network("Invalid server response."))) }
                return
            }
            let code = http.statusCode
            guard (200...299).contains(code) else {
                let msg = extractErrorMessage(from: data)
                DispatchQueue.main.async { completion(.failure(.serverStatus(code, msg))) }
                return
            }
            guard let data, let text = extractAssistantText(format: config.format, data: data) else {
                DispatchQueue.main.async { completion(.failure(.emptyResponse)) }
                return
            }
            DispatchQueue.main.async { completion(.success(text)) }
        }.resume()
    }
}

// MARK: - AI Insight Structured Section Parser

struct AIInsightSection: Equatable, Identifiable {
    enum Kind: Equatable {
        case overview
        case security
        case tuning
        case general
    }

    let id: Int
    let title: String
    let paragraphs: [String]
    let bullets: [String]
    let kind: Kind
}

enum AIInsightParser {
    static func parse(_ raw: String) -> [AIInsightSection] {
        let normalized = raw
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !normalized.isEmpty else { return [] }

        let lines = normalized.components(separatedBy: "\n")
        var rawSections: [(title: String, lines: [String])] = []
        var currentTitle: String? = nil
        var currentBody: [String] = []

        func flush() {
            let trimmedBody = currentBody
                .map { $0.trimmingCharacters(in: .whitespaces) }
                .filter { !$0.isEmpty }
            if let title = currentTitle {
                rawSections.append((title: title, lines: trimmedBody))
            } else if !trimmedBody.isEmpty {
                rawSections.append((title: "", lines: trimmedBody))
            }
            currentTitle = nil
            currentBody = []
        }

        for rawLine in lines {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if line.isEmpty { continue }

            if let heading = matchHeading(line) {
                if currentTitle != nil || !currentBody.isEmpty {
                    flush()
                }
                currentTitle = heading.title
                if let remainder = heading.remainder, !remainder.isEmpty {
                    currentBody.append(remainder)
                }
            } else {
                currentBody.append(line)
            }
        }
        flush()

        return rawSections.enumerated().map { idx, sec in
            var bullets: [String] = []
            var paragraphs: [String] = []
            for line in sec.lines {
                if let bullet = stripBulletPrefix(line) {
                    bullets.append(bullet)
                } else {
                    paragraphs.append(line)
                }
            }
            // If the model returned a dense multi-sentence paragraph without bullet markers,
            // split cleanly on sentence boundaries so each insight gets its own scannable row.
            if bullets.isEmpty && !paragraphs.isEmpty {
                let splitPoints = paragraphs.flatMap { splitIntoSentences($0) }
                if splitPoints.count >= 2 {
                    bullets = splitPoints
                    paragraphs = []
                }
            }
            return AIInsightSection(
                id: idx,
                title: sec.title,
                paragraphs: paragraphs,
                bullets: bullets,
                kind: inferKind(title: sec.title, index: idx)
            )
        }
    }

    /// Splits a dense Chinese/English paragraph into individual sentences without breaking decimals.
    static func splitIntoSentences(_ text: String) -> [String] {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }

        var results: [String] = []
        var current = ""
        let chars = Array(trimmed)
        var i = 0
        while i < chars.count {
            let ch = chars[i]
            current.append(ch)

            var isBoundary = false
            if ch == "。" || ch == "！" || ch == "？" {
                isBoundary = true
            } else if ch == "." || ch == "!" || ch == "?" {
                let prevIsDigit = i > 0 && chars[i - 1].isNumber
                let nextIsDigit = i + 1 < chars.count && chars[i + 1].isNumber
                let nextIsSpaceOrEnd = (i + 1 == chars.count) || chars[i + 1] == " "
                if !(prevIsDigit && nextIsDigit) && nextIsSpaceOrEnd {
                    isBoundary = true
                }
            }

            if isBoundary {
                let candidate = current.trimmingCharacters(in: .whitespacesAndNewlines)
                if !candidate.isEmpty {
                    results.append(candidate)
                }
                current = ""
            }
            i += 1
        }
        let tail = current.trimmingCharacters(in: .whitespacesAndNewlines)
        if !tail.isEmpty {
            results.append(tail)
        }
        return results
    }

    private static func matchHeading(_ line: String) -> (title: String, remainder: String?)? {
        // Match Markdown headings: #, ##, ### ...
        if line.hasPrefix("#") {
            let stripped = line.drop(while: { $0 == "#" }).trimmingCharacters(in: .whitespaces)
            let cleaned = stripWrappingEmphasis(stripped)
            if !cleaned.isEmpty { return (cleaned, nil) }
        }

        // Match numbered headings: "1) Title", "1. Title", "1、Title", "**1) Title**"
        let unwrapped = stripWrappingEmphasis(line)
        if let first = unwrapped.first, first.isNumber {
            let afterDigits = unwrapped.drop(while: { $0.isNumber })
            if let sep = afterDigits.first, sep == ")" || sep == "." || sep == "、" || sep == "）" {
                let rest = afterDigits.dropFirst().trimmingCharacters(in: .whitespaces)
                if !rest.isEmpty {
                    // Split inline "Title：body" or "Title: body" if long
                    if let (t, rem) = splitTitleAndBody(rest) {
                        return (stripWrappingEmphasis(t), rem)
                    }
                    let cleanTitle = stripWrappingEmphasis(rest)
                    if cleanTitle.count <= 40 {
                        return (cleanTitle, nil)
                    }
                }
            }
        }

        // Match standalone bold heading line: "**Section Title**"
        if line.hasPrefix("**") && line.hasSuffix("**") && line.count > 4 {
            let inner = String(line.dropFirst(2).dropLast(2)).trimmingCharacters(in: .whitespaces)
            if !inner.contains("**") && inner.count <= 40 {
                return (inner.trimmingCharacters(in: CharacterSet(charactersIn: ":：")), nil)
            }
        }

        return nil
    }

    private static func splitTitleAndBody(_ text: String) -> (String, String)? {
        for sep in ["：", ": "] {
            if let range = text.range(of: sep) {
                let left = String(text[..<range.lowerBound]).trimmingCharacters(in: .whitespaces)
                let right = String(text[range.upperBound...]).trimmingCharacters(in: .whitespaces)
                let cleanLeft = stripWrappingEmphasis(left)
                if !cleanLeft.isEmpty && cleanLeft.count <= 32 && !right.isEmpty {
                    return (cleanLeft, right)
                }
            }
        }
        return nil
    }

    private static func stripWrappingEmphasis(_ s: String) -> String {
        var res = s.trimmingCharacters(in: .whitespaces)
        if res.hasPrefix("**") && res.hasSuffix("**") && res.count > 4 {
            res = String(res.dropFirst(2).dropLast(2)).trimmingCharacters(in: .whitespaces)
        }
        return res.trimmingCharacters(in: CharacterSet(charactersIn: ":："))
    }

    private static func stripBulletPrefix(_ line: String) -> String? {
        for prefix in ["- ", "• ", "* ", "· "] {
            if line.hasPrefix(prefix) {
                return String(line.dropFirst(prefix.count)).trimmingCharacters(in: .whitespaces)
            }
        }
        return nil
    }

    private static func inferKind(title: String, index: Int) -> AIInsightSection.Kind {
        let lower = title.lowercased()
        if lower.contains("安全") || lower.contains("健康") || lower.contains("告警") ||
           lower.contains("security") || lower.contains("health") || lower.contains("alert") {
            return .security
        }
        if lower.contains("阈值") || lower.contains("建议") || lower.contains("优化") ||
           lower.contains("调优") || lower.contains("tuning") || lower.contains("suggest") || lower.contains("advice") {
            return .tuning
        }
        if lower.contains("概览") || lower.contains("规律") || lower.contains("总结") ||
           lower.contains("overview") || lower.contains("pattern") || lower.contains("highlight") {
            return .overview
        }
        switch index {
        case 0: return .overview
        case 1: return .security
        case 2: return .tuning
        default: return .general
        }
    }
}
