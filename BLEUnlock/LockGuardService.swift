import Cocoa
import CoreGraphics
import IOKit.pwr_mgt

extension AppDelegate {
    // MARK: - Temporary Pause Auto-Lock

    func pauseAutoLock(duration: TimeInterval?) {
        autoLockPauseTimer?.invalidate()
        autoLockPauseTimer = nil
        autoLockPaused = true
        if let duration = duration, duration > 0 {
            let mins = max(1, Int(round(duration / 60)))
            if let matchingPreset = PausePreset(rawValue: mins) {
                prefs.set(matchingPreset.rawValue, forKey: defaultPausePresetKey)
            }
            let until = Date().addingTimeInterval(duration)
            autoLockPauseUntil = until
            let timer = Timer(timeInterval: duration, repeats: false) { [weak self] _ in
                self?.resumeAutoLock()
            }
            autoLockPauseTimer = timer
            RunLoop.main.add(timer, forMode: .common)
            recordActivity(.paused, detail: String(format: t("ui_pause_duration_mins"), mins))
        } else {
            prefs.set(PausePreset.indefinite.rawValue, forKey: defaultPausePresetKey)
            autoLockPauseUntil = nil
            recordActivity(.paused, detail: t("ui_pause_indefinite_short"))
        }
        cancelPreLockCountdownIfNeeded()
        AppLogger.shared.log(.system, "自动锁屏已暂停（\(duration.map { "\(Int(round($0 / 60))) 分钟" } ?? "直到手动恢复")）")
        updateStatusBarAppearance()
        notifyModernUI()
    }

    func resumeAutoLock() {
        guard autoLockPaused else { return }
        autoLockPauseTimer?.invalidate()
        autoLockPauseTimer = nil
        autoLockPaused = false
        autoLockPauseUntil = nil
        autoLockPausedByWiFiProfile = false
        recordActivity(.resumed)
        AppLogger.shared.log(.system, "自动锁屏已恢复")
        updateStatusBarAppearance()
        notifyModernUI()
    }

    func defaultPausePreset() -> PausePreset {
        if prefs.object(forKey: defaultPausePresetKey) == nil {
            return .minutes30
        }
        return PausePreset(rawValue: prefs.integer(forKey: defaultPausePresetKey)) ?? .minutes30
    }

    func setDefaultPausePreset(_ preset: PausePreset) {
        prefs.set(preset.rawValue, forKey: defaultPausePresetKey)
        notifyModernUI()
    }

    func togglePauseAutoLock(showHUD: Bool = false) {
        if autoLockPaused {
            resumeAutoLock()
            if showHUD, let ui = modernUI {
                ui.showStatusToast(
                    symbol: "play.circle.fill",
                    isGreen: true,
                    title: t("ui_toast_autolock_resumed_title"),
                    subtitle: t("ui_toast_autolock_resumed_subtitle")
                )
            }
        } else {
            let preset = defaultPausePreset()
            pauseAutoLock(duration: preset.durationSeconds)
            if showHUD, let ui = modernUI {
                let subtitle: String
                if let dur = preset.durationSeconds {
                    let mins = max(1, Int(round(dur / 60)))
                    subtitle = String(format: t("ui_pause_remaining_mins"), mins)
                } else {
                    subtitle = t("ui_pause_indefinite_short")
                }
                ui.showStatusToast(
                    symbol: "pause.circle.fill",
                    isGreen: false,
                    title: t("ui_pause_banner_title"),
                    subtitle: subtitle
                )
            }
        }
    }

    func remainingPauseMinutes() -> Int? {
        guard autoLockPaused, let until = autoLockPauseUntil else { return nil }
        let remaining = until.timeIntervalSinceNow
        guard remaining > 0 else { return nil }
        return max(1, Int(ceil(remaining / 60)))
    }

    /// Reconciles wall-clock pause expiration after system sleep/wake (macOS pauses `Timer` during sleep).
    func syncAutoLockPauseExpiration() {
        guard autoLockPaused, let until = autoLockPauseUntil else { return }
        let remaining = until.timeIntervalSinceNow
        if remaining <= 0 {
            resumeAutoLock()
            return
        }
        autoLockPauseTimer?.invalidate()
        let timer = Timer(timeInterval: remaining, repeats: false) { [weak self] _ in
            self?.resumeAutoLock()
        }
        autoLockPauseTimer = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    // MARK: - Presentation / Fullscreen Video Assertion Guard & Whitelist

    func ignoredAssertionProcesses() -> [String] {
        if let cached = ignoredAssertionProcessesCache { return cached }
        let list = prefs.stringArray(forKey: ignoredAssertionProcessesKey) ?? []
        ignoredAssertionProcessesCache = list
        return list
    }

    func addIgnoredAssertionProcess(_ name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        var list = ignoredAssertionProcesses()
        if !list.contains(where: { $0.caseInsensitiveCompare(trimmed) == .orderedSame }) {
            list.append(trimmed)
            ignoredAssertionProcessesCache = list
            prefs.set(list, forKey: ignoredAssertionProcessesKey)
            AppLogger.shared.log(.lock, "已将防休眠进程加入白名单：\(trimmed)")
            ble.recheckProximityAfterThresholdChange()
            scheduleWebDAVAutoBackupIfNeeded()
            notifyModernUI()
        }
    }

    func removeIgnoredAssertionProcess(_ name: String) {
        var list = ignoredAssertionProcesses()
        list.removeAll { $0.caseInsensitiveCompare(name) == .orderedSame }
        ignoredAssertionProcessesCache = list
        prefs.set(list, forKey: ignoredAssertionProcessesKey)
        scheduleWebDAVAutoBackupIfNeeded()
        notifyModernUI()
    }

    func moveIgnoredAssertionProcess(from sourceIndex: Int, to destinationIndex: Int) {
        var list = ignoredAssertionProcesses()
        guard sourceIndex >= 0, sourceIndex < list.count,
              destinationIndex >= 0, destinationIndex < list.count,
              sourceIndex != destinationIndex else {
            return
        }
        let moved = list.remove(at: sourceIndex)
        list.insert(moved, at: destinationIndex)
        ignoredAssertionProcessesCache = list
        prefs.set(list, forKey: ignoredAssertionProcessesKey)
        scheduleWebDAVAutoBackupIfNeeded()
        notifyModernUI()
    }

    func activeDisplaySleepAssertion() -> (processName: String, assertionName: String)? {
        var assertionsByProcess: Unmanaged<CFDictionary>?
        guard IOPMCopyAssertionsByProcess(&assertionsByProcess) == kIOReturnSuccess,
              let dict = assertionsByProcess?.takeRetainedValue() as? [NSNumber: [[String: Any]]] else {
            return nil
        }
        let ignored = ignoredAssertionProcesses()
        let ownPID = ProcessInfo.processInfo.processIdentifier
        for (pidNum, assertions) in dict {
            let pid = pidNum.int32Value
            if pid == ownPID { continue }
            for assertion in assertions {
                guard let type = assertion[kIOPMAssertionTypeKey as String] as? String else { continue }
                if type == (kIOPMAssertionTypePreventUserIdleDisplaySleep as String) ||
                   type == (kIOPMAssertionTypeNoDisplaySleep as String) {
                    let appName = NSRunningApplication(processIdentifier: pid)?.localizedName
                        ?? (assertion[kIOPMAssertionNameKey as String] as? String)
                        ?? "PID \(pid)"
                    if ignored.contains(where: { $0.caseInsensitiveCompare(appName) == .orderedSame }) {
                        continue
                    }
                    let assertionName = (assertion[kIOPMAssertionNameKey as String] as? String) ?? type
                    return (appName, assertionName)
                }
            }
        }
        return nil
    }

    func activeDisplaySleepAssertionProcesses() -> [String] {
        var assertionsByProcess: Unmanaged<CFDictionary>?
        guard IOPMCopyAssertionsByProcess(&assertionsByProcess) == kIOReturnSuccess,
              let dict = assertionsByProcess?.takeRetainedValue() as? [NSNumber: [[String: Any]]] else {
            return []
        }
        let ownPID = ProcessInfo.processInfo.processIdentifier
        var seen = Set<String>()
        var names: [String] = []
        for (pidNum, assertions) in dict {
            let pid = pidNum.int32Value
            if pid == ownPID { continue }
            for assertion in assertions {
                guard let type = assertion[kIOPMAssertionTypeKey as String] as? String else { continue }
                if type == (kIOPMAssertionTypePreventUserIdleDisplaySleep as String) ||
                   type == (kIOPMAssertionTypeNoDisplaySleep as String) {
                    let appName = NSRunningApplication(processIdentifier: pid)?.localizedName
                        ?? (assertion[kIOPMAssertionNameKey as String] as? String)
                        ?? "PID \(pid)"
                    let key = appName.lowercased()
                    if !seen.contains(key) {
                        seen.insert(key)
                        names.append(appName)
                    }
                }
            }
        }
        return names.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }

    // MARK: - Active Call Guard (Microphone / Camera)

    func isPreventLockDuringCallEnabled() -> Bool {
        prefs.bool(forKey: preventLockDuringCallKey)
    }

    func setPreventLockDuringCall(_ enabled: Bool) {
        prefs.set(enabled, forKey: preventLockDuringCallKey)
        scheduleWebDAVAutoBackupIfNeeded()
        notifyModernUI()
    }

    func activeCallMediaDescription() -> String? {
        let state = CallMediaDetector.activeCallMediaKind()
        if state.micActive && state.cameraActive {
            return t("ui_call_media_both")
        }
        if state.micActive {
            return t("ui_call_media_mic")
        }
        if state.cameraActive {
            return t("ui_call_media_camera")
        }
        return nil
    }

    // MARK: - Auto-Lock Active Schedule

    func autoLockSchedule() -> AutoLockSchedule {
        if let cached = autoLockScheduleCache { return cached }
        if let data = prefs.data(forKey: autoLockScheduleKey),
           let decoded = try? JSONDecoder().decode(AutoLockSchedule.self, from: data) {
            autoLockScheduleCache = decoded
            return decoded
        }
        let def = AutoLockSchedule.defaultSchedule
        autoLockScheduleCache = def
        return def
    }

    func setAutoLockSchedule(_ schedule: AutoLockSchedule) {
        autoLockScheduleCache = schedule
        if let data = try? JSONEncoder().encode(schedule) {
            prefs.set(data, forKey: autoLockScheduleKey)
        }
        AppLogger.shared.log(.lock, schedule.enabled ? "更新自动锁屏生效时段：\(schedule.formattedRange)" : "已关闭自动锁屏生效时段限制")
        ble.recheckProximityAfterThresholdChange()
        scheduleWebDAVAutoBackupIfNeeded()
        notifyModernUI()
    }

    // MARK: - User Activity Grace, Trusted Audio Devices & False-Lock Advisor

    func userActivityGraceSeconds() -> Int {
        if prefs.object(forKey: userActivityGraceSecondsKey) == nil {
            return UserActivityIdleGuard.defaultGraceSeconds
        }
        return UserActivityIdleGuard.normalizedGraceSeconds(prefs.integer(forKey: userActivityGraceSecondsKey))
    }

    func setUserActivityGraceSeconds(_ seconds: Int) {
        let clamped = UserActivityIdleGuard.normalizedGraceSeconds(seconds)
        prefs.set(clamped, forKey: userActivityGraceSecondsKey)
        scheduleWebDAVAutoBackupIfNeeded()
        notifyModernUI()
    }

    func isTrustedAudioGuardEnabled() -> Bool {
        if prefs.object(forKey: trustedAudioGuardEnabledKey) == nil {
            return !trustedAudioDevices().isEmpty
        }
        return prefs.bool(forKey: trustedAudioGuardEnabledKey)
    }

    func setTrustedAudioGuardEnabled(_ enabled: Bool) {
        prefs.set(enabled, forKey: trustedAudioGuardEnabledKey)
        scheduleWebDAVAutoBackupIfNeeded()
        notifyModernUI()
    }

    func trustedAudioDevices() -> [String] {
        if let cached = trustedAudioDevicesCache { return cached }
        let list = prefs.stringArray(forKey: trustedAudioDevicesKey) ?? []
        trustedAudioDevicesCache = list
        return list
    }

    func addTrustedAudioDevice(_ name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        var list = trustedAudioDevices()
        if !list.contains(where: { $0.caseInsensitiveCompare(trimmed) == .orderedSame }) {
            list.append(trimmed)
            trustedAudioDevicesCache = list
            prefs.set(list, forKey: trustedAudioDevicesKey)
            scheduleWebDAVAutoBackupIfNeeded()
            notifyModernUI()
        }
    }

    func removeTrustedAudioDevice(_ name: String) {
        var list = trustedAudioDevices()
        list.removeAll { $0.caseInsensitiveCompare(name) == .orderedSame }
        trustedAudioDevicesCache = list
        prefs.set(list, forKey: trustedAudioDevicesKey)
        scheduleWebDAVAutoBackupIfNeeded()
        notifyModernUI()
    }

    func toggleTrustedAudioDevice(_ name: String) {
        if trustedAudioDevices().contains(where: { $0.caseInsensitiveCompare(name) == .orderedSame }) {
            removeTrustedAudioDevice(name)
        } else {
            addTrustedAudioDevice(name)
        }
    }

    func activeTrustedAudioDeviceName() -> String? {
        guard isTrustedAudioGuardEnabled() else { return nil }
        let trusted = trustedAudioDevices()
        guard !trusted.isEmpty else { return nil }
        let connected = SystemContextDetector.connectedAudioOutputDeviceNames()
        return connected.first { dev in
            trusted.contains { $0.caseInsensitiveCompare(dev) == .orderedSame }
        }
    }

    func currentFalseLockSuggestion() -> FalseLockSuggestion? {
        guard let scope = falseLockAdvisor.scope, ble.isMonitoring(uuid: scope.device),
              scope == learningScope(for: scope.device) else { return nil }
        return falseLockAdvisor.suggestion(
            now: ProcessInfo.processInfo.systemUptime,
            currentLockRSSI: ble.lockRSSI,
            lockDisabledValue: ble.LOCK_DISABLED
        )
    }

    func applyFalseLockRelaxation() {
        guard let suggestion = currentFalseLockSuggestion() else { return }
        var proposed = currentTuning
        proposed.lock = suggestion.recommendedLockRSSI
        guard applyTuning(proposed, replacing: currentTuning, context: replayContext) else { return }
        AppLogger.shared.log(.lock, "已按误锁建议自动放宽锁屏阈值至 \(suggestion.recommendedLockRSSI) dBm")
        modernUI?.showStatusToast(
            symbol: "slider.horizontal.3",
            isGreen: true,
            title: t("ui_false_lock_applied_toast"),
            subtitle: "\(suggestion.recommendedLockRSSI) dBm"
        )
    }

    func dismissFalseLockSuggestion() {
        falseLockAdvisor.dismiss(at: ProcessInfo.processInfo.systemUptime)
        notifyModernUI()
    }

    private func currentPrePresetSnapshot() -> PrePresetSnapshot {
        PrePresetSnapshot(
            unlockRSSI: ble.unlockRSSI,
            lockRSSI: ble.lockRSSI,
            lockDelay: Int(ble.proximityTimeout),
            signalTimeout: Int(ble.signalTimeout),
            lockOnSignalLoss: ble.lockOnSignalLoss,
            unlockModeRaw: currentProximityUnlockMode().rawValue,
            preventLockWhileActive: prefs.bool(forKey: "preventLockWhileActive"),
            userActivityGraceSeconds: userActivityGraceSeconds(),
            showPreLockCountdown: isPreLockCountdownEnabled(),
            preLockCountdownSeconds: preLockCountdownSeconds()
        )
    }

    private func loadPrePresetSnapshot() -> PrePresetSnapshot? {
        guard let data = prefs.data(forKey: prePresetSnapshotKey) else { return nil }
        return try? JSONDecoder().decode(PrePresetSnapshot.self, from: data)
    }

    private func savePrePresetSnapshot(_ snapshot: PrePresetSnapshot?) {
        if let snapshot = snapshot, let data = try? JSONEncoder().encode(snapshot) {
            prefs.set(data, forKey: prePresetSnapshotKey)
        } else {
            prefs.removeObject(forKey: prePresetSnapshotKey)
        }
    }

    func activeProximityPreset() -> ProximityPreset? {
        ProximityPreset.matching(
            unlockEnabled: ble.unlockRSSI != ble.UNLOCK_DISABLED,
            unlockRSSI: ble.unlockRSSI,
            lockEnabled: ble.lockRSSI != ble.LOCK_DISABLED,
            lockRSSI: ble.lockRSSI,
            lockDelay: Int(ble.proximityTimeout)
        )
    }

    func toggleProximityPreset(_ preset: ProximityPreset) {
        let currentActive = activeProximityPreset()

        // Clicking the already-active preset cancels it and restores prior custom settings.
        if currentActive == preset {
            let saved = loadPrePresetSnapshot()
            let target = saved ?? .standardDefault
            savePrePresetSnapshot(nil)

            suppressAutoBackupScheduling = true
            setUnlockRSSIValue(target.unlockRSSI)
            setLockRSSIValue(target.lockRSSI)
            setLockDelayValue(target.lockDelay)
            if target.lockOnSignalLoss {
                setSignalTimeoutValue(target.signalTimeout)
            } else {
                setSignalLossLockingDisabled()
            }
            if let mode = ProximityUnlockMode(rawValue: target.unlockModeRaw) {
                setProximityUnlockMode(mode)
            }
            setPreventLockWhileActiveValue(target.preventLockWhileActive)
            setUserActivityGraceSeconds(target.userActivityGraceSeconds)
            setPreLockCountdownEnabled(target.showPreLockCountdown)
            setPreLockCountdownSeconds(target.preLockCountdownSeconds)
            suppressAutoBackupScheduling = false

            syncActiveWiFiProfileIfNeeded { p in
                p.unlockRSSI = target.unlockRSSI
                p.lockRSSI = target.lockRSSI
                p.lockDelay = target.lockDelay
                p.unlockModeRaw = target.unlockModeRaw
            }
            scheduleWebDAVAutoBackupIfNeeded()
            notifyModernUI()

            AppLogger.shared.log(.system, "已取消快捷预设，恢复自定义配置（解锁 \(target.unlockRSSI) / 锁屏 \(target.lockRSSI) / 延迟 \(target.lockDelay)s）")
            modernUI?.showStatusToast(
                symbol: "arrow.uturn.backward.circle.fill",
                isGreen: false,
                title: t("ui_preset_canceled_toast"),
                subtitle: saved != nil ? t("ui_preset_restored_custom_subtitle") : t("ui_preset_restored_default_subtitle")
            )
            return
        }

        // Entering a preset from custom settings: snapshot current custom config once.
        // Switching directly between presets keeps the original pre-preset snapshot intact.
        if currentActive == nil {
            savePrePresetSnapshot(currentPrePresetSnapshot())
        }

        suppressAutoBackupScheduling = true
        if preset.unlockEnabled {
            setUnlockRSSIValue(preset.unlockRSSI)
        } else {
            setUnlockRSSIValue(ble.UNLOCK_DISABLED)
        }
        setLockRSSIValue(preset.lockRSSI)
        setLockDelayValue(preset.lockDelay)
        setSignalTimeoutValue(preset.signalTimeout)
        setProximityUnlockMode(preset.unlockMode)
        setPreventLockWhileActiveValue(preset.preventLockWhileActive)
        setUserActivityGraceSeconds(preset.userActivityGraceSeconds)
        setPreLockCountdownEnabled(true)
        setPreLockCountdownSeconds(preset.preLockCountdownSeconds)
        suppressAutoBackupScheduling = false

        syncActiveWiFiProfileIfNeeded { p in
            p.unlockRSSI = preset.unlockEnabled ? preset.unlockRSSI : ble.UNLOCK_DISABLED
            p.lockRSSI = preset.lockRSSI
            p.lockDelay = preset.lockDelay
            p.unlockModeRaw = preset.unlockMode.rawValue
        }
        scheduleWebDAVAutoBackupIfNeeded()
        notifyModernUI()

        let presetName: String
        switch preset {
        case .office: presetName = t("ui_preset_office")
        case .home: presetName = t("ui_preset_home")
        case .highSecurity: presetName = t("ui_preset_high_security")
        }
        AppLogger.shared.log(.system, "已应用快捷场景预设：\(presetName)")
        modernUI?.showStatusToast(
            symbol: "sparkles",
            isGreen: true,
            title: t("ui_preset_applied_toast"),
            subtitle: presetName
        )
    }

    // MARK: - Snooze, Manual-Lock Grace, Mute on Lock & Distance Calibration

    func preLockSnoozeSeconds() -> Int {
        if prefs.object(forKey: preLockSnoozeSecondsKey) == nil { return 60 }
        let raw = prefs.integer(forKey: preLockSnoozeSecondsKey)
        if raw <= 0 { return 0 }
        return max(10, min(3600, raw))
    }

    func setPreLockSnoozeSeconds(_ seconds: Int) {
        let clamped = seconds <= 0 ? 0 : max(10, min(3600, seconds))
        prefs.set(clamped, forKey: preLockSnoozeSecondsKey)
        scheduleWebDAVAutoBackupIfNeeded()
        notifyModernUI()
    }

    func manualLockGraceSeconds() -> Int {
        if prefs.object(forKey: manualLockGraceSecondsKey) == nil { return 15 }
        return max(0, min(300, prefs.integer(forKey: manualLockGraceSecondsKey)))
    }

    func setManualLockGraceSeconds(_ seconds: Int) {
        prefs.set(max(0, min(300, seconds)), forKey: manualLockGraceSecondsKey)
        scheduleWebDAVAutoBackupIfNeeded()
        notifyModernUI()
    }

    func isMuteAudioOnLockEnabled() -> Bool {
        prefs.bool(forKey: muteAudioOnLockKey)
    }

    func setMuteAudioOnLock(_ enabled: Bool) {
        prefs.set(enabled, forKey: muteAudioOnLockKey)
        if !enabled { didMuteAudioOnLock = false }
        scheduleWebDAVAutoBackupIfNeeded()
        notifyModernUI()
    }

    func muteAudioIfConfigured() {
        guard isMuteAudioOnLockEnabled() else { return }
        if SystemAudioController.isMuted() == false {
            if SystemAudioController.setMuted(true) {
                didMuteAudioOnLock = true
                AppLogger.shared.log(.system, "锁屏已自动静音系统音量")
            }
        }
    }

    func restoreAudioMuteIfNeeded() {
        guard didMuteAudioOnLock else { return }
        didMuteAudioOnLock = false
        if SystemAudioController.setMuted(false) {
            AppLogger.shared.log(.system, "解锁已恢复系统音量")
        }
    }

    func strongestMonitoredRSSI() -> Int? {
        ble.monitoredUUIDs.compactMap { displayedRSSI(for: $0) }.max()
    }

    @discardableResult
    func calibrateUnlockThresholdToCurrentRSSI() -> Int? {
        guard let live = strongestMonitoredRSSI() else { return nil }
        let rounded = Int((Double(live) / 5.0).rounded()) * 5
        let clamped = max(-95, min(-30, rounded))
        if ble.lockRSSI != ble.LOCK_DISABLED && clamped < ble.lockRSSI {
            setLockRSSIValue(clamped)
        }
        setUnlockRSSIValue(clamped)
        return clamped
    }

    @discardableResult
    func calibrateLockThresholdToCurrentRSSI() -> Int? {
        guard let live = strongestMonitoredRSSI() else { return nil }
        let rounded = Int((Double(live) / 5.0).rounded()) * 5
        let clamped = max(-95, min(-30, rounded))
        if ble.unlockRSSI != ble.UNLOCK_DISABLED && clamped > ble.unlockRSSI {
            setUnlockRSSIValue(clamped)
        }
        setLockRSSIValue(clamped)
        return clamped
    }

    func buildLockDiagnosticSnapshot() -> LockDiagnosticSnapshot {
        syncAutoLockPauseExpiration()
        let now = ProcessInfo.processInfo.systemUptime
        let idle = SystemContextDetector.secondsSinceLastUserInput()
        let protectWhileActive = prefs.bool(forKey: "preventLockWhileActive")
        let activityGrace = userActivityGraceSeconds()
        let effectiveIdleThreshold = Int(UserActivityIdleGuard.effectiveThreshold(graceSeconds: activityGrace, lockDelay: ble.proximityTimeout))
        let lockEnabled = ble.lockRSSI != ble.LOCK_DISABLED
        let logicText = ble.lockDeviceLogic == .allAway ? t("all_short") : t("any_short")

        let sortedUUIDs = ble.monitoredUUIDs.sorted {
            effectiveDisplayTitle(for: $0).localizedStandardCompare(effectiveDisplayTitle(for: $1)) == .orderedAscending
        }
        var deviceRows: [DeviceLockDiagnostic] = []
        for uuid in sortedUUIDs {
            let state = ble.monitoredStates[uuid]
            let rssi = displayedRSSI(for: uuid)
            let weakSec = state?.evidence.weakDuration(now: now, maxSampleGap: ble.effectiveSampleGap)
            let age = state?.evidence.sampleAge(now: now)
            let weakEnough = state?.evidence.isWeak(now: now, delay: ble.proximityTimeout, maxSampleGap: ble.effectiveSampleGap) ?? false
            let role = deviceRole(for: uuid)
            let baseName = effectiveDisplayTitle(for: uuid)
            let displayName: String
            if let modelSub = ble.devices[uuid]?.displayModelSubtitle(),
               deviceAlias(for: uuid) == nil {
                displayName = "\(baseName) (\(modelSub))"
            } else {
                displayName = baseName
            }
            let statusText: String
            if !role.allowsLock {
                statusText = t("ui_role_unlock_only")
            } else if let r = rssi {
                if weakEnough {
                    statusText = t("ui_diag_dev_away_met")
                } else if r >= ble.lockRSSI {
                    statusText = String(format: t("ui_diag_dev_safe_range"), ble.lockRSSI)
                } else if let w = weakSec {
                    statusText = String(format: t("ui_diag_dev_weak_accum"), Int(w), Int(ble.proximityTimeout))
                } else if let a = age, a > ble.effectiveSampleGap {
                    statusText = String(format: t("ui_diag_dev_gap"), Int(a))
                } else {
                    statusText = t("ui_diag_dev_observing")
                }
            } else {
                statusText = t("not_detected")
            }
            deviceRows.append(DeviceLockDiagnostic(
                id: uuid,
                name: displayName,
                rssi: rssi,
                offset: deviceRSSIOffset(for: uuid),
                role: role,
                presence: state?.presence ?? false,
                weakSeconds: weakSec,
                sampleAge: age,
                isWeakEnough: weakEnough,
                statusText: statusText,
                samples: rssiHistory.samples(for: uuid, now: now, windowSeconds: 60.0)
            ))
        }
        deviceRows.sort { a, b in
            if a.name.count != b.name.count {
                return a.name.count < b.name.count
            }
            let cmp = a.name.localizedStandardCompare(b.name)
            if cmp != .orderedSame {
                return cmp == .orderedAscending
            }
            return a.id.uuidString < b.id.uuidString
        }

        let summary: String
        let isBlocked: Bool
        var blockedAssertionProcess: String? = nil
        let schedule = autoLockSchedule()
        let lockCapableDevices = deviceRows.filter { $0.role.allowsLock }

        if !lockEnabled {
            summary = t("ui_diag_lock_disabled")
            isBlocked = true
        } else if ble.monitoredUUIDs.isEmpty {
            summary = t("ui_diag_no_devices")
            isBlocked = true
        } else if lockCapableDevices.isEmpty {
            summary = t("ui_diag_no_lock_role_devices")
            isBlocked = true
        } else if autoLockPaused {
            let rem = remainingPauseMinutes().map { String(format: t("ui_pause_remaining_mins"), $0) } ?? t("ui_pause_indefinite_short")
            summary = String(format: t("ui_diag_paused"), rem)
            isBlocked = true
        } else if !schedule.isActive(at: Date()) {
            summary = String(format: t("ui_diag_outside_schedule"), schedule.formattedRange)
            isBlocked = true
        } else if now < preLockSnoozeUntil {
            let rem = max(1, Int(ceil(preLockSnoozeUntil - now)))
            summary = String(format: t("ui_diag_snoozed"), rem)
            isBlocked = true
        } else if let ssid = activeTrustedWiFiSSID() {
            summary = String(format: t("ui_diag_trusted_wifi"), ssid)
            isBlocked = true
        } else if let audioDev = activeTrustedAudioDeviceName() {
            summary = String(format: t("ui_diag_trusted_audio"), audioDev)
            isBlocked = true
        } else if let appRule = activeAppLockGuardRule() {
            let modeLabel = appRule.matchMode == .frontmost ? t("ui_app_guard_mode_frontmost") : t("ui_app_guard_mode_running")
            summary = String(format: t("ui_diag_app_guard_blocked"), appRule.appName, modeLabel)
            isBlocked = true
        } else if isPreventLockDuringCallEnabled(), let media = activeCallMediaDescription() {
            summary = String(format: t("ui_diag_call_blocked"), media)
            isBlocked = true
        } else if prefs.bool(forKey: preventLockDuringPresentationKey),
                  let assertion = activeDisplaySleepAssertion() {
            summary = String(format: t("ui_diag_presentation_blocked"), assertion.processName, assertion.assertionName)
            blockedAssertionProcess = assertion.processName
            isBlocked = true
        } else if manualLock {
            summary = t("ui_diag_manual_lock")
            isBlocked = true
        } else if isScreenLocked() {
            summary = t("ui_diag_screen_locked")
            isBlocked = false
        } else if UserActivityIdleGuard.shouldDeferLock(
            enabled: protectWhileActive,
            idleSeconds: idle,
            graceSeconds: activityGrace,
            lockDelay: ble.proximityTimeout
        ) {
            summary = String(format: t("ui_diag_user_active"), Int(idle), effectiveIdleThreshold)
            isBlocked = true
        } else if let reason = ble.automaticLockReason(idleSeconds: idle, protectWhileActive: false) {
            if !ble.shouldLock {
                summary = String(format: t("ui_diag_waiting_presence"), reason.rawValue)
                isBlocked = true
            } else {
                summary = String(format: t("ui_diag_ready_to_lock"), reason.rawValue)
                isBlocked = false
            }
        } else {
            let notWeakCount = lockCapableDevices.filter { !$0.isWeakEnough }.count
            summary = String(format: t("ui_diag_not_satisfied_count"), notWeakCount, lockCapableDevices.count)
            isBlocked = false
        }

        return LockDiagnosticSnapshot(
            summary: summary,
            isBlocked: isBlocked,
            blockedAssertionProcess: blockedAssertionProcess,
            lockEnabled: lockEnabled,
            lockRSSI: ble.lockRSSI,
            unlockRSSI: ble.unlockRSSI,
            lockLogicText: logicText,
            awayDelay: Int(ble.proximityTimeout),
            shouldLockFlag: ble.shouldLock,
            timerRunning: automaticLockTimer != nil,
            idleSeconds: Int(idle),
            devices: deviceRows
        )
    }

    // MARK: - Pre-Lock Countdown & Multi-Script Settings

    func isPreLockCountdownEnabled() -> Bool {
        if prefs.object(forKey: showPreLockCountdownKey) == nil {
            return true
        }
        return prefs.bool(forKey: showPreLockCountdownKey)
    }

    func setPreLockCountdownEnabled(_ enabled: Bool) {
        prefs.set(enabled, forKey: showPreLockCountdownKey)
        if !enabled {
            cancelPreLockCountdownIfNeeded()
        }
        scheduleWebDAVAutoBackupIfNeeded()
        notifyModernUI()
    }

    func preLockCountdownSeconds() -> Int {
        if prefs.object(forKey: preLockCountdownSecondsKey) == nil {
            return 3
        }
        let val = prefs.integer(forKey: preLockCountdownSecondsKey)
        return max(1, min(60, val))
    }

    func setPreLockCountdownSeconds(_ seconds: Int) {
        let clamped = max(1, min(60, seconds))
        prefs.set(clamped, forKey: preLockCountdownSecondsKey)
        scheduleWebDAVAutoBackupIfNeeded()
        notifyModernUI()
    }

    func setPreventLockDuringPresentation(_ enabled: Bool) {
        prefs.set(enabled, forKey: preventLockDuringPresentationKey)
        scheduleWebDAVAutoBackupIfNeeded()
        notifyModernUI()
    }

    func cancelPreLockCountdownIfNeeded() {
        preLockCountdownActive = false
        if let ui = modernUI {
            ui.dismissPreLockCountdown()
        }
    }

}
