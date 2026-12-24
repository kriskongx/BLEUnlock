import Cocoa
import CoreLocation
import CoreWLAN

extension AppDelegate {
    // MARK: - Trusted Wi-Fi SSIDs

    func trustedWiFiSSIDs() -> [String] {
        if let cached = trustedWiFiCache { return cached }
        let list = prefs.stringArray(forKey: trustedWiFiSSIDsKey) ?? []
        trustedWiFiCache = list
        return list
    }

    func addTrustedWiFi(_ ssid: String) {
        let trimmed = ssid.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        var list = trustedWiFiSSIDs()
        if !list.contains(where: { $0.caseInsensitiveCompare(trimmed) == .orderedSame }) {
            list.append(trimmed)
            trustedWiFiCache = list
            prefs.set(list, forKey: trustedWiFiSSIDsKey)
            scheduleWebDAVAutoBackupIfNeeded()
            notifyModernUI()
        }
    }

    func removeTrustedWiFi(_ ssid: String) {
        var list = trustedWiFiSSIDs()
        list.removeAll { $0 == ssid }
        trustedWiFiCache = list
        prefs.set(list, forKey: trustedWiFiSSIDsKey)
        scheduleWebDAVAutoBackupIfNeeded()
        notifyModernUI()
    }

    func moveTrustedWiFi(from sourceIndex: Int, to destinationIndex: Int) {
        var list = trustedWiFiSSIDs()
        guard sourceIndex >= 0, sourceIndex < list.count,
              destinationIndex >= 0, destinationIndex < list.count,
              sourceIndex != destinationIndex else {
            return
        }
        let moved = list.remove(at: sourceIndex)
        list.insert(moved, at: destinationIndex)
        trustedWiFiCache = list
        prefs.set(list, forKey: trustedWiFiSSIDsKey)
        scheduleWebDAVAutoBackupIfNeeded()
        notifyModernUI()
    }

    func toggleTrustedWiFi(_ ssid: String) {
        let list = trustedWiFiSSIDs()
        if let existing = list.first(where: { $0.caseInsensitiveCompare(ssid) == .orderedSame }) {
            removeTrustedWiFi(existing)
        } else {
            addTrustedWiFi(ssid)
        }
    }

    func currentWiFiSSID() -> String? {
        guard let ssid = CWWiFiClient.shared().interface()?.ssid(), !ssid.isEmpty else {
            return nil
        }
        return ssid
    }

    func isLocationAuthorizedForWiFi() -> Bool {
        let status = CLLocationManager().authorizationStatus
        return status == .authorizedAlways || status == .authorized
    }

    func requestLocationPermissionForWiFi() {
        if wifiLocationManager == nil {
            wifiLocationManager = CLLocationManager()
        }
        wifiLocationManager?.requestWhenInUseAuthorization()
        wifiLocationManager?.startUpdatingLocation()
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) { [weak self] in
            self?.wifiLocationManager?.stopUpdatingLocation()
            self?.notifyModernUI()
        }
    }

    func loadKnownWiFiSSIDs(completion: @escaping ([String]) -> Void) {
        let ifName = CWWiFiClient.shared().interface()?.interfaceName ?? "en0"
        let current = currentWiFiSSID()
        DispatchQueue.global(qos: .userInitiated).async {
            var results: [String] = []
            if let c = current, !c.isEmpty {
                results.append(c)
            }
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/sbin/networksetup")
            process.arguments = ["-listpreferredwirelessnetworks", ifName]
            let pipe = Pipe()
            process.standardOutput = pipe
            process.standardError = FileHandle.nullDevice
            let readHandle = pipe.fileHandleForReading
            let writeHandle = pipe.fileHandleForWriting
            defer { readHandle.closeFile() }
            do {
                try process.run()
                writeHandle.closeFile()
                let data = readHandle.readDataToEndOfFile()
                process.waitUntilExit()
                if let output = String(data: data, encoding: .utf8) {
                    let lines = output.components(separatedBy: .newlines)
                    for line in lines.dropFirst() {
                        let ssid = line.trimmingCharacters(in: .whitespacesAndNewlines)
                        guard !ssid.isEmpty else { continue }
                        if !results.contains(where: { $0.caseInsensitiveCompare(ssid) == .orderedSame }) {
                            results.append(ssid)
                        }
                    }
                }
            } catch {
                writeHandle.closeFile()
            }
            DispatchQueue.main.async {
                completion(results)
            }
        }
    }

    func activeTrustedWiFiSSID() -> String? {
        let trusted = trustedWiFiSSIDs()
        guard !trusted.isEmpty, let current = currentWiFiSSID() else { return nil }
        return trusted.first { $0.caseInsensitiveCompare(current) == .orderedSame }
    }

    // MARK: - Smart Intruded Alert Guard & Wi-Fi Context Profiles

    func isIntrudedOnlyWhenAwayEnabled() -> Bool {
        if prefs.object(forKey: intrudedOnlyWhenAwayKey) == nil {
            return true
        }
        return prefs.bool(forKey: intrudedOnlyWhenAwayKey)
    }

    func setIntrudedOnlyWhenAwayEnabled(_ enabled: Bool) {
        prefs.set(enabled, forKey: intrudedOnlyWhenAwayKey)
        syncActiveWiFiProfileIfNeeded { $0.intrudedOnlyWhenAway = enabled }
        scheduleWebDAVAutoBackupIfNeeded()
        notifyModernUI()
    }

    /// Keeps the currently active Wi-Fi profile in sync when the user adjusts
    /// RSSI thresholds or lock delay from the main settings UI, so restarting
    /// the app or reconnecting Wi-Fi will not silently revert their changes.
    func syncActiveWiFiProfileIfNeeded(_ mutate: (inout WiFiProfile) -> Void) {
        guard !suppressAutoBackupScheduling, let activeID = activeWiFiProfileID else { return }
        var profiles = wifiProfiles()
        guard let idx = profiles.firstIndex(where: { $0.id == activeID }) else { return }
        var updated = profiles[idx]
        mutate(&updated)
        guard updated != profiles[idx] else { return }
        profiles[idx] = updated
        activeWiFiProfileSnapshot = updated
        wifiProfilesCache = profiles
        if let data = try? JSONEncoder().encode(profiles) {
            prefs.set(data, forKey: wifiProfilesKey)
        }
    }

    func wifiProfiles() -> [WiFiProfile] {
        if let cached = wifiProfilesCache { return cached }
        if let data = prefs.data(forKey: wifiProfilesKey),
           let decoded = try? JSONDecoder().decode([WiFiProfile].self, from: data) {
            wifiProfilesCache = decoded
            return decoded
        }
        wifiProfilesCache = []
        return []
    }

    func saveWiFiProfiles(_ profiles: [WiFiProfile]) {
        wifiProfilesCache = profiles
        if let data = try? JSONEncoder().encode(profiles) {
            prefs.set(data, forKey: wifiProfilesKey)
        }
        updateWiFiProfileMonitorTimer()
        evaluateActiveWiFiProfile(showToast: false)
        scheduleWebDAVAutoBackupIfNeeded()
        notifyModernUI()
    }

    func upsertWiFiProfile(_ profile: WiFiProfile) {
        var list = wifiProfiles()
        if let idx = list.firstIndex(where: { $0.id == profile.id }) {
            list[idx] = profile
        } else {
            list.append(profile)
        }
        saveWiFiProfiles(list)
    }

    func removeWiFiProfile(id: UUID) {
        if manualProfileOverrideID == id {
            manualProfileOverrideID = nil
        }
        var list = wifiProfiles()
        list.removeAll { $0.id == id }
        saveWiFiProfiles(list)
    }

    func moveWiFiProfile(from sourceIndex: Int, to destinationIndex: Int) {
        var list = wifiProfiles()
        guard sourceIndex >= 0, sourceIndex < list.count,
              destinationIndex >= 0, destinationIndex < list.count,
              sourceIndex != destinationIndex else {
            return
        }
        let moved = list.remove(at: sourceIndex)
        list.insert(moved, at: destinationIndex)
        saveWiFiProfiles(list)
    }

    func updateWiFiProfileMonitorTimer() {
        let needsTimer = wifiProfiles().contains(where: { profile in
            guard profile.enabled else { return false }
            return !profile.ssids.isEmpty
                || !profile.displayNames.isEmpty
                || !profile.audioDeviceNames.isEmpty
                || profile.powerRequirement != .any
                || profile.schedule?.enabled == true
        })
        if needsTimer {
            if wifiProfileTimer == nil {
                wifiProfileTimer = Timer.scheduledTimer(withTimeInterval: 15.0, repeats: true) { [weak self] _ in
                    self?.evaluateActiveWiFiProfile(showToast: true)
                }
            }
        } else {
            wifiProfileTimer?.invalidate()
            wifiProfileTimer = nil
        }
    }

    private func loadBaseProfileSnapshot() -> BaseProfileSnapshot? {
        guard let data = prefs.data(forKey: baseProfileSnapshotKey) else { return nil }
        return try? JSONDecoder().decode(BaseProfileSnapshot.self, from: data)
    }

    private func saveBaseProfileSnapshot(_ snapshot: BaseProfileSnapshot?) {
        if let snapshot = snapshot, let data = try? JSONEncoder().encode(snapshot) {
            prefs.set(data, forKey: baseProfileSnapshotKey)
        } else {
            prefs.removeObject(forKey: baseProfileSnapshotKey)
        }
    }

    func updateBaseProfileSnapshotUnlockMode(flags: (wakeWithoutUnlocking: Bool, triggerWatchUnlock: Bool, adaptiveWatchFallback: Bool)) {
        guard var snap = loadBaseProfileSnapshot() else { return }
        snap.wakeWithoutUnlocking = flags.wakeWithoutUnlocking
        snap.triggerWatchUnlock = flags.triggerWatchUnlock
        snap.adaptiveUnlockFallback = flags.adaptiveWatchFallback
        saveBaseProfileSnapshot(snap)
    }

    @discardableResult
    func activateManualWiFiProfile(id: UUID?) -> Bool {
        guard let id else {
            manualProfileOverrideID = nil
            suppressedAutoProfileSSID = currentWiFiSSID()
            suppressedAutoProfileID = activeWiFiProfileID
            if activeWiFiProfileID != nil || loadBaseProfileSnapshot() != nil {
                restoreBaseProfile(showToast: true)
            }
            return true
        }
        guard let match = wifiProfiles().first(where: { $0.id == id }) else {
            return false
        }
        let isNewSwitch = activeWiFiProfileID != match.id
        suppressedAutoProfileSSID = nil
        suppressedAutoProfileID = nil
        manualProfileOverrideID = match.id
        applyWiFiProfile(match, showToast: true, triggerOnEnterScript: isNewSwitch)
        return true
    }

    func activateManualWiFiProfile(name: String?) {
        guard let name = name, !name.isEmpty else {
            _ = activateManualWiFiProfile(id: nil)
            return
        }
        if let match = wifiProfiles().first(where: { $0.name.caseInsensitiveCompare(name) == .orderedSame }) {
            _ = activateManualWiFiProfile(id: match.id)
        }
    }

    @objc func onScreenParametersChanged() {
        evaluateActiveWiFiProfile(showToast: true)
        notifyModernUI()
    }

    func evaluateActiveWiFiProfile(showToast: Bool = false) {
        let profiles = wifiProfiles()
        if let manualID = manualProfileOverrideID,
           let manual = profiles.first(where: { $0.id == manualID }) {
            let isNewSwitch = activeWiFiProfileID != manual.id
            if isNewSwitch || activeWiFiProfileSnapshot != manual {
                applyWiFiProfile(manual, showToast: isNewSwitch && showToast, triggerOnEnterScript: isNewSwitch)
            }
            return
        }

        let currentSSID = currentWiFiSSID() ?? ""
        let connectedDisplays = SystemContextDetector.connectedDisplayNames()
        let connectedAudioDevices = SystemContextDetector.connectedAudioOutputDeviceNames()
        let onACPower = SystemContextDetector.isOnACPower()
        let nowDate = Date()
        // Clear manual default suppression once user leaves that Wi-Fi or the suppressed profile stops matching.
        if let suppressed = suppressedAutoProfileSSID,
           suppressed.caseInsensitiveCompare(currentSSID) != .orderedSame {
            suppressedAutoProfileSSID = nil
        }

        let naturalMatch = profiles.first {
            $0.matches(
                ssid: currentSSID,
                connectedDisplays: connectedDisplays,
                connectedAudioDevices: connectedAudioDevices,
                onACPower: onACPower,
                date: nowDate
            )
        }
        if let suppressedID = suppressedAutoProfileID, naturalMatch?.id != suppressedID {
            suppressedAutoProfileID = nil
        }

        let matched: WiFiProfile?
        if let suppressed = suppressedAutoProfileSSID,
           suppressed.caseInsensitiveCompare(currentSSID) == .orderedSame {
            matched = nil
        } else if let suppressedID = suppressedAutoProfileID, naturalMatch?.id == suppressedID {
            matched = nil
        } else {
            matched = naturalMatch
        }

        if let profile = matched {
            let isNewSwitch = activeWiFiProfileID != profile.id
            if isNewSwitch || activeWiFiProfileSnapshot != profile {
                applyWiFiProfile(profile, showToast: isNewSwitch && showToast, triggerOnEnterScript: isNewSwitch)
            }
        } else if activeWiFiProfileID != nil || loadBaseProfileSnapshot() != nil {
            restoreBaseProfile(showToast: activeWiFiProfileID != nil && showToast)
        }
    }

    private func applyWiFiProfile(_ profile: WiFiProfile, showToast: Bool, triggerOnEnterScript: Bool = false) {
        if activeWiFiProfileID == nil && loadBaseProfileSnapshot() == nil {
            let snap = BaseProfileSnapshot(
                unlockRSSI: ble.unlockRSSI,
                lockRSSI: ble.lockRSSI,
                lockDelay: Int(ble.proximityTimeout),
                wakeWithoutUnlocking: prefs.bool(forKey: "wakeWithoutUnlocking"),
                triggerWatchUnlock: prefs.bool(forKey: "triggerWatchUnlock"),
                adaptiveUnlockFallback: prefs.bool(forKey: adaptiveUnlockFallbackKey),
                intrudedOnlyWhenAway: isIntrudedOnlyWhenAwayEnabled()
            )
            saveBaseProfileSnapshot(snap)
        }

        suppressAutoBackupScheduling = true
        defer { suppressAutoBackupScheduling = false }

        if activeWiFiProfileID != profile.id { startReplaySegment() }
        activeWiFiProfileID = profile.id
        activeWiFiProfileName = profile.name
        activeWiFiProfileSnapshot = profile
        setUnlockRSSIValue(profile.unlockRSSI)
        setLockRSSIValue(profile.lockRSSI)
        setLockDelayValue(profile.lockDelay)
        if let modeRaw = profile.unlockModeRaw, let mode = ProximityUnlockMode(rawValue: modeRaw) {
            setProximityUnlockMode(mode)
        } else if let snap = loadBaseProfileSnapshot() {
            // Switching from a profile with an unlock-mode override to one using
            // the global default must restore the base snapshot's unlock-mode flags.
            setWakeWithoutUnlockingValue(snap.wakeWithoutUnlocking)
            setTriggerWatchUnlockValue(snap.triggerWatchUnlock)
            setAdaptiveUnlockFallbackValue(snap.adaptiveUnlockFallback ?? false)
        }
        setIntrudedOnlyWhenAwayEnabled(profile.intrudedOnlyWhenAway)
        if profile.pauseAutoLock {
            if !autoLockPaused {
                pauseAutoLock(duration: nil)
                autoLockPausedByWiFiProfile = true
            }
        } else if autoLockPausedByWiFiProfile {
            autoLockPausedByWiFiProfile = false
            resumeAutoLock()
        }
        AppLogger.shared.log(.system, "已切换情景模式：\(profile.name)（解锁 \(profile.unlockRSSI) / 锁屏 \(profile.lockRSSI) / 延迟 \(profile.lockDelay)s）")
        if triggerOnEnterScript, let scriptID = profile.onEnterScriptID,
           let script = customScripts().first(where: { $0.id == scriptID }) {
            AppLogger.shared.log(.system, "情景模式「\(profile.name)」触发联动脚本：\(script.displayLabel)")
            _ = runCustomScript(
                item: script,
                eventLabel: "profile_enter",
                extraEnvironment: ["BLEUNLOCK_PROFILE": profile.name]
            )
        }
        if showToast, let ui = modernUI {
            ui.showStatusToast(
                symbol: "wifi.circle.fill",
                isGreen: true,
                title: String(format: t("ui_profile_switched_toast"), profile.name),
                subtitle: profile.pauseAutoLock ? t("ui_profile_paused_hint") : "\(profile.unlockRSSI) / \(profile.lockRSSI) dBm · \(profile.lockDelay)s"
            )
        }
        notifyModernUI()
    }

    func restoreBaseProfile(showToast: Bool) {
        suppressAutoBackupScheduling = true
        defer { suppressAutoBackupScheduling = false }

        let oldName = activeWiFiProfileName ?? ""
        if activeWiFiProfileID != nil { startReplaySegment() }
        activeWiFiProfileID = nil
        activeWiFiProfileName = nil
        activeWiFiProfileSnapshot = nil
        if let snap = loadBaseProfileSnapshot() {
            setUnlockRSSIValue(snap.unlockRSSI)
            setLockRSSIValue(snap.lockRSSI)
            setLockDelayValue(snap.lockDelay)
            setWakeWithoutUnlockingValue(snap.wakeWithoutUnlocking)
            setTriggerWatchUnlockValue(snap.triggerWatchUnlock)
            setAdaptiveUnlockFallbackValue(snap.adaptiveUnlockFallback ?? false)
            setIntrudedOnlyWhenAwayEnabled(snap.intrudedOnlyWhenAway)
            saveBaseProfileSnapshot(nil)
        }
        if autoLockPausedByWiFiProfile {
            autoLockPausedByWiFiProfile = false
            resumeAutoLock()
        }
        AppLogger.shared.log(.system, "已退出 Wi-Fi 情景模式（\(oldName.isEmpty ? "历史残留" : oldName)），恢复默认配置")
        if showToast, let ui = modernUI {
            ui.showStatusToast(
                symbol: "wifi.slash",
                isGreen: false,
                title: t("ui_profile_restored_toast"),
                subtitle: oldName
            )
        }
        notifyModernUI()
    }
}
