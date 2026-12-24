import Cocoa

extension AppDelegate {
    // MARK: - Top Quick Actions Customization

    func loadQuickActions() -> [QuickActionConfig] {
        if let cached = quickActionsCache { return cached }
        if let data = prefs.data(forKey: topQuickActionsKey),
           let decoded = try? JSONDecoder().decode([QuickActionConfig].self, from: data) {
            let normalized = QuickActionConfig.normalized(decoded)
            quickActionsCache = normalized
            return normalized
        }
        let defaults = QuickActionConfig.defaultConfigs
        quickActionsCache = defaults
        return defaults
    }

    func saveQuickActions(_ configs: [QuickActionConfig]) {
        let normalized = QuickActionConfig.normalized(configs)
        quickActionsCache = normalized
        if let data = try? JSONEncoder().encode(normalized) {
            prefs.set(data, forKey: topQuickActionsKey)
        }
        scheduleWebDAVAutoBackupIfNeeded()
        notifyModernUI()
    }

    func setQuickActionEnabled(_ item: QuickActionItem, enabled: Bool) {
        var list = loadQuickActions()
        if let idx = list.firstIndex(where: { $0.item == item }) {
            list[idx].enabled = enabled
            saveQuickActions(list)
        }
    }

    func moveQuickAction(from sourceIndex: Int, to destinationIndex: Int) {
        var list = loadQuickActions()
        guard sourceIndex >= 0, sourceIndex < list.count,
              destinationIndex >= 0, destinationIndex < list.count,
              sourceIndex != destinationIndex else {
            return
        }
        let moved = list.remove(at: sourceIndex)
        list.insert(moved, at: destinationIndex)
        saveQuickActions(list)
    }

    func resetQuickActions() {
        saveQuickActions(QuickActionConfig.defaultConfigs)
    }

    // MARK: - Device Customization (Custom Alias & RSSI Offset)

    func deviceCustomizationKey(for uuid: UUID) -> String {
        if let mac = resolvedCanonicalMAC(for: uuid), !mac.isEmpty {
            return mac
        }
        return uuid.uuidString
    }

    func loadDeviceAliases() -> [String: String] {
        if let cached = deviceAliasesCache { return cached }
        let loaded = prefs.dictionary(forKey: deviceAliasesKey) as? [String: String] ?? [:]
        deviceAliasesCache = loaded
        return loaded
    }

    func loadDeviceRSSIOffsets() -> [String: Int] {
        if let cached = deviceRSSIOffsetsCache { return cached }
        let raw = prefs.dictionary(forKey: deviceRSSIOffsetsKey) ?? [:]
        var loaded: [String: Int] = [:]
        for (k, v) in raw {
            if let intVal = v as? Int {
                loaded[k] = max(-20, min(20, intVal))
            }
        }
        deviceRSSIOffsetsCache = loaded
        return loaded
    }

    func deviceAlias(for uuid: UUID) -> String? {
        let aliases = loadDeviceAliases()
        if let mac = resolvedCanonicalMAC(for: uuid), !mac.isEmpty,
           let val = aliases[mac], !val.isEmpty {
            return val
        }
        if let val = aliases[uuid.uuidString], !val.isEmpty {
            return val
        }
        return nil
    }

    func setDeviceAlias(_ alias: String?, for uuid: UUID) {
        var aliases = loadDeviceAliases()
        let key = deviceCustomizationKey(for: uuid)
        let trimmed = alias?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if trimmed.isEmpty {
            aliases.removeValue(forKey: key)
            aliases.removeValue(forKey: uuid.uuidString)
        } else {
            aliases[key] = trimmed
            if key != uuid.uuidString {
                aliases.removeValue(forKey: uuid.uuidString)
            }
        }
        deviceAliasesCache = aliases
        prefs.set(aliases, forKey: deviceAliasesKey)
        scheduleWebDAVAutoBackupIfNeeded()
        notifyModernUI()
    }

    func deviceRSSIOffset(for uuid: UUID) -> Int {
        let offsets = loadDeviceRSSIOffsets()
        if let mac = resolvedCanonicalMAC(for: uuid), !mac.isEmpty,
           let val = offsets[mac] {
            return val
        }
        return offsets[uuid.uuidString] ?? 0
    }

    func setDeviceRSSIOffset(_ offset: Int, for uuid: UUID) {
        var offsets = loadDeviceRSSIOffsets()
        let key = deviceCustomizationKey(for: uuid)
        let clamped = max(-20, min(20, offset))
        if ble.isMonitoring(uuid: uuid), clamped != deviceRSSIOffset(for: uuid) { startReplaySegment() }
        if clamped == 0 {
            offsets.removeValue(forKey: key)
            offsets.removeValue(forKey: uuid.uuidString)
        } else {
            offsets[key] = clamped
            if key != uuid.uuidString {
                offsets.removeValue(forKey: uuid.uuidString)
            }
        }
        deviceRSSIOffsetsCache = offsets
        prefs.set(offsets, forKey: deviceRSSIOffsetsKey)
        AppLogger.shared.log(.bluetooth, "更新设备信号偏移：\(effectiveDisplayTitle(for: uuid)) (\(String(format: "%+d", clamped)) dBm)")
        ble.recheckProximityAfterThresholdChange()
        updateStatusBarAppearance()
        scheduleWebDAVAutoBackupIfNeeded()
        notifyModernUI()
    }

    /// Moves UUID-keyed per-device settings (alias / RSSI offset / role) to the
    /// rotated device's key (its MAC when known, otherwise the new UUID).
    func migrateDeviceCustomizations(from oldUUID: UUID, to newDevice: Device) {
        let oldKey = oldUUID.uuidString
        let newKey: String = {
            if let mac = newDevice.macAddr, !mac.isEmpty { return canonicalMAC(mac) }
            return newDevice.uuid.uuidString
        }()
        guard oldKey != newKey else { return }
        var changed = false

        var aliases = loadDeviceAliases()
        if let v = aliases.removeValue(forKey: oldKey) {
            if aliases[newKey] == nil { aliases[newKey] = v }
            deviceAliasesCache = aliases
            prefs.set(aliases, forKey: deviceAliasesKey)
            changed = true
        }

        var offsets = loadDeviceRSSIOffsets()
        if let v = offsets.removeValue(forKey: oldKey) {
            if offsets[newKey] == nil { offsets[newKey] = v }
            deviceRSSIOffsetsCache = offsets
            prefs.set(offsets, forKey: deviceRSSIOffsetsKey)
            changed = true
        }

        var roles = loadDeviceRoles()
        if let v = roles.removeValue(forKey: oldKey) {
            if roles[newKey] == nil { roles[newKey] = v }
            deviceRolesCache = roles
            prefs.set(roles, forKey: deviceRolesKey)
            changed = true
        }

        if changed {
            macInheritLog("migrateDeviceCustomizations: \(oldKey) -> \(newKey)")
            scheduleWebDAVAutoBackupIfNeeded()
        }
    }

    private func loadCachedDeviceNames() -> [String: String] {
        if let cached = deviceCachedNamesCache { return cached }
        let loaded = prefs.dictionary(forKey: deviceCachedNamesKey) as? [String: String] ?? [:]
        deviceCachedNamesCache = loaded
        return loaded
    }

    func isRawIdentifierName(_ text: String) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return true }
        if UUID(uuidString: trimmed) != nil { return true }
        let macParts = trimmed.split(whereSeparator: { $0 == ":" || $0 == "-" })
        if macParts.count == 6 && macParts.allSatisfy({ $0.count == 2 && $0.allSatisfy(\.isHexDigit) }) {
            return true
        }
        let ellipsisParts = trimmed.split(separator: "…")
        if ellipsisParts.count == 2 &&
           ellipsisParts[0].count >= 4 && ellipsisParts[1].count >= 4 &&
           ellipsisParts.allSatisfy({ $0.allSatisfy(\.isHexDigit) }) {
            return true
        }
        return false
    }

    private func resolvedCanonicalMAC(for uuid: UUID) -> String? {
        if let mac = ble.devices[uuid]?.macAddr, !mac.isEmpty {
            return canonicalMAC(mac)
        }
        if let mac = getLEDeviceInfoFromUUID(uuid.uuidString)?.macAddr, !mac.isEmpty {
            return canonicalMAC(mac)
        }
        if let dict = prefs.dictionary(forKey: "deviceMACs") as? [String: String],
           let match = dict.first(where: { $0.value.caseInsensitiveCompare(uuid.uuidString) == .orderedSame }) {
            return canonicalMAC(match.key)
        }
        return nil
    }

    func rememberFriendlyDeviceName(for device: Device) {
        let title = device.displayPrimaryTitle()
        guard !isRawIdentifierName(title) else { return }
        let key: String
        if let mac = device.macAddr, !mac.isEmpty {
            key = canonicalMAC(mac)
        } else if let mac = resolvedCanonicalMAC(for: device.uuid) {
            key = mac
        } else {
            return
        }
        var cached = loadCachedDeviceNames()
        if cached[key] != title {
            cached[key] = title
            deviceCachedNamesCache = cached
            prefs.set(cached, forKey: deviceCachedNamesKey)
        }
    }

    func cachedFriendlyName(for uuid: UUID) -> String? {
        guard let mac = resolvedCanonicalMAC(for: uuid) else { return nil }
        return loadCachedDeviceNames()[mac]
    }

    private func loadCachedDeviceModels() -> [String: String] {
        if let cached = deviceCachedModelsCache { return cached }
        let loaded = prefs.dictionary(forKey: deviceCachedModelsKey) as? [String: String] ?? [:]
        deviceCachedModelsCache = loaded
        return loaded
    }

    func rememberDeviceModel(for device: Device) {
        guard let model = device.normalizedName(device.model) else { return }
        var cached = loadCachedDeviceModels()
        var changed = false
        if let mac = device.macAddr, !mac.isEmpty {
            let key = canonicalMAC(mac)
            if cached[key] != model {
                cached[key] = model
                changed = true
            }
        } else if let mac = resolvedCanonicalMAC(for: device.uuid) {
            if cached[mac] != model {
                cached[mac] = model
                changed = true
            }
        }
        let uuidKey = device.uuid.uuidString
        if cached[uuidKey] != model {
            cached[uuidKey] = model
            changed = true
        }
        if changed {
            deviceCachedModelsCache = cached
            prefs.set(cached, forKey: deviceCachedModelsKey)
        }
    }

    func restoreCachedDeviceModelIfNeeded(for device: Device) {
        guard device.normalizedName(device.model) == nil else { return }
        let cached = loadCachedDeviceModels()
        let restored: String?
        if let mac = device.macAddr, !mac.isEmpty, let byMAC = cached[canonicalMAC(mac)] {
            restored = byMAC
        } else if let mac = resolvedCanonicalMAC(for: device.uuid), let byMAC = cached[mac] {
            restored = byMAC
        } else if let byUUID = cached[device.uuid.uuidString] {
            restored = byUUID
        } else {
            restored = nil
        }
        guard let model = restored, !model.isEmpty else { return }
        device.model = model
        if device.manufacture == nil && appleDeviceNames[model] != nil {
            device.manufacture = "Apple Inc."
        }
    }

    func hasExternalMACConflict(canonicalMACAddr: String, for device: Device) -> Bool {
        let saved = loadPersistedMACs()
        for (mac, uuidStr) in saved where canonicalMAC(mac) == canonicalMACAddr {
            guard let ownerUUID = UUID(uuidString: uuidStr), ownerUUID != device.uuid else { continue }
            if ble.isMonitoring(uuid: ownerUUID) || ble.devices[ownerUUID]?.isVisible == true {
                return true
            }
        }
        if let rec = recentDeviceRecords.first(where: { $0.macAddr.map(canonicalMAC) == canonicalMACAddr }),
           rec.uuid != device.uuid {
            if ble.devices[rec.uuid]?.isVisible == true || ble.isMonitoring(uuid: device.uuid) {
                return true
            }
            if let devModel = device.normalizedName(device.model),
               let recModel = rec.model?.trimmingCharacters(in: .whitespacesAndNewlines),
               !recModel.isEmpty, devModel != recModel {
                return true
            }
        }
        return false
    }

    func effectiveDisplayTitle(for uuid: UUID) -> String {
        if let alias = deviceAlias(for: uuid) {
            return alias
        }
        if let device = ble.devices[uuid] {
            let liveTitle = device.displayPrimaryTitle()
            if !isRawIdentifierName(liveTitle) {
                rememberFriendlyDeviceName(for: device)
                return liveTitle
            }
            if let cached = cachedFriendlyName(for: uuid) {
                return cached
            }
            return liveTitle
        }
        if let cached = cachedFriendlyName(for: uuid) {
            return cached
        }
        return monitoredDeviceTitle(uuid: uuid)
    }

    // MARK: - Per-Device Role (Both / Unlock Only / Lock Only)

    func loadDeviceRoles() -> [String: String] {
        if let cached = deviceRolesCache { return cached }
        let loaded = prefs.dictionary(forKey: deviceRolesKey) as? [String: String] ?? [:]
        deviceRolesCache = loaded
        return loaded
    }

    func deviceRole(for uuid: UUID) -> DeviceRole {
        let roles = loadDeviceRoles()
        if let mac = resolvedCanonicalMAC(for: uuid),
           let raw = roles[mac],
           let role = DeviceRole(rawValue: raw) {
            return role
        }
        if let raw = roles[uuid.uuidString],
           let role = DeviceRole(rawValue: raw) {
            return role
        }
        return .both
    }

    func setDeviceRole(_ role: DeviceRole, for uuid: UUID) {
        if role != deviceRole(for: uuid) { startReplaySegment() }
        var roles = loadDeviceRoles()
        let key = deviceCustomizationKey(for: uuid)
        if role == .both {
            roles.removeValue(forKey: key)
            roles.removeValue(forKey: uuid.uuidString)
        } else {
            roles[key] = role.rawValue
            if key != uuid.uuidString {
                roles.removeValue(forKey: uuid.uuidString)
            }
        }
        deviceRolesCache = roles
        prefs.set(roles, forKey: deviceRolesKey)
        AppLogger.shared.log(.bluetooth, "更新设备角色：\(effectiveDisplayTitle(for: uuid)) -> \(role.rawValue)")
        ble.recheckProximityAfterThresholdChange()
        scheduleWebDAVAutoBackupIfNeeded()
        notifyModernUI()
    }

    // MARK: - Activity History (Persisted Ring Buffer)

    func appSupportDirectoryURL() -> URL? {
        guard let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else {
            return nil
        }
        let dir = appSupport.appendingPathComponent("BLEUnlock", isDirectory: true)
        if !FileManager.default.fileExists(atPath: dir.path) {
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        }
        return dir
    }

    private func activityHistoryFileURL() -> URL? {
        appSupportDirectoryURL()?.appendingPathComponent("activity_history.json")
    }

    func loadPersistedActivityHistory() {
        guard let url = activityHistoryFileURL(),
              let data = try? Data(contentsOf: url),
              let decoded = try? JSONDecoder().decode([ActivityEvent].self, from: data) else {
            return
        }
        activityHistory = Array(decoded.prefix(maxActivityHistoryCount))
    }

    private func persistActivityHistory() {
        let snapshot = activityHistory
        guard let url = activityHistoryFileURL() else { return }
        historyIOQueue.async {
            if let data = try? JSONEncoder().encode(snapshot) {
                try? data.write(to: url, options: .atomic)
            }
        }
    }

    func formattedEventDeviceDisplayName(isLockEvent: Bool, device: UUID?) -> String? {
        let single = device.map { effectiveDisplayTitle(for: $0) }
        if isLockEvent && ble.lockDeviceLogic == .allAway {
            let lockCount = ble.monitoredUUIDs.filter { ble.role(for: $0).allowsLock }.count
            if lockCount > 1 {
                if let single, !single.isEmpty {
                    return String(format: t("ui_all_devices_lock_label"), lockCount, single)
                }
                return String(format: t("ui_all_devices_lock_label_short"), lockCount)
            }
        }
        return single
    }

    func recordActivity(_ kind: ActivityEventKind, device: UUID? = nil, rssi: Int? = nil, detail: String? = nil) {
        switch kind {
        case .scriptExecuted: recordBriefEvent(.scriptRan)
        case .scriptFailed: recordBriefEvent(.scriptFailed)
        case .lockUnconfirmed: recordBriefEvent(.unconfirmed)
        default: break
        }
        let isLockEvent = (kind == .lockedAway || kind == .lockedSignalLost)
        let deviceName = formattedEventDeviceDisplayName(isLockEvent: isLockEvent, device: device)
        let event = ActivityEvent(date: Date(), kind: kind, deviceName: deviceName, rssi: rssi, detail: detail)
        activityHistory.insert(event, at: 0)
        if activityHistory.count > maxActivityHistoryCount {
            activityHistory.removeLast(activityHistory.count - maxActivityHistoryCount)
        }
        persistActivityHistory()
        notifyModernUI()
    }

    func clearActivityHistory() {
        activityHistory.removeAll()
        persistActivityHistory()
        notifyModernUI()
    }

    func removeActivityEvent(id: UUID) {
        activityHistory.removeAll { $0.id == id }
        persistActivityHistory()
        notifyModernUI()
    }

    func exportActivityHistoryCSV() {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "BLEUnlock-events.csv"
        panel.title = t("ui_export_history")
        NSApp.activate(ignoringOtherApps: true)
        guard panel.runModal() == .OK, let url = panel.url else { return }

        let df = Self.csvExportDateFormatter
        func csvEscape(_ s: String) -> String {
            let escaped = s.replacingOccurrences(of: "\"", with: "\"\"")
            return "\"\(escaped)\""
        }
        var lines = ["\u{FEFF}Time,Event,Device,RSSI,Detail"]
        for ev in activityHistory {
            lines.append([
                csvEscape(df.string(from: ev.date)),
                csvEscape(ev.kind.rawValue),
                csvEscape(ev.deviceName ?? ""),
                csvEscape(ev.rssi.map { "\($0) dBm" } ?? ""),
                csvEscape(ev.detail ?? "")
            ].joined(separator: ","))
        }
        do {
            try lines.joined(separator: "\n").write(to: url, atomically: true, encoding: .utf8)
            AppLogger.shared.log(.system, "已导出事件记录：\(url.lastPathComponent)（共 \(activityHistory.count) 条）")
        } catch {
            errorModal(t("ui_export_failed"), info: error.localizedDescription)
        }
    }

}
