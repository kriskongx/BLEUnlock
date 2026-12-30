import Cocoa
import LocalAuthentication
import Security

extension AppDelegate {
    // MARK: - Configuration Backup (JSON Export / Import, excludes Keychain password)

    func buildBackupConfig(excludeSensitiveTokens: Bool = false) -> BLEUnlockBackupConfig {
        var shortcutsMap: [String: Data] = [:]
        for action in HotKeyAction.allCases {
            if let data = prefs.data(forKey: action.rawValue) {
                shortcutsMap[action.rawValue] = data
            }
        }
        let channelsToExport = excludeSensitiveTokens
            ? eventNotificationChannels().map { $0.redactedForBackup() }
            : eventNotificationChannels()
        let scriptsToExport = excludeSensitiveTokens
            ? customScripts().map { item -> CustomScriptItem in
                var copy = item
                copy.customEnv = ""
                return copy
            }
            : customScripts()
        return BLEUnlockBackupConfig(
            unlockRSSI: ble.unlockRSSI,
            lockRSSI: ble.lockRSSI,
            unlockDeviceLogic: String(ble.unlockDeviceLogic.rawValue),
            lockDeviceLogic: String(ble.lockDeviceLogic.rawValue),
            lockDelay: Int(ble.proximityTimeout),
            signalTimeout: Int(ble.signalTimeout),
            lockOnSignalLoss: ble.lockOnSignalLoss,
            thresholdRSSI: ble.thresholdRSSI,
            passiveMode: prefs.bool(forKey: "passiveMode"),
            preventLockWhileActive: prefs.bool(forKey: "preventLockWhileActive"),
            userActivityGraceSeconds: userActivityGraceSeconds(),
            preventLockDuringPresentation: prefs.bool(forKey: preventLockDuringPresentationKey),
            ignoredAssertionProcesses: ignoredAssertionProcesses(),
            preventLockDuringCall: isPreventLockDuringCallEnabled(),
            trustedAudioGuardEnabled: isTrustedAudioGuardEnabled(),
            trustedAudioDevices: trustedAudioDevices(),
            showPreLockCountdown: isPreLockCountdownEnabled(),
            preLockCountdownSeconds: preLockCountdownSeconds(),
            preLockSnoozeSeconds: preLockSnoozeSeconds(),
            manualLockGraceSeconds: manualLockGraceSeconds(),
            wakeOnProximity: prefs.bool(forKey: "wakeOnProximity"),
            wakeWithoutUnlocking: prefs.bool(forKey: "wakeWithoutUnlocking"),
            triggerWatchUnlock: prefs.bool(forKey: "triggerWatchUnlock"),
            adaptiveUnlockFallback: prefs.bool(forKey: adaptiveUnlockFallbackKey),
            adaptiveWatchFallbackSeconds: adaptiveWatchFallbackSeconds(),
            pauseNowPlaying: prefs.bool(forKey: "pauseItunes"),
            enabledMediaApps: ManagedMediaApp.allCases.filter { enabledMediaApps().contains($0) }.map(\.rawValue),
            muteAudioOnLock: isMuteAudioOnLockEnabled(),
            useScreensaver: prefs.bool(forKey: "screensaver"),
            sleepDisplay: prefs.bool(forKey: "sleepDisplay"),
            trustedWiFiSSIDs: trustedWiFiSSIDs(),
            autoLockSchedule: autoLockSchedule(),
            customScriptEnabled: isCustomScriptEnabled(),
            customScriptsData: try? JSONEncoder().encode(scriptsToExport),
            notifyOnScriptFailure: isNotifyOnScriptFailureEnabled(),
            notifyOnScriptSuccess: isNotifyOnScriptSuccessEnabled(),
            eventNotificationsEnabled: isEventNotificationsEnabled(),
            eventNotificationChannelsData: try? JSONEncoder().encode(channelsToExport),
            notificationQuietHours: notificationQuietHours(),
            notificationTemplate: notificationTemplate(),
            intrudedOnlyWhenAway: isIntrudedOnlyWhenAwayEnabled(),
            wifiProfilesData: try? JSONEncoder().encode(wifiProfiles()),
            appLockGuardRulesData: try? JSONEncoder().encode(appLockGuardRules()),
            intruderSnapshotEnabled: isIntruderSnapshotEnabled(),
            intruderSnapshotSendToNotifications: isIntruderSnapshotSendToNotificationsEnabled(),
            antiTamperPlayAlarmSound: isAntiTamperPlayAlarmSoundEnabled(),
            antiTamperRelockOnIntruder: isAntiTamperRelockOnIntruderEnabled(),
            powerUnplugAlertEnabled: isPowerUnplugAlertEnabled(),
            returnBriefSettings: returnBriefs.settings,
            weeklyReportConfig: excludeSensitiveTokens ? weeklyReportConfig().redactedForBackup() : weeklyReportConfig(),
            externalStatusExportEnabled: isExternalStatusExportEnabled(),
            sanitizedSensitiveTokens: excludeSensitiveTokens,
            defaultPausePreset: defaultPausePreset().rawValue,
            menuBarDisplayStyle: menuBarDisplayStyle().rawValue,
            showInDock: prefs.bool(forKey: "showInDock"),
            autoCheckUpdates: automaticUpdateChecksEnabled(),
            topQuickActionsData: try? JSONEncoder().encode(loadQuickActions()),
            deviceAliases: loadDeviceAliases(),
            deviceRSSIOffsets: loadDeviceRSSIOffsets(),
            deviceRoles: loadDeviceRoles(),
            shortcutsData: shortcutsMap
        )
    }

    func applyBackupConfig(_ cfg: BLEUnlockBackupConfig, keepLocalDevices: Bool = false) {
        suppressAutoBackupScheduling = true
        defer { suppressAutoBackupScheduling = false }

        setUnlockRSSIValue(cfg.unlockRSSI)
        setLockRSSIValue(cfg.lockRSSI)
        if let raw = Int(cfg.unlockDeviceLogic), let logic = UnlockDeviceLogic(rawValue: raw) {
            setUnlockDeviceLogicValue(logic)
        }
        if let raw = Int(cfg.lockDeviceLogic), let logic = LockDeviceLogic(rawValue: raw) {
            setLockDeviceLogicValue(logic)
        }
        setLockDelayValue(cfg.lockDelay)
        if cfg.lockOnSignalLoss {
            setSignalTimeoutValue(cfg.signalTimeout)
        } else {
            setSignalLossLockingDisabled()
        }
        setThresholdRSSIValue(cfg.thresholdRSSI)
        setPassiveModeValue(cfg.passiveMode)

        setPreventLockWhileActiveValue(cfg.preventLockWhileActive)
        if let grace = cfg.userActivityGraceSeconds {
            setUserActivityGraceSeconds(grace)
        }
        setPreventLockDuringPresentation(cfg.preventLockDuringPresentation)
        ignoredAssertionProcessesCache = cfg.ignoredAssertionProcesses
        prefs.set(cfg.ignoredAssertionProcesses, forKey: ignoredAssertionProcessesKey)
        setPreventLockDuringCall(cfg.preventLockDuringCall)
        if let audioList = cfg.trustedAudioDevices {
            trustedAudioDevicesCache = audioList
            prefs.set(audioList, forKey: trustedAudioDevicesKey)
        }
        if let audioEnabled = cfg.trustedAudioGuardEnabled {
            setTrustedAudioGuardEnabled(audioEnabled)
        }
        setPreLockCountdownEnabled(cfg.showPreLockCountdown)
        setPreLockCountdownSeconds(cfg.preLockCountdownSeconds)
        setPreLockSnoozeSeconds(cfg.preLockSnoozeSeconds)
        setManualLockGraceSeconds(cfg.manualLockGraceSeconds)
        setWakeOnProximityValue(cfg.wakeOnProximity)
        setWakeWithoutUnlockingValue(cfg.wakeWithoutUnlocking)
        setTriggerWatchUnlockValue(cfg.triggerWatchUnlock)
        setAdaptiveUnlockFallbackValue(cfg.adaptiveUnlockFallback ?? false)
        if let fallbackSec = cfg.adaptiveWatchFallbackSeconds {
            setAdaptiveWatchFallbackSeconds(fallbackSec)
        }
        setPauseNowPlayingValue(cfg.pauseNowPlaying)
        if let mediaRaw = cfg.enabledMediaApps {
            setEnabledMediaApps(Set(mediaRaw.compactMap { ManagedMediaApp(rawValue: $0) }))
        }
        setMuteAudioOnLock(cfg.muteAudioOnLock)
        setUseScreensaverValue(cfg.useScreensaver)
        setSleepDisplayValue(cfg.sleepDisplay)

        trustedWiFiCache = cfg.trustedWiFiSSIDs
        prefs.set(cfg.trustedWiFiSSIDs, forKey: trustedWiFiSSIDsKey)
        setAutoLockSchedule(cfg.autoLockSchedule)

        setCustomScriptEnabled(cfg.customScriptEnabled)
        let isSanitizedImport = cfg.sanitizedSensitiveTokens == true
        if let data = cfg.customScriptsData,
           var items = try? JSONDecoder().decode([CustomScriptItem].self, from: data) {
            if isSanitizedImport {
                let existingByID = Dictionary(uniqueKeysWithValues: customScripts().map { ($0.id, $0) })
                for idx in items.indices where items[idx].customEnv.isEmpty {
                    if let existing = existingByID[items[idx].id], !existing.customEnv.isEmpty {
                        items[idx].customEnv = existing.customEnv
                    }
                }
            }
            saveCustomScripts(items)
        }
        if let notifyFail = cfg.notifyOnScriptFailure {
            setNotifyOnScriptFailureEnabled(notifyFail)
        }
        if let notifySuccess = cfg.notifyOnScriptSuccess {
            setNotifyOnScriptSuccessEnabled(notifySuccess)
        }
        if let notifEnabled = cfg.eventNotificationsEnabled {
            setEventNotificationsEnabled(notifEnabled)
        }
        if let data = cfg.eventNotificationChannelsData,
           var channels = try? JSONDecoder().decode([EventNotificationChannel].self, from: data) {
            if isSanitizedImport {
                let existingByID = Dictionary(uniqueKeysWithValues: eventNotificationChannels().map { ($0.id, $0) })
                for idx in channels.indices {
                    guard let existing = existingByID[channels[idx].id] else { continue }
                    if channels[idx].tokenOrKey.isEmpty && !existing.tokenOrKey.isEmpty {
                        channels[idx].tokenOrKey = existing.tokenOrKey
                    }
                    if channels[idx].endpointURL.contains("<redacted>") && !existing.endpointURL.isEmpty {
                        channels[idx].endpointURL = existing.endpointURL
                    }
                }
            }
            saveEventNotificationChannels(channels)
        }
        if let qh = cfg.notificationQuietHours {
            setNotificationQuietHours(qh)
        }
        if let tpl = cfg.notificationTemplate {
            setNotificationTemplate(tpl)
        }
        if let intrudedAway = cfg.intrudedOnlyWhenAway {
            setIntrudedOnlyWhenAwayEnabled(intrudedAway)
        }
        if let data = cfg.wifiProfilesData,
           let profiles = try? JSONDecoder().decode([WiFiProfile].self, from: data) {
            saveWiFiProfiles(profiles)
        }
        if let data = cfg.appLockGuardRulesData,
           let rules = try? JSONDecoder().decode([AppLockGuardRule].self, from: data) {
            saveAppLockGuardRules(rules)
        }
        if let snap = cfg.intruderSnapshotEnabled {
            setIntruderSnapshotEnabled(snap)
        }
        if let snapPush = cfg.intruderSnapshotSendToNotifications {
            setIntruderSnapshotSendToNotificationsEnabled(snapPush)
        }
        if let alarm = cfg.antiTamperPlayAlarmSound {
            setAntiTamperPlayAlarmSound(alarm)
        }
        if let relock = cfg.antiTamperRelockOnIntruder {
            setAntiTamperRelockOnIntruder(relock)
        }
        if let unplug = cfg.powerUnplugAlertEnabled {
            setPowerUnplugAlertEnabled(unplug)
        }
        if let options = cfg.returnBriefSettings {
            configureReturnBriefs(options)
        }
        if var weekly = cfg.weeklyReportConfig {
            if isSanitizedImport && weekly.ai.apiKey.isEmpty {
                let existingKey = weeklyReportConfig().ai.apiKey
                if !existingKey.isEmpty {
                    weekly.ai.apiKey = existingKey
                }
            }
            saveWeeklyReportConfig(weekly)
        }
        if let extStatus = cfg.externalStatusExportEnabled {
            setExternalStatusExportEnabled(extStatus)
        }
        if let preset = PausePreset(rawValue: cfg.defaultPausePreset) {
            setDefaultPausePreset(preset)
        }
        if let style = MenuBarDisplayStyle(rawValue: cfg.menuBarDisplayStyle) {
            setMenuBarDisplayStyle(style)
        }
        setShowInDockValue(cfg.showInDock)
        setAutomaticUpdateChecksValue(cfg.autoCheckUpdates)
        if let data = cfg.topQuickActionsData,
           let actions = try? JSONDecoder().decode([QuickActionConfig].self, from: data) {
            saveQuickActions(actions)
        }

        if !keepLocalDevices {
            deviceAliasesCache = cfg.deviceAliases
            prefs.set(cfg.deviceAliases, forKey: deviceAliasesKey)
            deviceRSSIOffsetsCache = cfg.deviceRSSIOffsets
            prefs.set(cfg.deviceRSSIOffsets, forKey: deviceRSSIOffsetsKey)
            deviceRolesCache = cfg.deviceRoles
            prefs.set(cfg.deviceRoles, forKey: deviceRolesKey)
        }

        for action in HotKeyAction.allCases {
            if let data = cfg.shortcutsData[action.rawValue],
               let combo = try? JSONDecoder().decode(KeyCombo.self, from: data) {
                hotKeyManager.setCombo(combo, for: action)
            } else {
                hotKeyManager.setCombo(nil, for: action)
            }
        }
        prefs.removeObject(forKey: prePresetSnapshotKey)
        falseLockAdvisor.reset()
        startReplaySegment()
        lastAutoLockScope = nil
        tuningUndo = nil
        ble.recheckProximityAfterThresholdChange()
        updateStatusBarAppearance()
        notifyModernUI()
        AppLogger.shared.log(.system, "已成功导入配置备份")
    }

    func resetToFactoryDefaults(clearKeychain: Bool) {
        suppressAutoBackupScheduling = true
        defer { suppressAutoBackupScheduling = false }

        webDAVAutoBackupWorkItem?.cancel()
        webDAVAutoBackupWorkItem = nil
        stopAllRunningScripts()
        cancelPendingScreenLock()
        automaticLockRetryAfter = 0
        cancelPreLockCountdownIfNeeded()
        cancelAutomaticLockChecks()
        if autoLockPaused {
            resumeAutoLock()
        }
        restoreAudioMuteIfNeeded()

        for action in HotKeyAction.allCases {
            hotKeyManager.setCombo(nil, for: action)
        }
        hotKeyManager.unregisterAll()

        if let domain = Bundle.main.bundleIdentifier {
            prefs.removePersistentDomain(forName: domain)
            prefs.synchronize()
        }

        // Clear all in-memory caches and transient states
        deviceAliasesCache = nil
        deviceCachedNamesCache = nil
        deviceCachedModelsCache = nil
        clearRecentDevices()
        deviceRSSIOffsetsCache = nil
        deviceRolesCache = nil
        ignoredAssertionProcessesCache = nil
        trustedAudioDevicesCache = nil
        enabledMediaAppsCache = nil
        falseLockAdvisor.reset()
        signalLearning = SignalLearningStore()
        lastAutoLockScope = nil
        tuningUndo = nil
        lastAutoLockAt = 0
        lastAutoLockRSSI = nil
        autoLockScheduleCache = nil
        trustedWiFiCache = nil
        customScriptsCache = nil
        eventNotificationChannelsCache = nil
        notificationQuietHoursCache = nil
        notificationTemplateCache = nil
        wifiProfilesCache = nil
        appLockGuardRulesCache = nil
        lastExportedExternalStatus = nil
        intruderSnapshotCountCache = nil
        activeWiFiProfileID = nil
        activeWiFiProfileName = nil
        activeWiFiProfileSnapshot = nil
        manualProfileOverrideID = nil
        suppressedAutoProfileSSID = nil
        suppressedAutoProfileID = nil
        autoLockPausedByWiFiProfile = false
        wifiProfileTimer?.invalidate()
        wifiProfileTimer = nil
        stopWeeklyReportScheduler()
        weeklyReportConfigCache = nil
        weeklyReportHistoryCache = nil
        weeklyReportScheduledRunInFlight = false
        localSyncLastBackupCache = nil
        quickActionsCache = nil
        notificationLastStatuses.removeAll()
        scriptLastTriggerUptime.removeAll()
        rssiHistory.prune(keeping: [])
        preLockSnoozeUntil = 0
        manualLockGraceUntil = 0
        lastWatchUnlockTriggerAt = 0
        lastRSSI = nil

        // Reset BLE engine parameters & monitored device list to factory defaults
        ble.unlockRSSI = -50
        ble.lockRSSI = -60
        ble.unlockDeviceLogic = .anyClose
        ble.lockDeviceLogic = .allAway
        ble.proximityTimeout = 5
        ble.signalTimeout = 60
        ble.lockOnSignalLoss = true
        ble.thresholdRSSI = -70
        monitorDevices(uuids: Set<UUID>())

        clearActivityHistory()
        resetReturnBriefs()
        returnBriefs.configure(ReturnBriefSettings())
        clearScriptExecutionHistory()
        clearNotificationDeliveryHistory()
        clearPendingUpdate()
        setLaunchAtLoginValue(false)

        if clearKeychain {
            deleteStoredPassword()
            deleteWebDAVPassword()
            deleteBackupEncryptionPassphrase()
        }

        if let ui = modernUI {
            ui.closeSecondaryConfigWindows()
            ui.showStatusToast(
                symbol: "arrow.counterclockwise.circle.fill",
                isGreen: true,
                title: t("ui_factory_reset_done_title"),
                subtitle: clearKeychain ? t("ui_factory_reset_done_with_keychain") : t("ui_factory_reset_done_subtitle")
            )
        }

        applyDockIconVisibility()
        updateStatusBarAppearance()
        notifyModernUI()
        AppLogger.shared.log(.system, "已恢复出厂默认设置（clearKeychain=\(clearKeychain)）")
    }

    private func encodeBackupPayload(encrypt: Bool, passphrase: String?, excludeSensitiveTokens: Bool) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        let rawJSON = try encoder.encode(buildBackupConfig(excludeSensitiveTokens: excludeSensitiveTokens))
        if encrypt {
            let effectivePass = (passphrase?.isEmpty == false ? passphrase : fetchBackupEncryptionPassphrase()) ?? ""
            return try BackupCrypto.encrypt(rawJSON, passphrase: effectivePass)
        }
        return rawJSON
    }

    func decodeBackupPayload(_ data: Data, passphrase: String?) throws -> BLEUnlockBackupConfig {
        let jsonData: Data
        if BackupCrypto.isEncryptedEnvelope(data) {
            let effectivePass = (passphrase?.isEmpty == false ? passphrase : fetchBackupEncryptionPassphrase()) ?? ""
            jsonData = try BackupCrypto.decrypt(data, passphrase: effectivePass)
        } else {
            jsonData = data
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode(BLEUnlockBackupConfig.self, from: jsonData)
    }

    private func promptPassphraseModal(title: String, message: String) -> String? {
        let alert = NSAlert()
        alert.alertStyle = .informational
        alert.messageText = title
        alert.informativeText = message
        let input = NSSecureTextField(frame: NSRect(x: 0, y: 0, width: 260, height: 24))
        input.placeholderString = t("ui_backup_crypto_pass_placeholder")
        alert.accessoryView = input
        alert.addButton(withTitle: t("ok"))
        alert.addButton(withTitle: t("cancel"))
        NSApp.activate(ignoringOtherApps: true)
        alert.window.initialFirstResponder = input
        guard alert.runModal() == .alertFirstButtonReturn else { return nil }
        return input.stringValue
    }

    func exportConfigurationJSON() {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "BLEUnlock-config.json"
        panel.title = t("ui_export_config")

        let accessory = NSStackView()
        accessory.orientation = .vertical
        accessory.alignment = .leading
        accessory.spacing = 6
        accessory.edgeInsets = NSEdgeInsets(top: 8, left: 12, bottom: 8, right: 12)

        let excludeTokensBox = NSButton(checkboxWithTitle: t("ui_webdav_exclude_tokens"), target: nil, action: nil)
        excludeTokensBox.state = .off
        accessory.addArrangedSubview(excludeTokensBox)

        let hasCryptoPass = hasBackupEncryptionPassphrase()
        let encryptBox = NSButton(checkboxWithTitle: t("ui_webdav_encrypt_backup"), target: nil, action: nil)
        encryptBox.state = .off
        if hasCryptoPass {
            accessory.addArrangedSubview(encryptBox)
        }
        accessory.frame = NSRect(x: 0, y: 0, width: 320, height: hasCryptoPass ? 56 : 32)
        panel.accessoryView = accessory

        NSApp.activate(ignoringOtherApps: true)
        guard panel.runModal() == .OK, let url = panel.url else { return }

        do {
            let data = try encodeBackupPayload(
                encrypt: hasCryptoPass && encryptBox.state == .on,
                passphrase: nil,
                excludeSensitiveTokens: excludeTokensBox.state == .on
            )
            try data.write(to: url, options: .atomic)
            AppLogger.shared.log(.system, "已导出配置备份：\(url.lastPathComponent)")
            infoModal(t("ui_export_config_ok"))
        } catch {
            errorModal(t("ui_export_failed"), info: error.localizedDescription)
        }
    }

    func importConfigurationJSON() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.title = t("ui_import_config")
        NSApp.activate(ignoringOtherApps: true)
        guard panel.runModal() == .OK, let url = panel.url else { return }

        do {
            let data = try Data(contentsOf: url)
            let config: BLEUnlockBackupConfig
            if BackupCrypto.isEncryptedEnvelope(data) {
                if let storedPass = fetchBackupEncryptionPassphrase(),
                   let decoded = try? decodeBackupPayload(data, passphrase: storedPass) {
                    config = decoded
                } else {
                    guard let entered = promptPassphraseModal(
                        title: t("ui_backup_decrypt_prompt_title"),
                        message: t("ui_backup_decrypt_prompt_msg")
                    ) else { return }
                    config = try decodeBackupPayload(data, passphrase: entered)
                }
            } else {
                config = try decodeBackupPayload(data, passphrase: nil)
            }
            let diffs = BackupDiffBuilder.diff(current: buildBackupConfig(), incoming: config)
            if let ui = modernUI {
                ui.openBackupDiffConfirmDialog(
                    sourceLabel: url.lastPathComponent,
                    diffs: diffs,
                    onConfirm: { [weak self] keepLocalDevices in
                        self?.applyBackupConfig(config, keepLocalDevices: keepLocalDevices)
                        ui.showStatusToast(
                            symbol: "checkmark.circle.fill",
                            isGreen: true,
                            title: t("ui_import_config_ok"),
                            subtitle: url.lastPathComponent
                        )
                    }
                )
            } else {
                applyBackupConfig(config)
                infoModal(t("ui_import_config_ok"))
            }
        } catch {
            errorModal(t("ui_import_failed"), info: error.localizedDescription)
        }
    }

    // MARK: - WebDAV Cloud Backup & Keychain Credentials

    private func backupCryptoKeychainQuery() -> [String: Any] {
        [
            String(kSecClass): kSecClassGenericPassword,
            String(kSecAttrAccount): NSUserName(),
            String(kSecAttrService): currentKeychainServiceIdentifier() + ".backupCrypto",
        ]
    }

    private func probeBackupEncryptionPassphrasePresence() -> Bool {
        var query = backupCryptoKeychainQuery()
        query[String(kSecReturnAttributes)] = kCFBooleanTrue!
        query[String(kSecMatchLimit)] = kSecMatchLimitOne
        let context = LAContext()
        context.interactionNotAllowed = true
        query[String(kSecUseAuthenticationContext)] = context
        return SecItemCopyMatching(query as CFDictionary, nil) == errSecSuccess
    }

    func hasBackupEncryptionPassphrase() -> Bool {
        if Thread.isMainThread {
            return keychainBackupPassphrasePresence
        }
        return probeBackupEncryptionPassphrasePresence()
    }

    func refreshBackupEncryptionPassphrasePresence() {
        DispatchQueue.global(qos: .utility).async { [weak self] in
            guard let self = self else { return }
            let present = self.probeBackupEncryptionPassphrasePresence()
            DispatchQueue.main.async { [weak self] in
                guard let self = self else { return }
                self.keychainBackupPassphrasePresence = present
                self.keychainBackupPassphrasePresenceKnown = true
                self.notifyModernUI()
            }
        }
    }

    func fetchBackupEncryptionPassphrase(allowInteraction: Bool = true) -> String? {
        if let cached = backupCryptoPassphraseCache {
            return cached
        }
        var query = backupCryptoKeychainQuery()
        query[String(kSecReturnData)] = kCFBooleanTrue!
        query[String(kSecMatchLimit)] = kSecMatchLimitOne
        if !allowInteraction {
            let context = LAContext()
            context.interactionNotAllowed = true
            query[String(kSecUseAuthenticationContext)] = context
        }
        var result: AnyObject?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data,
              let value = String(data: data, encoding: .utf8) else {
            return nil
        }
        backupCryptoPassphraseCache = value
        return value
    }

    func storeBackupEncryptionPassphrase(_ passphrase: String) {
        let trimmed = passphrase.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let data = trimmed.data(using: .utf8) else { return }
        SecItemDelete(backupCryptoKeychainQuery() as CFDictionary)
        var query = backupCryptoKeychainQuery()
        query[String(kSecAttrLabel)] = "BLEUnlock Backup Passphrase"
        query[String(kSecAttrAccessible)] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        query[String(kSecValueData)] = data
        if SecItemAdd(query as CFDictionary, nil) == errSecSuccess {
            backupCryptoPassphraseCache = trimmed
            keychainBackupPassphrasePresence = true
            keychainBackupPassphrasePresenceKnown = true
        }
    }

    func deleteBackupEncryptionPassphrase() {
        backupCryptoPassphraseCache = nil
        SecItemDelete(backupCryptoKeychainQuery() as CFDictionary)
        keychainBackupPassphrasePresence = false
        keychainBackupPassphrasePresenceKnown = true
    }

    func scheduleWebDAVAutoBackupIfNeeded() {
        guard !suppressAutoBackupScheduling else { return }
        let cfg = webDAVConfig()
        let webdavReady = cfg.autoBackupEnabled && !cfg.serverURL.isEmpty
        let localSyncReady = isLocalSyncAutoBackupEnabled() && !localSyncBackupFolderPath().isEmpty
        guard webdavReady || localSyncReady else { return }
        webDAVAutoBackupWorkItem?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self = self else { return }
            if self.isLocalSyncAutoBackupEnabled() && !self.localSyncBackupFolderPath().isEmpty {
                self.backupToLocalSyncFolder(silent: true)
            }
            let latestCfg = self.webDAVConfig()
            guard latestCfg.autoBackupEnabled, !latestCfg.serverURL.isEmpty else { return }
            // Avoid triggering a hidden Keychain UI prompt while the screen is locked.
            if self.isScreenLocked() {
                if self.webDAVPasswordCache == nil && self.hasWebDAVPassword() && self.fetchWebDAVPassword(allowInteraction: false) == nil {
                    AppLogger.shared.log(.system, "锁屏状态下暂缓 WebDAV 自动备份（钥匙串密码待桌面授权）", dedupWindow: 30)
                    return
                }
                if latestCfg.encryptBackup && self.backupCryptoPassphraseCache == nil && self.fetchBackupEncryptionPassphrase(allowInteraction: false) == nil {
                    AppLogger.shared.log(.system, "锁屏状态下暂缓 WebDAV 加密备份（加密口令待桌面授权）", dedupWindow: 30)
                    return
                }
            }
            self.uploadBackupToWebDAV(config: latestCfg, passwordInput: "", passphraseInput: "") { result in
                if case .failure(let err) = result {
                    self.recordBriefEvent(.uploadFailed)
                    AppLogger.shared.log(.system, "WebDAV 自动备份失败：\(err.localizedDescription)")
                } else {
                    self.recordBriefEvent(.uploadSaved)
                    AppLogger.shared.log(.system, "WebDAV 自动备份完成")
                }
            }
        }
        webDAVAutoBackupWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 20.0, execute: work)
    }

    // MARK: - iCloud Drive / Local Sync Folder Backup

    func defaultICloudDriveDirectory() -> URL? {
        let base = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Mobile Documents/com~apple~CloudDocs", isDirectory: true)
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: base.path, isDirectory: &isDir), isDir.boolValue else {
            return nil
        }
        return base.appendingPathComponent("BLEUnlock", isDirectory: true)
    }

    func localSyncBackupFolderPath() -> String {
        prefs.string(forKey: localSyncBackupFolderPathKey)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    }

    func setLocalSyncBackupFolderPath(_ path: String) {
        let trimmed = path.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            prefs.removeObject(forKey: localSyncBackupFolderPathKey)
            prefs.removeObject(forKey: localSyncLastBackupAtKey)
        } else {
            let previous = localSyncBackupFolderPath()
            prefs.set(trimmed, forKey: localSyncBackupFolderPathKey)
            if previous != trimmed {
                prefs.removeObject(forKey: localSyncLastBackupAtKey)
            }
        }
        localSyncLastBackupCache = nil
        notifyModernUI()
    }

    func localSyncLastBackupDate() -> Date? {
        let folderPath = localSyncBackupFolderPath()
        guard !folderPath.isEmpty else { return nil }
        if let cached = localSyncLastBackupCache, cached.path == folderPath {
            return cached.date
        }
        let ts = prefs.double(forKey: localSyncLastBackupAtKey)
        if ts > 0 {
            let date = Date(timeIntervalSince1970: ts)
            localSyncLastBackupCache = (folderPath, date)
            return date
        }
        // Fallback once to existing backup file's modification date so pre-existing backups display immediately.
        let fileURL = URL(fileURLWithPath: folderPath, isDirectory: true)
            .appendingPathComponent("BLEUnlock-config.json")
        let modDate = (try? FileManager.default.attributesOfItem(atPath: fileURL.path))?[.modificationDate] as? Date
        localSyncLastBackupCache = (folderPath, modDate)
        return modDate
    }

    func isLocalSyncAutoBackupEnabled() -> Bool {
        prefs.bool(forKey: localSyncAutoBackupEnabledKey)
    }

    func setLocalSyncAutoBackupEnabled(_ enabled: Bool) {
        prefs.set(enabled, forKey: localSyncAutoBackupEnabledKey)
        if enabled && localSyncBackupFolderPath().isEmpty, let icloud = defaultICloudDriveDirectory() {
            setLocalSyncBackupFolderPath(icloud.path)
        }
        if enabled {
            scheduleWebDAVAutoBackupIfNeeded()
        }
        notifyModernUI()
    }

    func chooseLocalSyncBackupFolder() {
        let panel = NSOpenPanel()
        panel.title = t("ui_icloud_sync_choose_title")
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        if !localSyncBackupFolderPath().isEmpty {
            panel.directoryURL = URL(fileURLWithPath: localSyncBackupFolderPath(), isDirectory: true)
        } else if let icloud = defaultICloudDriveDirectory() {
            panel.directoryURL = icloud.deletingLastPathComponent()
        }
        NSApp.activate(ignoringOtherApps: true)
        guard panel.runModal() == .OK, let url = panel.url else { return }
        setLocalSyncBackupFolderPath(url.path)
        if isLocalSyncAutoBackupEnabled() {
            backupToLocalSyncFolder(silent: false)
        }
    }

    func backupToLocalSyncFolder(silent: Bool) {
        var folderPath = localSyncBackupFolderPath()
        if folderPath.isEmpty, let icloud = defaultICloudDriveDirectory() {
            folderPath = icloud.path
            setLocalSyncBackupFolderPath(folderPath)
        }
        guard !folderPath.isEmpty else {
            if !silent { chooseLocalSyncBackupFolder() }
            return
        }

        let dirURL = URL(fileURLWithPath: folderPath, isDirectory: true)
        let fileURL = dirURL.appendingPathComponent("BLEUnlock-config.json")
        do {
            try FileManager.default.createDirectory(at: dirURL, withIntermediateDirectories: true)
            let cfg = webDAVConfig()
            let passphrase: String? = cfg.encryptBackup
                ? fetchBackupEncryptionPassphrase(allowInteraction: !silent && !isScreenLocked())
                : nil
            if cfg.encryptBackup && passphrase == nil {
                // Never silently downgrade an encrypted backup to plaintext on disk.
                AppLogger.shared.log(.system, "跳过同步目录加密备份：未能读取加密口令（已阻止明文降级写入）", dedupWindow: 30)
                if !silent {
                    errorModal(t("ui_export_failed"), info: BackupCryptoError.emptyPassphrase.localizedDescription)
                }
                return
            }
            let payload = try encodeBackupPayload(
                encrypt: cfg.encryptBackup,
                passphrase: passphrase,
                excludeSensitiveTokens: cfg.excludeSensitiveTokens
            )
            try payload.write(to: fileURL, options: .atomic)
            let now = Date()
            prefs.set(now.timeIntervalSince1970, forKey: localSyncLastBackupAtKey)
            localSyncLastBackupCache = (folderPath, now)
            if silent { recordBriefEvent(.backupSaved) }
            AppLogger.shared.log(.system, "同步目录备份完成：\(fileURL.lastPathComponent)")
            notifyModernUI()
            if !silent {
                modernUI?.showStatusToast(
                    symbol: "icloud.and.arrow.up.fill",
                    isGreen: true,
                    title: t("ui_icloud_sync_backup_ok"),
                    subtitle: dirURL.lastPathComponent
                )
            }
        } catch {
            if silent { recordBriefEvent(.backupFailed) }
            AppLogger.shared.log(.system, "同步目录备份失败：\(error.localizedDescription)")
            if !silent {
                errorModal(t("ui_export_failed"), info: error.localizedDescription)
            }
        }
    }

    func restoreFromLocalSyncFolder() {
        let folderPath = localSyncBackupFolderPath()
        guard !folderPath.isEmpty else {
            chooseLocalSyncBackupFolder()
            return
        }
        let fileURL = URL(fileURLWithPath: folderPath, isDirectory: true)
            .appendingPathComponent("BLEUnlock-config.json")
        guard FileManager.default.fileExists(atPath: fileURL.path) else {
            errorModal(t("ui_import_failed"), info: t("ui_icloud_sync_file_missing"))
            return
        }

        do {
            let data = try Data(contentsOf: fileURL)
            let config: BLEUnlockBackupConfig
            if BackupCrypto.isEncryptedEnvelope(data) {
                if let storedPass = fetchBackupEncryptionPassphrase(),
                   let decoded = try? decodeBackupPayload(data, passphrase: storedPass) {
                    config = decoded
                } else {
                    guard let entered = promptPassphraseModal(
                        title: t("ui_backup_decrypt_prompt_title"),
                        message: t("ui_backup_decrypt_prompt_msg")
                    ) else { return }
                    config = try decodeBackupPayload(data, passphrase: entered)
                }
            } else {
                config = try decodeBackupPayload(data, passphrase: nil)
            }
            let diffs = BackupDiffBuilder.diff(current: buildBackupConfig(), incoming: config)
            if let ui = modernUI {
                ui.openBackupDiffConfirmDialog(
                    sourceLabel: fileURL.lastPathComponent,
                    diffs: diffs,
                    onConfirm: { [weak self] keepLocalDevices in
                        self?.applyBackupConfig(config, keepLocalDevices: keepLocalDevices)
                        ui.showStatusToast(
                            symbol: "checkmark.circle.fill",
                            isGreen: true,
                            title: t("ui_import_config_ok"),
                            subtitle: fileURL.deletingLastPathComponent().lastPathComponent
                        )
                    }
                )
            } else {
                applyBackupConfig(config)
            }
        } catch {
            errorModal(t("ui_import_failed"), info: error.localizedDescription)
        }
    }

    private func webDAVKeychainServiceIdentifier() -> String {
        currentKeychainServiceIdentifier() + ".webdav"
    }

    private func webDAVKeychainQuery() -> [String: Any] {
        [
            String(kSecClass): kSecClassGenericPassword,
            String(kSecAttrAccount): NSUserName(),
            String(kSecAttrService): webDAVKeychainServiceIdentifier(),
        ]
    }

    private func probeWebDAVPasswordPresence() -> Bool {
        var query = webDAVKeychainQuery()
        query[String(kSecReturnAttributes)] = kCFBooleanTrue!
        query[String(kSecMatchLimit)] = kSecMatchLimitOne
        let context = LAContext()
        context.interactionNotAllowed = true
        query[String(kSecUseAuthenticationContext)] = context
        return SecItemCopyMatching(query as CFDictionary, nil) == errSecSuccess
    }

    func hasWebDAVPassword() -> Bool {
        if Thread.isMainThread {
            return keychainWebDAVPasswordPresence
        }
        return probeWebDAVPasswordPresence()
    }

    func refreshWebDAVPasswordPresence() {
        DispatchQueue.global(qos: .utility).async { [weak self] in
            guard let self = self else { return }
            let present = self.probeWebDAVPasswordPresence()
            DispatchQueue.main.async { [weak self] in
                guard let self = self else { return }
                self.keychainWebDAVPasswordPresence = present
                self.keychainWebDAVPasswordPresenceKnown = true
                self.notifyModernUI()
            }
        }
    }

    func readWebDAVPasswordFromKeychain(allowInteraction: Bool) -> (status: OSStatus, value: String?) {
        var query = webDAVKeychainQuery()
        query[String(kSecReturnData)] = kCFBooleanTrue!
        query[String(kSecMatchLimit)] = kSecMatchLimitOne
        if !allowInteraction {
            let context = LAContext()
            context.interactionNotAllowed = true
            query[String(kSecUseAuthenticationContext)] = context
        }
        var result: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        guard status == errSecSuccess, let data = result as? Data,
              let value = String(data: data, encoding: .utf8) else {
            return (status, nil)
        }
        return (status, value)
    }

    func fetchWebDAVPassword(allowInteraction: Bool = true) -> String? {
        if Thread.isMainThread, let cached = webDAVPasswordCache {
            return cached
        }
        let result = readWebDAVPasswordFromKeychain(allowInteraction: allowInteraction)
        guard let value = result.value else { return nil }
        if Thread.isMainThread {
            webDAVPasswordCache = value
        } else {
            DispatchQueue.main.async { [weak self] in
                self?.webDAVPasswordCache = value
            }
        }
        return value
    }

    func storeWebDAVPassword(_ password: String) {
        guard let data = password.data(using: .utf8) else { return }
        SecItemDelete(webDAVKeychainQuery() as CFDictionary)
        var query = webDAVKeychainQuery()
        query[String(kSecAttrLabel)] = "BLEUnlock WebDAV"
        query[String(kSecAttrAccessible)] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        query[String(kSecValueData)] = data
        if SecItemAdd(query as CFDictionary, nil) == errSecSuccess {
            webDAVPasswordCache = password
            keychainWebDAVPasswordPresence = true
            keychainWebDAVPasswordPresenceKnown = true
            keychainSilentAuthorizationNeedsReview = false
        }
    }

    func deleteWebDAVPassword() {
        webDAVPasswordCache = nil
        SecItemDelete(webDAVKeychainQuery() as CFDictionary)
        keychainWebDAVPasswordPresence = false
        keychainWebDAVPasswordPresenceKnown = true
    }

    func webDAVConfig() -> WebDAVConfig {
        if let data = prefs.data(forKey: webDAVConfigKey),
           let decoded = try? JSONDecoder().decode(WebDAVConfig.self, from: data) {
            return decoded
        }
        return .defaultConfig
    }

    func saveWebDAVConfig(_ config: WebDAVConfig) {
        if let data = try? JSONEncoder().encode(config) {
            prefs.set(data, forKey: webDAVConfigKey)
        }
        notifyModernUI()
    }

    private func resolveAndPersistWebDAVCredentials(config: WebDAVConfig, passwordInput: String) -> (WebDAVConfig, String)? {
        var clean = config
        clean.serverURL = config.serverURL.trimmingCharacters(in: .whitespacesAndNewlines)
        clean.username = config.username.trimmingCharacters(in: .whitespacesAndNewlines)
        clean.remoteFileName = config.normalizedFileName
        saveWebDAVConfig(clean)

        if !passwordInput.isEmpty {
            storeWebDAVPassword(passwordInput)
            return (clean, passwordInput)
        }
        if let stored = fetchWebDAVPassword() {
            return (clean, stored)
        }
        return (clean, "")
    }

    func testWebDAVConnection(config: WebDAVConfig, passwordInput: String, completion: @escaping (Result<Void, Error>) -> Void) {
        guard let (clean, password) = resolveAndPersistWebDAVCredentials(config: config, passwordInput: passwordInput) else {
            completion(.failure(WebDAVClientError.missingCredentials))
            return
        }
        WebDAVClient.testConnection(config: clean, password: password) { result in
            switch result {
            case .success:
                AppLogger.shared.log(.system, "WebDAV 连接测试成功（\(clean.serverURL)）")
                completion(.success(()))
            case .failure(let err):
                AppLogger.shared.log(.system, "WebDAV 连接测试失败：\(err.localizedDescription)")
                completion(.failure(err))
            }
        }
    }

    func uploadBackupToWebDAV(
        config: WebDAVConfig,
        passwordInput: String,
        passphraseInput: String = "",
        completion: @escaping (Result<WebDAVConfig, Error>) -> Void
    ) {
        guard let (clean, password) = resolveAndPersistWebDAVCredentials(config: config, passwordInput: passwordInput) else {
            completion(.failure(WebDAVClientError.missingCredentials))
            return
        }
        let trimmedPass = passphraseInput.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedPass.isEmpty {
            storeBackupEncryptionPassphrase(trimmedPass)
        }
        let data: Data
        do {
            data = try encodeBackupPayload(
                encrypt: clean.encryptBackup,
                passphrase: trimmedPass.isEmpty ? nil : trimmedPass,
                excludeSensitiveTokens: clean.excludeSensitiveTokens
            )
        } catch {
            completion(.failure(error))
            return
        }

        WebDAVClient.upload(data: data, fileNameOverride: nil, config: clean, password: password) { [weak self] result in
            guard let self = self else { return }
            switch result {
            case .success:
                var updated = self.webDAVConfig()
                updated.lastSyncAt = Date()
                updated.lastSyncSummary = t("ui_webdav_upload_ok")
                self.saveWebDAVConfig(updated)
                AppLogger.shared.log(.system, "WebDAV 配置备份上传成功：\(clean.normalizedFileName)")

                // Upload timestamped snapshot & prune older versions if enabled
                if clean.keepVersionsCount > 0 {
                    let baseName = clean.resolvedFileURL()?.lastPathComponent ?? clean.normalizedFileName
                    let snapName = WebDAVClient.snapshotFileName(baseFileName: baseName)
                    WebDAVClient.upload(data: data, fileNameOverride: snapName, config: clean, password: password) { snapResult in
                        if case .success = snapResult {
                            WebDAVClient.listVersions(config: clean, password: password) { listResult in
                                if case .success(let items) = listResult {
                                    let oldSnapshots = items.filter { !$0.isLatest }
                                    if oldSnapshots.count > clean.keepVersionsCount {
                                        for obsolete in oldSnapshots.dropFirst(clean.keepVersionsCount) {
                                            WebDAVClient.delete(fileName: obsolete.fileName, config: clean, password: password) { _ in }
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
                completion(.success(updated))
            case .failure(let err):
                AppLogger.shared.log(.system, "WebDAV 配置备份上传失败：\(err.localizedDescription)")
                completion(.failure(err))
            }
        }
    }

    func listWebDAVBackupVersions(
        config: WebDAVConfig,
        passwordInput: String,
        completion: @escaping (Result<[WebDAVVersionItem], Error>) -> Void
    ) {
        guard let (clean, password) = resolveAndPersistWebDAVCredentials(config: config, passwordInput: passwordInput) else {
            completion(.failure(WebDAVClientError.missingCredentials))
            return
        }
        WebDAVClient.listVersions(config: clean, password: password) { result in
            switch result {
            case .success(let items):
                completion(.success(items))
            case .failure(let err):
                completion(.failure(err))
            }
        }
    }

    func fetchWebDAVBackupForPreview(
        config: WebDAVConfig,
        passwordInput: String,
        passphraseInput: String = "",
        fileNameOverride: String? = nil,
        completion: @escaping (Result<(backup: BLEUnlockBackupConfig, diffs: [BackupDiffItem], cleanConfig: WebDAVConfig), Error>) -> Void
    ) {
        guard let (clean, password) = resolveAndPersistWebDAVCredentials(config: config, passwordInput: passwordInput) else {
            completion(.failure(WebDAVClientError.missingCredentials))
            return
        }
        let trimmedPass = passphraseInput.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedPass.isEmpty {
            storeBackupEncryptionPassphrase(trimmedPass)
        }
        WebDAVClient.download(fileNameOverride: fileNameOverride, config: clean, password: password) { [weak self] result in
            guard let self = self else { return }
            switch result {
            case .success(let data):
                do {
                    let backup = try self.decodeBackupPayload(data, passphrase: trimmedPass.isEmpty ? nil : trimmedPass)
                    let diffs = BackupDiffBuilder.diff(current: self.buildBackupConfig(), incoming: backup)
                    completion(.success((backup: backup, diffs: diffs, cleanConfig: clean)))
                } catch {
                    AppLogger.shared.log(.system, "WebDAV 配置解析失败：\(error.localizedDescription)")
                    completion(.failure(error))
                }
            case .failure(let err):
                AppLogger.shared.log(.system, "WebDAV 配置下载失败：\(err.localizedDescription)")
                completion(.failure(err))
            }
        }
    }

    func commitWebDAVRestore(
        backup: BLEUnlockBackupConfig,
        cleanConfig: WebDAVConfig,
        fileName: String,
        keepLocalDevices: Bool = false
    ) -> WebDAVConfig {
        applyBackupConfig(backup, keepLocalDevices: keepLocalDevices)
        var updated = cleanConfig
        updated.lastSyncAt = Date()
        updated.lastSyncSummary = t("ui_webdav_restore_ok")
        saveWebDAVConfig(updated)
        AppLogger.shared.log(.system, "WebDAV 配置恢复成功：\(fileName)")
        return updated
    }
}
