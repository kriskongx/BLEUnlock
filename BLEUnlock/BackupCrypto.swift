import Foundation
import CommonCrypto
import CryptoKit
import Security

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
              salt.count == 16,
              iv.count == kCCBlockSizeAES128,
              expectedMac.count == Int(CC_SHA256_DIGEST_LENGTH),
              !ciphertext.isEmpty else {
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

        if let incomingSettings = incoming.returnBriefSettings {
            let cat = loc("ui_brief_title", "Return Brief")
            let previous = current.returnBriefSettings ?? ReturnBriefSettings()
            let next = incomingSettings.validated
            let fields: [(String, KeyPath<ReturnBriefSettings, Bool>)] = [
                (cat, \.enabled), (loc("ui_brief_alerts_only", "Alerts only"), \.alertsOnly),
                (loc("ui_brief_security", "Security"), \.showSecurity),
                (loc("ui_brief_power", "Power"), \.showPower),
                (loc("ui_brief_backups", "Backups"), \.showBackups),
                (loc("ui_brief_scripts", "Scripts"), \.showScripts),
                (loc("ui_brief_media", "Media"), \.showMedia),
                (loc("ui_brief_today", "Today"), \.showToday)
            ]
            for (name, field) in fields {
                compare(cat, name, previous[keyPath: field] ? onText : offText, next[keyPath: field] ? onText : offText)
            }
            compare(cat, loc("ui_brief_threshold", "Minimum time away"),
                    "\(previous.minimumMinutes) min", "\(next.minimumMinutes) min")
            compare(cat, loc("ui_brief_dismiss_countdown", "Auto-dismiss"),
                    "\(previous.dismissSeconds)s", "\(next.dismissSeconds)s")
        }

        if let incomingWeekly = incoming.weeklyReportConfig {
            let cat = loc("ui_weekly_title", "Weekly Report")
            let prev = current.weeklyReportConfig ?? .defaultConfig
            compare(cat, loc("ui_weekly_sched_enable", "Scheduled Weekly Push"),
                    prev.enabled ? onText : offText,
                    incomingWeekly.enabled ? onText : offText)
            compare(cat, loc("ui_weekly_ai_enable", "AI Analysis"),
                    prev.ai.enabled ? "\(onText) (\(prev.ai.model))" : offText,
                    incomingWeekly.ai.enabled ? "\(onText) (\(incomingWeekly.ai.model))" : offText)
        }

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
        let curIdleVal = current.preventLockWhileActive ? "\(current.userActivityGraceSeconds ?? UserActivityIdleGuard.defaultGraceSeconds)s" : offText
        let newIdleVal = incoming.preventLockWhileActive ? "\(incoming.userActivityGraceSeconds ?? UserActivityIdleGuard.defaultGraceSeconds)s" : offText
        compare(catBeh, loc("prevent_lock_while_active", "Prevent Locking While Mac Is in Use"), curIdleVal, newIdleVal)
        compare(catBeh, loc("ui_trusted_wifi_section", "Trusted Wi-Fi"),
                "\(current.trustedWiFiSSIDs.count)", "\(incoming.trustedWiFiSSIDs.count)")
        let curAudioCount = current.trustedAudioDevices?.count ?? 0
        let newAudioCount = incoming.trustedAudioDevices?.count ?? 0
        let curAudioOn = current.trustedAudioGuardEnabled ?? (curAudioCount > 0)
        let newAudioOn = incoming.trustedAudioGuardEnabled ?? (newAudioCount > 0)
        if curAudioOn != newAudioOn || curAudioCount != newAudioCount {
            compare(catBeh, loc("ui_trusted_audio_title", "Trusted Audio / Peripheral Guard"),
                    "\(curAudioOn ? onText : offText) (\(curAudioCount))",
                    "\(newAudioOn ? onText : offText) (\(newAudioCount))")
        }
        if current.pauseNowPlaying != incoming.pauseNowPlaying || current.enabledMediaApps != incoming.enabledMediaApps {
            let curMedia = current.enabledMediaApps.map { " (\($0.count))" } ?? ""
            let newMedia = incoming.enabledMediaApps.map { " (\($0.count))" } ?? ""
            compare(catBeh, loc("pause_now_playing", "Pause \"Now Playing\""),
                    "\(current.pauseNowPlaying ? onText : offText)\(curMedia)",
                    "\(incoming.pauseNowPlaying ? onText : offText)\(newMedia)")
        }
        compare(catBeh, loc("ui_schedule_row_title", "Active Schedule"),
                current.autoLockSchedule.enabled ? current.autoLockSchedule.formattedRange : offText,
                incoming.autoLockSchedule.enabled ? incoming.autoLockSchedule.formattedRange : offText)

        let curScriptsCount = (current.customScriptsData.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [[String: Any]] })?.count ?? 0
        let newScriptsCount = (incoming.customScriptsData.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [[String: Any]] })?.count ?? 0
        compare(catAuto, loc("ui_custom_script_section", "Custom Scripts"),
                "\(current.customScriptEnabled ? onText : offText) (\(curScriptsCount))",
                "\(incoming.customScriptEnabled ? onText : offText) (\(newScriptsCount))")
        if (current.notifyOnScriptFailure ?? false) != (incoming.notifyOnScriptFailure ?? false) {
            compare(catAuto, loc("ui_script_notify_on_fail", "Alert on failure"),
                    (current.notifyOnScriptFailure ?? false) ? onText : offText,
                    (incoming.notifyOnScriptFailure ?? false) ? onText : offText)
        }
        if (current.notifyOnScriptSuccess ?? false) != (incoming.notifyOnScriptSuccess ?? false) {
            compare(catAuto, loc("ui_script_notify_on_success", "Notify on success"),
                    (current.notifyOnScriptSuccess ?? false) ? onText : offText,
                    (incoming.notifyOnScriptSuccess ?? false) ? onText : offText)
        }

        let curChCount = (current.eventNotificationChannelsData.flatMap { try? JSONDecoder().decode([EventNotificationChannel].self, from: $0) })?.count ?? 0
        let newChCount: Int
        if let incomingChData = incoming.eventNotificationChannelsData {
            newChCount = (try? JSONDecoder().decode([EventNotificationChannel].self, from: incomingChData))?.count ?? 0
        } else {
            newChCount = curChCount
        }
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
        if (current.antiTamperPlayAlarmSound ?? false) != (incoming.antiTamperPlayAlarmSound ?? false) {
            compare(catBeh, loc("ui_antitamper_alarm_toggle", "Play Alarm Sound on Tamper"),
                    (current.antiTamperPlayAlarmSound ?? false) ? onText : offText,
                    (incoming.antiTamperPlayAlarmSound ?? false) ? onText : offText)
        }
        if (current.antiTamperRelockOnIntruder ?? false) != (incoming.antiTamperRelockOnIntruder ?? false) {
            compare(catBeh, loc("ui_antitamper_relock_toggle", "Auto-Relock on Intruder Unlock"),
                    (current.antiTamperRelockOnIntruder ?? false) ? onText : offText,
                    (incoming.antiTamperRelockOnIntruder ?? false) ? onText : offText)
        }

        compare(catShort, loc("ui_global_shortcuts", "Global Hotkeys"), "\(current.shortcutsData.count)", "\(incoming.shortcutsData.count)")
        compare(catDev, loc("ui_diff_device_custom", "Aliases / Offsets"),
                "\(current.deviceAliases.count) / \(current.deviceRSSIOffsets.count)",
                "\(incoming.deviceAliases.count) / \(incoming.deviceRSSIOffsets.count)")

        return items
    }
}


// MARK: - MD5 Helper (CryptoKit)

enum PureMD5 {
    static func hexDigest(of data: Data) -> String {
        Insecure.MD5.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }
}

