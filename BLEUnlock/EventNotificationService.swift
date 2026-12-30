import Cocoa

extension AppDelegate {
    // MARK: - Notification Delivery History

    private func notificationHistoryFileURL() -> URL? {
        guard let dir = appSupportDirectoryURL() else { return nil }
        return dir.appendingPathComponent("notification_history.json")
    }

    func loadPersistedNotificationHistory() {
        guard let url = notificationHistoryFileURL(),
              let data = try? Data(contentsOf: url),
              let decoded = try? JSONDecoder().decode([NotificationDeliveryRecord].self, from: data) else {
            return
        }
        notificationDeliveryHistory = Array(decoded.prefix(maxNotificationHistoryCount))
    }

    private func persistNotificationHistory() {
        let snapshot = notificationDeliveryHistory
        guard let url = notificationHistoryFileURL() else { return }
        historyIOQueue.async {
            if let data = try? JSONEncoder().encode(snapshot) {
                try? data.write(to: url, options: .atomic)
            }
        }
    }

    func clearNotificationDeliveryHistory() {
        notificationDeliveryHistory.removeAll()
        persistNotificationHistory()
        notifyModernUI()
    }

    func insertNotificationDeliveryRecord(_ record: NotificationDeliveryRecord) {
        notificationDeliveryHistory.insert(record, at: 0)
        if notificationDeliveryHistory.count > maxNotificationHistoryCount {
            notificationDeliveryHistory.removeLast(notificationDeliveryHistory.count - maxNotificationHistoryCount)
        }
        persistNotificationHistory()
        notifyModernUI()
    }

    // MARK: - Event Push Notifications (Bark, Telegram, Feishu, DingTalk, WeCom, PushDeer, ntfy, Webhook)

    func isEventNotificationsEnabled() -> Bool {
        prefs.bool(forKey: eventNotificationsEnabledKey)
    }

    func setEventNotificationsEnabled(_ enabled: Bool) {
        prefs.set(enabled, forKey: eventNotificationsEnabledKey)
        scheduleWebDAVAutoBackupIfNeeded()
        notifyModernUI()
    }

    func eventNotificationChannels() -> [EventNotificationChannel] {
        if let cached = eventNotificationChannelsCache { return cached }
        if let data = prefs.data(forKey: eventNotificationChannelsKey),
           let decoded = try? JSONDecoder().decode([EventNotificationChannel].self, from: data) {
            eventNotificationChannelsCache = decoded
            return decoded
        }
        eventNotificationChannelsCache = []
        return []
    }

    func saveEventNotificationChannels(_ channels: [EventNotificationChannel]) {
        eventNotificationChannelsCache = channels
        if let data = try? JSONEncoder().encode(channels) {
            prefs.set(data, forKey: eventNotificationChannelsKey)
        }
        scheduleWebDAVAutoBackupIfNeeded()
        notifyModernUI()
    }

    func upsertEventNotificationChannel(_ channel: EventNotificationChannel) {
        var list = eventNotificationChannels()
        if let idx = list.firstIndex(where: { $0.id == channel.id }) {
            list[idx] = channel
        } else {
            list.append(channel)
        }
        saveEventNotificationChannels(list)
    }

    func setEventNotificationChannelEnabled(id: UUID, enabled: Bool) {
        var list = eventNotificationChannels()
        guard let idx = list.firstIndex(where: { $0.id == id }) else { return }
        list[idx].enabled = enabled
        saveEventNotificationChannels(list)
    }

    func setEventNotificationChannelTriggers(id: UUID, triggers: Set<ScriptTriggerEvent>) {
        var list = eventNotificationChannels()
        guard let idx = list.firstIndex(where: { $0.id == id }) else { return }
        list[idx].triggers = triggers
        saveEventNotificationChannels(list)
    }

    func removeEventNotificationChannel(id: UUID) {
        var list = eventNotificationChannels()
        list.removeAll { $0.id == id }
        notificationLastStatuses.removeValue(forKey: id)
        saveEventNotificationChannels(list)
    }

    func moveEventNotificationChannel(from sourceIndex: Int, to destinationIndex: Int) {
        var list = eventNotificationChannels()
        guard sourceIndex >= 0, sourceIndex < list.count,
              destinationIndex >= 0, destinationIndex < list.count,
              sourceIndex != destinationIndex else {
            return
        }
        let moved = list.remove(at: sourceIndex)
        list.insert(moved, at: destinationIndex)
        saveEventNotificationChannels(list)
    }

    func notificationQuietHours() -> NotificationQuietHours {
        if let cached = notificationQuietHoursCache { return cached }
        if let data = prefs.data(forKey: notificationQuietHoursKey),
           let decoded = try? JSONDecoder().decode(NotificationQuietHours.self, from: data) {
            notificationQuietHoursCache = decoded
            return decoded
        }
        notificationQuietHoursCache = .defaultQuietHours
        return .defaultQuietHours
    }

    func setNotificationQuietHours(_ qh: NotificationQuietHours) {
        notificationQuietHoursCache = qh
        if let data = try? JSONEncoder().encode(qh) {
            prefs.set(data, forKey: notificationQuietHoursKey)
        }
        scheduleWebDAVAutoBackupIfNeeded()
        notifyModernUI()
    }

    func notificationTemplate() -> NotificationTemplateConfig {
        if let cached = notificationTemplateCache { return cached }
        if let data = prefs.data(forKey: notificationTemplateKey),
           let decoded = try? JSONDecoder().decode(NotificationTemplateConfig.self, from: data) {
            notificationTemplateCache = decoded
            return decoded
        }
        notificationTemplateCache = .defaultTemplate
        return .defaultTemplate
    }

    func setNotificationTemplate(_ tpl: NotificationTemplateConfig) {
        notificationTemplateCache = tpl
        if let data = try? JSONEncoder().encode(tpl) {
            prefs.set(data, forKey: notificationTemplateKey)
        }
        scheduleWebDAVAutoBackupIfNeeded()
        notifyModernUI()
    }

    private func localizedNotificationEventTitle(for eventArg: String) -> String {
        switch eventArg {
        case "away": return t("ui_notif_ev_away")
        case "lost": return t("ui_notif_ev_lost")
        case "manual": return t("ui_notif_ev_manual")
        case "unlocked": return t("ui_notif_ev_unlocked")
        case "intruded": return t("ui_notif_ev_intruded")
        case "power_unplugged": return t("ui_notif_ev_power_unplugged")
        case "script_failed": return t("ui_notif_ev_script_failed")
        case "script_succeeded": return t("ui_notif_ev_script_succeeded")
        case "weekly_report": return t("ui_notif_ev_weekly_report")
        case "test": return t("ui_notif_ev_test")
        default: return eventArg
        }
    }

    private func buildEventNotificationPayload(
        eventArg: String,
        device: UUID?,
        deviceRSSI: Int?,
        customDefaultBody: String? = nil
    ) -> EventNotificationPayload {
        let hostName = Host.current().localizedName ?? ProcessInfo.processInfo.hostName
        let isLockEvent = (eventArg == "away" || eventArg == "lost")
        let devName = formattedEventDeviceDisplayName(isLockEvent: isLockEvent, device: device) ?? ""
        let devID = device.map { monitoredDeviceIdentifier(uuid: $0) } ?? ""
        let effectiveRSSI = deviceRSSI ?? lastRSSI

        let eventTitle = localizedNotificationEventTitle(for: eventArg)
        let defaultTitle = "BLEUnlock · \(eventTitle)"

        let timeStr = Self.notificationTimeFormatter.string(from: Date())

        let defaultBody: String
        if let customBody = customDefaultBody {
            defaultBody = customBody
        } else {
            var parts: [String] = []
            if !devName.isEmpty {
                parts.append(String(format: t("ui_notif_body_device"), devName))
            }
            if let r = effectiveRSSI {
                parts.append(String(format: t("ui_notif_body_rssi"), r))
            }
            parts.append(String(format: t("ui_notif_body_host"), hostName))
            parts.append(String(format: t("ui_notif_body_time"), timeStr))
            defaultBody = parts.joined(separator: "\n")
        }

        let tpl = notificationTemplate()
        let rendered: (title: String, body: String)
        if customDefaultBody != nil {
            rendered = (defaultTitle, defaultBody)
        } else {
            rendered = tpl.render(
                defaultTitle: defaultTitle,
                defaultBody: defaultBody,
                variables: [
                    "event": eventArg,
                    "event_name": eventTitle,
                    "device": devName.isEmpty ? "-" : devName,
                    "rssi": effectiveRSSI.map { "\($0) dBm" } ?? "-",
                    "host": hostName,
                    "time": timeStr
                ]
            )
        }

        let iso = Self.iso8601Formatter.string(from: Date())
        return EventNotificationPayload(
            event: eventArg,
            title: rendered.title,
            body: rendered.body,
            deviceName: devName,
            deviceID: devID,
            rssi: effectiveRSSI,
            hostName: hostName,
            timestampISO8601: iso
        )
    }

    func dispatchEventNotifications(eventArg: String, device: UUID? = nil, deviceRSSI: Int? = nil) {
        guard isEventNotificationsEnabled() else { return }
        let channels = eventNotificationChannels()
        guard !channels.isEmpty else { return }
        if notificationQuietHours().isSilenced(event: eventArg, at: Date()) {
            AppLogger.shared.log(.system, "事件推送已静默（处于免打扰时段）：事件=\(eventArg)")
            return
        }
        let triggerEvent = ScriptTriggerEvent.from(arg: eventArg)
        let payload = buildEventNotificationPayload(eventArg: eventArg, device: device, deviceRSSI: deviceRSSI)

        for channel in channels where channel.enabled {
            if let ev = triggerEvent, !channel.triggers.contains(ev) {
                continue
            }
            sendAndRecordNotification(channel: channel, payload: payload)
        }
    }

    func dispatchScriptFailureNotification(scriptName: String, eventLabel: String, exitCode: Int32, summary: String) {
        guard isEventNotificationsEnabled() else { return }
        if notificationQuietHours().isSilenced(event: "script_failed", at: Date()) {
            AppLogger.shared.log(.system, "脚本失败推送已被免打扰时段静音：\(scriptName)", dedupWindow: 15)
            return
        }
        let channels = eventNotificationChannels().filter(\.enabled)
        guard !channels.isEmpty else { return }
        let hostName = Host.current().localizedName ?? ProcessInfo.processInfo.hostName
        var lines = [
            String(format: t("ui_notif_body_script"), scriptName, exitCode),
            String(format: t("ui_notif_body_trigger"), eventLabel),
            String(format: t("ui_notif_body_host"), hostName),
            String(format: t("ui_notif_body_time"), Self.notificationTimeFormatter.string(from: Date()))
        ]
        if !summary.isEmpty {
            lines.append(String(format: t("ui_notif_body_output"), summary))
        }
        let payload = buildEventNotificationPayload(
            eventArg: "script_failed",
            device: nil,
            deviceRSSI: nil,
            customDefaultBody: lines.joined(separator: "\n")
        )
        for channel in channels {
            sendAndRecordNotification(channel: channel, payload: payload)
        }
    }

    func dispatchScriptSuccessNotification(scriptName: String, eventLabel: String, durationSeconds: TimeInterval, summary: String) {
        guard isEventNotificationsEnabled() else { return }
        if notificationQuietHours().isSilenced(event: "script_succeeded", at: Date()) {
            AppLogger.shared.log(.system, "脚本成功推送已被免打扰时段静音：\(scriptName)", dedupWindow: 15)
            return
        }
        let channels = eventNotificationChannels().filter(\.enabled)
        guard !channels.isEmpty else { return }
        let hostName = Host.current().localizedName ?? ProcessInfo.processInfo.hostName
        let durationText = durationSeconds < 1.0
            ? String(format: "%.0f ms", durationSeconds * 1000.0)
            : String(format: "%.1fs", durationSeconds)
        var lines = [
            String(format: t("ui_notif_body_script_ok"), scriptName, durationText),
            String(format: t("ui_notif_body_trigger"), eventLabel),
            String(format: t("ui_notif_body_host"), hostName),
            String(format: t("ui_notif_body_time"), Self.notificationTimeFormatter.string(from: Date()))
        ]
        if !summary.isEmpty {
            lines.append(String(format: t("ui_notif_body_output"), summary))
        }
        let payload = buildEventNotificationPayload(
            eventArg: "script_succeeded",
            device: nil,
            deviceRSSI: nil,
            customDefaultBody: lines.joined(separator: "\n")
        )
        for channel in channels {
            sendAndRecordNotification(channel: channel, payload: payload)
        }
    }

    private func sendAndRecordNotification(
        channel: EventNotificationChannel,
        payload: EventNotificationPayload,
        completion: ((Result<Int, EventNotificationError>) -> Void)? = nil
    ) {
        let name = channel.effectiveDisplayName
        EventNotificationClient.send(channel: channel, payload: payload) { [weak self] result in
            guard let self = self else { return }
            switch result {
            case .success(let code):
                let proto = channel.provider == .email ? "SMTP" : "HTTP"
                let statusMsg = "\(proto) \(code) (\(payload.event))"
                AppLogger.shared.log(.system, "事件通知发送成功：\(name)（事件=\(payload.event), \(proto) \(code)）")
                self.notificationLastStatuses[channel.id] = (true, statusMsg)
                self.insertNotificationDeliveryRecord(NotificationDeliveryRecord(
                    channelId: channel.id,
                    channelName: name,
                    provider: channel.provider,
                    event: payload.event,
                    title: payload.title,
                    body: payload.body,
                    succeeded: true,
                    statusMessage: statusMsg
                ))
            case .failure(let err):
                let msg = err.localizedDescription
                AppLogger.shared.log(.system, "事件通知发送失败：\(name)（事件=\(payload.event)）：\(msg)")
                self.notificationLastStatuses[channel.id] = (false, msg)
                self.insertNotificationDeliveryRecord(NotificationDeliveryRecord(
                    channelId: channel.id,
                    channelName: name,
                    provider: channel.provider,
                    event: payload.event,
                    title: payload.title,
                    body: payload.body,
                    succeeded: false,
                    statusMessage: msg
                ))
            }
            completion?(result)
        }
    }

    func retryNotificationDelivery(recordId: UUID) {
        guard let rec = notificationDeliveryHistory.first(where: { $0.id == recordId }),
              let channel = eventNotificationChannels().first(where: { $0.id == rec.channelId }) else {
            return
        }
        let hostName = Host.current().localizedName ?? ProcessInfo.processInfo.hostName
        let payload = EventNotificationPayload(
            event: rec.event,
            title: rec.title,
            body: rec.body,
            deviceName: "",
            deviceID: "",
            rssi: lastRSSI,
            hostName: hostName,
            timestampISO8601: Self.iso8601Formatter.string(from: Date())
        )
        sendAndRecordNotification(channel: channel, payload: payload)
    }

    func testEventNotificationChannel(
        _ channel: EventNotificationChannel,
        completion: @escaping (Result<Int, EventNotificationError>) -> Void
    ) {
        let sampleUUID = ble.monitoredUUIDs.first
        let payload = buildEventNotificationPayload(eventArg: "test", device: sampleUUID, deviceRSSI: lastRSSI)
        sendAndRecordNotification(channel: channel, payload: payload, completion: completion)
    }
}
