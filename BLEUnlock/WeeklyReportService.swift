import Cocoa

extension AppDelegate {
    func weeklyReportConfig() -> WeeklyReportConfig {
        if let cached = weeklyReportConfigCache { return cached }
        if let data = prefs.data(forKey: weeklyReportConfigKey),
           let decoded = try? JSONDecoder().decode(WeeklyReportConfig.self, from: data) {
            weeklyReportConfigCache = decoded
            return decoded
        }
        let def = WeeklyReportConfig.defaultConfig
        weeklyReportConfigCache = def
        return def
    }

    func saveWeeklyReportConfig(_ config: WeeklyReportConfig) {
        weeklyReportConfigCache = config
        if let data = try? JSONEncoder().encode(config) {
            prefs.set(data, forKey: weeklyReportConfigKey)
        }
        rescheduleWeeklyReportTimer()
        scheduleWebDAVAutoBackupIfNeeded()
        notifyModernUI()
    }

    func weeklyReportHistory() -> [WeeklyReportSnapshot] {
        if let cached = weeklyReportHistoryCache { return cached }
        if let data = prefs.data(forKey: weeklyReportHistoryKey),
           let decoded = try? JSONDecoder().decode([WeeklyReportSnapshot].self, from: data) {
            weeklyReportHistoryCache = decoded
            return decoded
        }
        weeklyReportHistoryCache = []
        return []
    }

    func saveWeeklyReportSnapshot(_ snapshot: WeeklyReportSnapshot) {
        var list = weeklyReportHistory()
        if let idx = list.firstIndex(where: { $0.id == snapshot.id }) {
            list[idx] = snapshot
        } else {
            list.insert(snapshot, at: 0)
        }
        if list.count > 12 {
            list = Array(list.prefix(12))
        }
        weeklyReportHistoryCache = list
        if let data = try? JSONEncoder().encode(list) {
            prefs.set(data, forKey: weeklyReportHistoryKey)
        }
        notifyModernUI()
    }

    func clearWeeklyReportHistory() {
        weeklyReportHistoryCache = []
        prefs.removeObject(forKey: weeklyReportHistoryKey)
        notifyModernUI()
    }

    func buildCurrentWeeklyReportSnapshot(periodDays: Int? = nil, now: Date = Date()) -> WeeklyReportSnapshot {
        let days = WeeklyReportRange(rawValue: periodDays ?? weeklyReportConfig().reportDays)?.rawValue ?? 7
        let modeName: String
        switch currentProximityUnlockMode() {
        case .adaptive: modeName = "adaptive"
        case .password: modeName = "password"
        case .appleWatch: modeName = "apple_watch"
        case .wakeOnly: modeName = "wake_only"
        }
        let ctx = WeeklyReportConfigContext(
            unlockRSSI: ble.unlockRSSI,
            lockRSSI: ble.lockRSSI,
            lockDelay: Int(ble.proximityTimeout),
            passiveMode: prefs.bool(forKey: "passiveMode"),
            unlockMode: modeName
        )
        return WeeklyReportBuilder.build(
            events: activityHistory,
            briefs: returnBriefs.history,
            scriptHistory: scriptExecutionHistory,
            configContext: ctx,
            periodDays: days,
            now: now
        )
    }

    func generateWeeklyReport(
        includeAI: Bool,
        periodDays: Int? = nil,
        saveToHistory: Bool = true,
        completion: @escaping (WeeklyReportSnapshot, String?) -> Void
    ) {
        let snapshot = buildCurrentWeeklyReportSnapshot(periodDays: periodDays)
        let cfg = weeklyReportConfig()
        guard includeAI, cfg.ai.enabled else {
            if saveToHistory { saveWeeklyReportSnapshot(snapshot) }
            DispatchQueue.main.async { completion(snapshot, nil) }
            return
        }

        AIAnalysisClient.analyze(snapshot: snapshot, config: cfg.ai) { [weak self] result in
            var enriched = snapshot
            var aiErrorMessage: String? = nil
            switch result {
            case .success(let summary):
                enriched.aiSummary = summary
                enriched.aiModelUsed = cfg.ai.model.trimmingCharacters(in: .whitespacesAndNewlines)
                AppLogger.shared.log(.system, "周汇报 AI 分析完成（model=\(enriched.aiModelUsed ?? "-")）")
            case .failure(let err):
                aiErrorMessage = err.localizedDescription
                AppLogger.shared.log(.system, "周汇报 AI 分析失败：\(err.localizedDescription)")
            }
            if saveToHistory {
                self?.saveWeeklyReportSnapshot(enriched)
            }
            completion(enriched, aiErrorMessage)
        }
    }

    func analyzeExistingWeeklyReport(
        _ snapshot: WeeklyReportSnapshot,
        completion: @escaping (Result<WeeklyReportSnapshot, AIAnalysisError>) -> Void
    ) {
        let cfg = weeklyReportConfig()
        AIAnalysisClient.analyze(snapshot: snapshot, config: cfg.ai) { [weak self] result in
            switch result {
            case .success(let summary):
                var updated = snapshot
                updated.aiSummary = summary
                updated.aiModelUsed = cfg.ai.model.trimmingCharacters(in: .whitespacesAndNewlines)
                self?.saveWeeklyReportSnapshot(updated)
                AppLogger.shared.log(.system, "周汇报 AI 分析完成（model=\(updated.aiModelUsed ?? "-")）")
                completion(.success(updated))
            case .failure(let err):
                AppLogger.shared.log(.system, "周汇报 AI 分析失败：\(err.localizedDescription)")
                completion(.failure(err))
            }
        }
    }

    func testAIAnalysisConfig(
        _ config: AIAnalysisConfig,
        completion: @escaping (Result<String, AIAnalysisError>) -> Void
    ) {
        AIAnalysisClient.testConnection(config: config, completion: completion)
    }

    func sendWeeklyReport(
        snapshot: WeeklyReportSnapshot,
        channelIDs: [UUID]? = nil,
        markScheduledPeriodKey: String? = nil,
        completion: ((Result<Int, EventNotificationError>) -> Void)? = nil
    ) {
        let cfg = weeklyReportConfig()
        let allEnabled = eventNotificationChannels().filter(\.enabled)
        let selected = channelIDs ?? cfg.selectedChannelIDs
        let targets: [EventNotificationChannel]
        if selected.isEmpty {
            targets = allEnabled
        } else {
            let selectedSet = Set(selected)
            targets = allEnabled.filter { selectedSet.contains($0.id) }
        }

        guard !targets.isEmpty else {
            let err = EventNotificationError.invalidConfig(t("ui_weekly_no_channels_err"))
            DispatchQueue.main.async { completion?(.failure(err)) }
            return
        }

        let hostName = Host.current().localizedName ?? ProcessInfo.processInfo.hostName
        let range = WeeklyReportBuilder.formatPeriodRange(snapshot)
        let title = "BLEUnlock · \(t("ui_notif_ev_weekly_report")) (\(range))"
        let body = WeeklyReportBuilder.formatNotificationBody(snapshot: snapshot, hostName: hostName)
        let htmlBody = WeeklyReportBuilder.formatNotificationHTML(snapshot: snapshot, hostName: hostName)
        let payload = EventNotificationPayload(
            event: "weekly_report",
            title: title,
            body: body,
            deviceName: "",
            deviceID: "",
            rssi: nil,
            hostName: hostName,
            timestampISO8601: Self.iso8601Formatter.string(from: Date()),
            htmlBody: htmlBody
        )

        let group = DispatchGroup()
        var successCount = 0
        var firstError: EventNotificationError? = nil

        for channel in targets {
            group.enter()
            let chName = channel.effectiveDisplayName
            EventNotificationClient.send(channel: channel, payload: payload) { [weak self] result in
                defer { group.leave() }
                guard let self = self else { return }
                switch result {
                case .success(let code):
                    successCount += 1
                    let proto = channel.provider == .email ? "SMTP" : "HTTP"
                    let statusMsg = "\(proto) \(code) (weekly_report)"
                    AppLogger.shared.log(.system, "周汇报推送成功：\(chName)（\(proto) \(code)）")
                    self.notificationLastStatuses[channel.id] = (true, statusMsg)
                    self.insertNotificationDeliveryRecord(NotificationDeliveryRecord(
                        channelId: channel.id,
                        channelName: chName,
                        provider: channel.provider,
                        event: "weekly_report",
                        title: payload.title,
                        body: payload.body,
                        succeeded: true,
                        statusMessage: statusMsg
                    ))
                case .failure(let err):
                    if firstError == nil { firstError = err }
                    let msg = err.localizedDescription
                    AppLogger.shared.log(.system, "周汇报推送失败：\(chName)：\(msg)")
                    self.notificationLastStatuses[channel.id] = (false, msg)
                    self.insertNotificationDeliveryRecord(NotificationDeliveryRecord(
                        channelId: channel.id,
                        channelName: chName,
                        provider: channel.provider,
                        event: "weekly_report",
                        title: payload.title,
                        body: payload.body,
                        succeeded: false,
                        statusMessage: msg
                    ))
                }
            }
        }

        group.notify(queue: .main) { [weak self] in
            guard let self = self else { return }
            if successCount > 0 {
                var updated = self.weeklyReportConfig()
                updated.lastSentAt = Date()
                if let key = markScheduledPeriodKey {
                    updated.lastSentPeriodKey = key
                }
                self.weeklyReportConfigCache = updated
                if let data = try? JSONEncoder().encode(updated) {
                    self.prefs.set(data, forKey: weeklyReportConfigKey)
                }
                self.notifyModernUI()
                completion?(.success(successCount))
            } else {
                completion?(.failure(firstError ?? .network("Failed to deliver weekly report.")))
            }
        }
    }

    func rescheduleWeeklyReportTimer() {
        weeklyReportTimer?.invalidate()
        weeklyReportTimer = nil
        guard weeklyReportConfig().enabled else { return }
        let timer = Timer(timeInterval: 15 * 60, repeats: true) { [weak self] _ in
            self?.checkScheduledWeeklyReportIfDue()
        }
        RunLoop.main.add(timer, forMode: .common)
        weeklyReportTimer = timer
    }

    func stopWeeklyReportScheduler() {
        weeklyReportTimer?.invalidate()
        weeklyReportTimer = nil
    }

    func checkScheduledWeeklyReportIfDue() {
        guard !systemSleep, !weeklyReportScheduledRunInFlight else { return }
        let cfg = weeklyReportConfig()
        guard let periodKey = WeeklyReportScheduler.duePeriodKey(config: cfg, now: Date()) else { return }

        let allEnabled = eventNotificationChannels().filter(\.enabled)
        let hasTargets = cfg.selectedChannelIDs.isEmpty
            ? !allEnabled.isEmpty
            : allEnabled.contains(where: { cfg.selectedChannelIDs.contains($0.id) })
        guard hasTargets else { return }

        weeklyReportScheduledRunInFlight = true
        AppLogger.shared.log(.system, "触发定期周汇报生成与推送（period=\(periodKey), ai=\(cfg.includeAIAnalysis && cfg.ai.enabled)）")
        generateWeeklyReport(includeAI: cfg.includeAIAnalysis && cfg.ai.enabled, saveToHistory: true) { [weak self] snapshot, _ in
            guard let self = self else { return }
            self.sendWeeklyReport(snapshot: snapshot, markScheduledPeriodKey: periodKey) { [weak self] _ in
                self?.weeklyReportScheduledRunInFlight = false
            }
        }
    }
}
