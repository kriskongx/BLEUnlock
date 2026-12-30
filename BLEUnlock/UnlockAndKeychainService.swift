import Cocoa
import LocalAuthentication
import Security
import UserNotifications

// MARK: - AppDelegate Extensions: Wake/Unlock State Machine & Keychain Security

extension AppDelegate {
    private func nextKeystrokeGeneration() -> UInt64 {
        keystrokeGenerationLock.lock()
        defer { keystrokeGenerationLock.unlock() }
        keystrokeGeneration &+= 1
        return keystrokeGeneration
    }

    private func currentKeystrokeGeneration() -> UInt64 {
        keystrokeGenerationLock.lock()
        defer { keystrokeGenerationLock.unlock() }
        return keystrokeGeneration
    }

    func fakeKeyStrokes(_ string: String, dismissScreensaverFirst: Bool = false) {
        let generation = nextKeystrokeGeneration()
        keystrokeQueue.async { [weak self] in
            guard let self = self else { return }
            if dismissScreensaverFirst {
                guard self.currentKeystrokeGeneration() == generation else { return }
                self.sendWakeInputEvent()
                usleep(450_000)
            }
            guard self.currentKeystrokeGeneration() == generation, self.isScreenLocked() else { return }
            let src = CGEventSource(stateID: .hidSystemState)
            // Post each Unicode scalar (1 or 2 UTF-16 code units for non-BMP characters)
            // with short pacing so macOS loginwindow Secure Input never drops or splits characters,
            // and abort immediately if cancelled or if the screen unlocks mid-sequence.
            for scalar in string.unicodeScalars {
                guard self.currentKeystrokeGeneration() == generation, self.isScreenLocked() else { return }
                var units = Array(scalar.utf16)
                if let keyDown = CGEvent(keyboardEventSource: src, virtualKey: 0, keyDown: true) {
                    keyDown.keyboardSetUnicodeString(stringLength: units.count, unicodeString: &units)
                    keyDown.post(tap: .cghidEventTap)
                }
                usleep(4_000)
                if let keyUp = CGEvent(keyboardEventSource: src, virtualKey: 0, keyDown: false) {
                    keyUp.keyboardSetUnicodeString(stringLength: units.count, unicodeString: &units)
                    keyUp.post(tap: .cghidEventTap)
                }
                usleep(8_000)
            }
            usleep(80_000)
            guard self.currentKeystrokeGeneration() == generation, self.isScreenLocked() else { return }
            // Return key
            CGEvent(keyboardEventSource: src, virtualKey: 36, keyDown: true)?.post(tap: .cghidEventTap)
            usleep(15_000)
            CGEvent(keyboardEventSource: src, virtualKey: 36, keyDown: false)?.post(tap: .cghidEventTap)
        }
    }

    /// Harmless input event used to wake the screensaver and nudge the lock
    /// screen so that Apple Watch offers to unlock it. Uses Right Arrow (0x7C)
    /// instead of Escape (0x35), because pressing Escape on an empty password
    /// field in macOS 14/15 puts the display back to sleep / cancels login UI.
    func sendWakeInputEvent() {
        let src = CGEventSource(stateID: .hidSystemState)
        CGEvent(keyboardEventSource: src, virtualKey: 0x7C, keyDown: true)?.post(tap: .cghidEventTap)
        CGEvent(keyboardEventSource: src, virtualKey: 0x7C, keyDown: false)?.post(tap: .cghidEventTap)
    }

    func isScreenLocked() -> Bool {
        if let dict = CGSessionCopyCurrentDictionary() as? [String : Any] {
            if let locked = dict["CGSSessionScreenIsLocked"] as? Int {
                return locked == 1
            }
        }
        return false
    }

    func recentlyWoke() -> Bool {
        Date().timeIntervalSince1970 - lastWakeAt < 5
    }

    func conservativeWakeUnlockNeeded() -> Bool {
        guard recentlyWoke() else { return false }
        let now = Date().timeIntervalSince1970
        let sleepReference = max(lastSystemSleepStartedAt, lastScreensaverStartedAt)
        guard sleepReference > 0 else { return false }
        return now - sleepReference >= conservativeWakeSleepThreshold
    }
    
    func currentProximityUnlockMode() -> ProximityUnlockMode {
        ProximityUnlockMode.from(
            wakeWithoutUnlocking: prefs.bool(forKey: "wakeWithoutUnlocking"),
            triggerWatchUnlock: prefs.bool(forKey: "triggerWatchUnlock"),
            adaptiveWatchFallback: prefs.bool(forKey: adaptiveUnlockFallbackKey)
        )
    }

    func adaptiveWatchFallbackSeconds() -> Int {
        AdaptiveUnlockPolicy.clampedFallbackDelay(prefs.integer(forKey: adaptiveWatchFallbackSecondsKey))
    }

    func tryUnlockScreen(retryCount: Int = 0, device: UUID? = nil, deviceRSSI: Int? = nil) {
        guard pendingScreenLock == nil else { return }
        if ProcessInfo.processInfo.systemUptime < manualLockGraceUntil {
            AppLogger.shared.log(.lock, "手动锁屏缓冲期内，跳过自动解锁", dedupWindow: 5)
            return
        }
        guard !manualLock else {
            if isScreenLocked() {
                AppLogger.shared.log(.lock, "跳过自动解锁：当前为手动锁屏状态（需先离座后再靠近）", dedupWindow: 10)
            }
            return
        }
        guard ble.presence else { return }
        guard ble.hasStableUnlockEvidence() else {
            if isScreenLocked() {
                AppLogger.shared.log(.lock, "跳过自动解锁：缺少持续近处信号证据", dedupWindow: 10)
            }
            return
        }
        guard ble.unlockRSSI != ble.UNLOCK_DISABLED else { return }
        guard !systemSleep else { return }
        if SystemContextDetector.isClamshellClosedWithoutExternalDisplay() {
            AppLogger.shared.log(.lock, "跳过自动解锁：笔记本处于合盖且未连接外接显示器状态", dedupWindow: 30)
            return
        }
        guard !displaySleep else {
            AppLogger.shared.log(.lock, "等待显示器唤醒后再执行自动解锁", dedupWindow: 10)
            return
        }
        let unlockMode = currentProximityUnlockMode()
        guard unlockMode != .wakeOnly else { return }
        let triggerWatchUnlock = unlockMode.usesWatchUnlock
        // Repeated close observations must not postpone queued input indefinitely.
        guard wakeUnlockTimer == nil, postUnlockRetryTimer == nil else { return }
        guard checkAccessibility(showPrompt: false) else {
            AppLogger.shared.log(.lock, "跳过自动解锁：缺少辅助功能权限（请前往系统设置 → 隐私与安全性 → 辅助功能授权）", dedupWindow: 10)
            startPermissionRecovery(promptAccessibility: false)
            return
        }
        let recentlyWoke = recentlyWoke()
        let conservativeWakeUnlock = conservativeWakeUnlockNeeded()

        if inScreensaver && !recentlyWoke && retryCount == 0 {
            // Only dismiss a live screensaver outside the fragile wake window.
            if triggerWatchUnlock {
                // Counted and throttled like every other Watch-unlock input.
                triggerWatchUnlockInput(retryCount: retryCount, device: device, deviceRSSI: deviceRSSI)
                return
            }
            sendWakeInputEvent()
            scheduleWakeUnlock(after: screensaverEscapeRetryDelay, retryCount: retryCount + 1, device: device, deviceRSSI: deviceRSSI)
            return
        } else if inScreensaver && recentlyWoke {
            bleDebugLog("Skipping wake key during wake recovery")
        }

        guard isScreenLocked() else {
            if (recentlyWoke || inScreensaver) && retryCount < wakeUnlockMaxRetries {
                scheduleWakeUnlock(after: wakeUnlockRetryDelay, retryCount: retryCount + 1, device: device, deviceRSSI: deviceRSSI)
            }
            return
        }

        if triggerWatchUnlock {
            triggerWatchUnlockInput(retryCount: retryCount, device: device, deviceRSSI: deviceRSSI)
            return
        }

        let unlockDelay = conservativeWakeUnlock ? conservativeWakeUnlockDelay : (recentlyWoke ? 0.75 : 0.5)
        wakeUnlockTimer?.invalidate()
        wakeUnlockTimer = Timer.scheduledTimer(withTimeInterval: unlockDelay, repeats: false, block: { [weak self] _ in
            guard let self = self else { return }
            self.wakeUnlockTimer = nil
            guard !self.manualLock, !self.systemSleep, !self.displaySleep,
                  self.ble.presence, self.ble.hasStableUnlockEvidence(),
                  self.ble.unlockRSSI != self.ble.UNLOCK_DISABLED,
                  self.currentProximityUnlockMode() == .password,
                  self.checkAccessibility(showPrompt: false) else { return }
            guard self.isScreenLocked() else {
                if (recentlyWoke || self.inScreensaver) && retryCount < self.wakeUnlockMaxRetries {
                    self.scheduleWakeUnlock(after: self.wakeUnlockRetryDelay, retryCount: retryCount + 1, device: device, deviceRSSI: deviceRSSI)
                }
                return
            }
            self.performPasswordUnlock(
                retryCount: retryCount,
                device: device,
                deviceRSSI: deviceRSSI,
                recentlyWoke: recentlyWoke,
                conservativeWakeUnlock: conservativeWakeUnlock,
                isAdaptiveFallback: false
            )
        })
    }

    func performPasswordUnlock(
        retryCount: Int,
        device: UUID?,
        deviceRSSI: Int?,
        recentlyWoke: Bool,
        conservativeWakeUnlock: Bool,
        isAdaptiveFallback: Bool
    ) {
        if passwordUnlockBreaker.isTripped {
            AppLogger.shared.log(.lock, "密码自动解锁已处于熔断保护状态，已跳过自动输入（手动解锁或更新钥匙串密码后自动恢复）", dedupWindow: 30)
            return
        }
        guard let password = fetchPassword(warn: !isAdaptiveFallback) else { return }
        let now = Date().timeIntervalSince1970
        // Keep lastWatchUnlockTriggerAt intact so sessionWindow rate-limiting remains active;
        // onUnlock() checks `!triggeredByPasswordUnlock` before attributing Watch unlock.
        // Defer activity recording, unlocked scripts, push notifications, and
        // media resume until macOS actually confirms screen unlock in onUnlock().
        pendingPasswordUnlockAt = now
        pendingPasswordUnlockUsedFallback = isAdaptiveFallback
        lastTriggeredUnlockDevice = device
        lastTriggeredUnlockDeviceRSSI = deviceRSSI
        unlockedAt = now
        fakeKeyStrokes(password, dismissScreensaverFirst: inScreensaver)

        if isAdaptiveFallback {
            postUnlockRetryTimer?.invalidate()
            if retryCount < 2 {
                postUnlockRetryTimer = Timer.scheduledTimer(withTimeInterval: 2.0, repeats: false, block: { [weak self] _ in
                    guard let self = self else { return }
                    self.postUnlockRetryTimer = nil
                    guard !self.manualLock, !self.systemSleep, !self.displaySleep,
                          self.ble.presence, self.ble.hasStableUnlockEvidence(),
                          self.ble.unlockRSSI != self.ble.UNLOCK_DISABLED,
                          self.currentProximityUnlockMode() == .adaptive,
                          self.checkAccessibility(showPrompt: false),
                          self.isScreenLocked() else { return }
                    self.performPasswordUnlock(
                        retryCount: retryCount + 1,
                        device: device,
                        deviceRSSI: deviceRSSI,
                        recentlyWoke: recentlyWoke,
                        conservativeWakeUnlock: conservativeWakeUnlock,
                        isAdaptiveFallback: true
                    )
                })
            } else {
                postUnlockRetryTimer = Timer.scheduledTimer(withTimeInterval: 2.0, repeats: false, block: { [weak self] _ in
                    guard let self = self else { return }
                    self.postUnlockRetryTimer = nil
                    if self.isScreenLocked() {
                        self.pendingPasswordUnlockAt = 0
                        self.pendingPasswordUnlockUsedFallback = false
                        AppLogger.shared.log(.lock, "自适应密码回退尝试已结束但屏幕仍处于锁定状态，请检查钥匙串密码或辅助功能权限", dedupWindow: 10)
                        self.recordPasswordUnlockFailureIfNeeded()
                    }
                })
            }
            return
        }

        // On wake, the first attempt can land before the login UI is fully ready.
        postUnlockRetryTimer?.invalidate()
        let retryDelay = conservativeWakeUnlock ? 2.2 : 1.8
        if (recentlyWoke || inScreensaver) && retryCount < wakeUnlockMaxRetries {
            postUnlockRetryTimer = Timer.scheduledTimer(withTimeInterval: retryDelay, repeats: false, block: { [weak self] _ in
                guard let self = self else { return }
                self.postUnlockRetryTimer = nil
                guard self.isScreenLocked() else { return }
                self.scheduleWakeUnlock(after: self.wakeUnlockRetryDelay, retryCount: retryCount + 1, device: device, deviceRSSI: deviceRSSI)
            })
        } else {
            postUnlockRetryTimer = Timer.scheduledTimer(withTimeInterval: retryDelay, repeats: false, block: { [weak self] _ in
                guard let self = self else { return }
                self.postUnlockRetryTimer = nil
                if self.isScreenLocked() {
                    self.pendingPasswordUnlockAt = 0
                    self.pendingPasswordUnlockUsedFallback = false
                    AppLogger.shared.log(.lock, "密码自动解锁尝试已结束但屏幕仍处于锁定状态，请检查钥匙串密码或辅助功能权限", dedupWindow: 10)
                    self.recordPasswordUnlockFailureIfNeeded()
                }
            })
        }
    }

    /// "Apple Watch" or "Adaptive (Watch → Password)": send harmless input
    /// events so the lock screen notices user activity and Apple Watch can
    /// unlock the Mac. In Adaptive mode, if the screen remains locked after
    /// the Watch grace window expires, automatically fall back to typing the
    /// saved Keychain password.
    func triggerWatchUnlockInput(retryCount: Int, device: UUID?, deviceRSSI: Int?) {
        let now = Date().timeIntervalSince1970
        let unlockMode = currentProximityUnlockMode()
        let sessionWindow = unlockMode == .adaptive
            ? max(watchUnlockSessionWindow, TimeInterval(adaptiveWatchFallbackSeconds()) + 6.0)
            : watchUnlockSessionWindow
        if now - lastWatchUnlockTriggerAt >= sessionWindow {
            watchUnlockAttempts = 0
            watchUnlockSessionStartedAt = 0
            watchFallbackTriggeredForSession = false
            watchFallbackTimer?.invalidate()
            watchFallbackTimer = nil
        }
        guard !watchFallbackTriggeredForSession else { return }
        if shouldFastFallbackAdaptiveUnlock(triggerDevice: device) {
            lastWatchUnlockTriggerAt = now
            watchFallbackTriggeredForSession = true
            wakeUnlockTimer?.invalidate()
            wakeUnlockTimer = nil
            watchFallbackTimer?.invalidate()
            watchFallbackTimer = nil
            AppLogger.shared.log(.lock, "自适应快切：触发设备为非 Apple Watch 且已监控的 Apple Watch 未在附近，已跳过等待直接密码解锁")
            performPasswordUnlock(
                retryCount: 0,
                device: device,
                deviceRSSI: deviceRSSI,
                recentlyWoke: recentlyWoke(),
                conservativeWakeUnlock: conservativeWakeUnlockNeeded(),
                isAdaptiveFallback: true
            )
            return
        }
        if watchUnlockAttempts >= watchUnlockMaxAttempts {
            if unlockMode == .adaptive && watchFallbackTimer == nil {
                scheduleWatchFallbackCheck(device: device, deviceRSSI: deviceRSSI)
            }
            return
        }

        if inScreensaver && recentlyWoke() {
            bleDebugLog("Skipping Escape key during wake recovery")
            if retryCount < wakeUnlockMaxRetries {
                scheduleWakeUnlock(after: watchUnlockRetryDelay, retryCount: retryCount + 1, device: device, deviceRSSI: deviceRSSI)
            }
            return
        }

        // Several paths (presence, display wake, retries) can land here; keep
        // at most one input event per retry interval.
        let sinceLast = now - lastWatchUnlockTriggerAt
        if sinceLast < watchUnlockRetryDelay {
            scheduleWakeUnlock(after: watchUnlockRetryDelay - sinceLast, retryCount: retryCount, device: device, deviceRSSI: deviceRSSI)
            return
        }

        bleDebugLog("Sending input event to trigger Apple Watch unlock")
        if watchUnlockAttempts == 0 || watchUnlockSessionStartedAt == 0 {
            watchUnlockSessionStartedAt = now
        }
        if let device = device {
            lastTriggeredUnlockDevice = device
            lastTriggeredUnlockDeviceRSSI = deviceRSSI
        }
        watchUnlockAttempts += 1
        lastWatchUnlockTriggerAt = now
        sendWakeInputEvent()
        if unlockMode == .adaptive {
            scheduleWatchFallbackCheck(device: device, deviceRSSI: deviceRSSI)
        }
        if watchUnlockAttempts < watchUnlockMaxAttempts {
            // tryUnlockScreen re-checks isScreenLocked() and stops once unlocked.
            scheduleWakeUnlock(after: watchUnlockRetryDelay, retryCount: retryCount + 1, device: device, deviceRSSI: deviceRSSI)
        }
    }

    func scheduleWatchFallbackCheck(device: UUID?, deviceRSSI: Int?) {
        guard currentProximityUnlockMode() == .adaptive, !watchFallbackTriggeredForSession else { return }
        let now = Date().timeIntervalSince1970
        let elapsed = watchUnlockSessionStartedAt > 0 ? max(0, now - watchUnlockSessionStartedAt) : 0
        let decision = AdaptiveUnlockPolicy.evaluateFallback(
            mode: .adaptive,
            screenLocked: isScreenLocked(),
            elapsedSinceFirstWatchTrigger: elapsed,
            fallbackDelaySeconds: adaptiveWatchFallbackSeconds(),
            hasStoredPassword: hasStoredPassword(),
            alreadyFellBack: watchFallbackTriggeredForSession
        )
        switch decision {
        case .waitForWatch(let remaining):
            guard watchFallbackTimer == nil else { return }
            watchFallbackTimer = Timer.scheduledTimer(withTimeInterval: remaining, repeats: false, block: { [weak self] _ in
                guard let self = self else { return }
                self.watchFallbackTimer = nil
                self.evaluateWatchFallbackNow(device: device, deviceRSSI: deviceRSSI)
            })
        case .fallbackToPassword, .skipNoPassword:
            evaluateWatchFallbackNow(device: device, deviceRSSI: deviceRSSI)
        case .stop:
            break
        }
    }

    func evaluateWatchFallbackNow(device: UUID?, deviceRSSI: Int?) {
        guard !manualLock, !systemSleep, !displaySleep,
              ble.presence, ble.hasStableUnlockEvidence(),
              ble.unlockRSSI != ble.UNLOCK_DISABLED,
              checkAccessibility(showPrompt: false) else { return }
        let now = Date().timeIntervalSince1970
        let elapsed = watchUnlockSessionStartedAt > 0 ? max(0, now - watchUnlockSessionStartedAt) : 0
        let delaySec = adaptiveWatchFallbackSeconds()
        let decision = AdaptiveUnlockPolicy.evaluateFallback(
            mode: currentProximityUnlockMode(),
            screenLocked: isScreenLocked(),
            elapsedSinceFirstWatchTrigger: elapsed,
            fallbackDelaySeconds: delaySec,
            hasStoredPassword: hasStoredPassword(),
            alreadyFellBack: watchFallbackTriggeredForSession
        )
        switch decision {
        case .stop:
            return
        case .waitForWatch(let remaining):
            watchFallbackTimer?.invalidate()
            watchFallbackTimer = Timer.scheduledTimer(withTimeInterval: remaining, repeats: false, block: { [weak self] _ in
                guard let self = self else { return }
                self.watchFallbackTimer = nil
                self.evaluateWatchFallbackNow(device: device, deviceRSSI: deviceRSSI)
            })
        case .skipNoPassword:
            watchFallbackTriggeredForSession = true
            AppLogger.shared.log(.lock, "Apple Watch 未在 \(delaySec) 秒内解锁，但尚未保存解锁密码，已跳过密码回退", dedupWindow: 10)
        case .fallbackToPassword:
            watchFallbackTriggeredForSession = true
            wakeUnlockTimer?.invalidate()
            wakeUnlockTimer = nil
            AppLogger.shared.log(.lock, "Apple Watch 未在 \(delaySec) 秒内解锁，已自动回退为密码解锁")
            performPasswordUnlock(
                retryCount: 0,
                device: device,
                deviceRSSI: deviceRSSI,
                recentlyWoke: recentlyWoke(),
                conservativeWakeUnlock: conservativeWakeUnlockNeeded(),
                isAdaptiveFallback: true
            )
        }
    }

    func isAppleWatchDevice(uuid: UUID) -> Bool {
        let dev = ble.devices[uuid]
        let name = effectiveDisplayTitle(for: uuid).lowercased()
        let model = (dev?.displayModelSubtitle() ?? "").lowercased()
        return name.contains("watch") || model.contains("watch")
    }

    func shouldFastFallbackAdaptiveUnlock(triggerDevice: UUID?) -> Bool {
        let watchUUIDs = ble.monitoredUUIDs.filter { isAppleWatchDevice(uuid: $0) }
        guard !watchUUIDs.isEmpty else { return false }
        let now = ProcessInfo.processInfo.systemUptime
        let gap = ble.effectiveSampleGap
        let anyWatchNearby = watchUUIDs.contains { uuid in
            guard let state = ble.monitoredStates[uuid] else { return false }
            if state.evidence.isStablyClose(now: now, maxSampleGap: gap) { return true }
            if state.presence, let rssi = state.lastRSSI, rssi >= ble.unlockRSSI - 6 { return true }
            return false
        }
        let triggerIsWatch = triggerDevice.map { isAppleWatchDevice(uuid: $0) } ?? false
        return AdaptiveUnlockPolicy.shouldFastFallback(
            mode: currentProximityUnlockMode(),
            hasMonitoredWatch: true,
            isAnyWatchNearby: anyWatchNearby,
            triggerIsWatch: triggerIsWatch,
            hasStoredPassword: hasStoredPassword(),
            circuitBreakerOpen: passwordUnlockBreaker.isTripped
        )
    }

    func recordPasswordUnlockFailureIfNeeded() {
        let tripped = passwordUnlockBreaker.recordFailure()
        if tripped {
            AppLogger.shared.log(
                .lock,
                "连续 \(passwordUnlockBreaker.consecutiveFailures) 次密码自动解锁未成功，已启动熔断保护（防止触发系统登录锁定）。请检查钥匙串解锁密码是否已变更。"
            )
            let content = UNMutableNotificationContent()
            content.title = "BLEUnlock"
            content.subtitle = t("ui_password_breaker_title")
            content.body = t("ui_password_breaker_body")
            content.sound = .default
            let req = UNNotificationRequest(
                identifier: "com.github.Skyearn.BLEUnlock.passwordBreaker",
                content: content,
                trigger: nil
            )
            UNUserNotificationCenter.current().add(req, withCompletionHandler: nil)
            notifyModernUI()
        }
    }

    func resetPasswordUnlockBreaker() {
        guard passwordUnlockBreaker.consecutiveFailures > 0 || passwordUnlockBreaker.isTripped else { return }
        passwordUnlockBreaker.reset()
        AppLogger.shared.log(.lock, "已手动解除自动密码解锁熔断保护")
        notifyModernUI()
    }

    func resetWatchUnlockAttempts() {
        watchUnlockAttempts = 0
        lastWatchUnlockTriggerAt = 0
        watchUnlockSessionStartedAt = 0
        watchFallbackTriggeredForSession = false
        pendingPasswordUnlockAt = 0
        pendingPasswordUnlockUsedFallback = false
        lastTriggeredUnlockDevice = nil
        lastTriggeredUnlockDeviceRSSI = nil
    }

    func cancelUnlockTimers() {
        _ = nextKeystrokeGeneration()
        wakeUnlockTimer?.invalidate()
        wakeUnlockTimer = nil
        postUnlockRetryTimer?.invalidate()
        postUnlockRetryTimer = nil
        watchFallbackTimer?.invalidate()
        watchFallbackTimer = nil
    }

    func cancelAllWakeTimers() {
        systemWakeTimer?.invalidate()
        systemWakeTimer = nil
        cancelUnlockTimers()
    }

    /// Complete the work that normally runs about one second after system wake.
    ///
    /// A fast screen unlock can arrive before `systemWakeTimer` fires. If that
    /// unlock path merely cancels every wake-related timer, monitoring remains
    /// suspended forever. This method is idempotent and can be called from both
    /// the timer and the unlock notification.
    func completeSystemWakeRecovery() {
        let hadPendingWork = systemWakeTimer != nil || systemSleep || ble.monitoringSuspended
        systemWakeTimer?.invalidate()
        systemWakeTimer = nil
        guard hadPendingWork else { return }

        bleDebugLog("complete system wake recovery")
        systemSleep = false
        applyDockIconVisibility()
        ble.resumeMonitoringAfterSystemWake()
        lastWakeAt = Date().timeIntervalSince1970
    }

    func completePendingSystemWakeRecoveryIfNeeded() {
        guard systemWakeTimer != nil || systemSleep || ble.monitoringSuspended else { return }
        completeSystemWakeRecovery()
    }

    func scheduleWakeUnlock(after delay: TimeInterval, retryCount: Int = 0, device: UUID? = nil, deviceRSSI: Int? = nil) {
        wakeUnlockTimer?.invalidate()
        wakeUnlockTimer = Timer.scheduledTimer(withTimeInterval: delay, repeats: false, block: { [weak self] _ in
            guard let self = self else { return }
            self.wakeUnlockTimer = nil
            self.tryUnlockScreen(retryCount: retryCount, device: device, deviceRSSI: deviceRSSI)
        })
    }

    @objc func onDisplayWake() {
        bleDebugLog("display wake")
        //unlockedAt = Date().timeIntervalSince1970
        displaySleep = false
        lastWakeAt = Date().timeIntervalSince1970
        lastDisplayWakeRequestAt = 0
        let device = pendingUnlockDevice
        let deviceRSSI = pendingUnlockDeviceRSSI
        pendingUnlockDevice = nil
        pendingUnlockDeviceRSSI = nil
        scheduleWakeUnlock(after: 0.75, device: device, deviceRSSI: deviceRSSI)
    }

    @objc func onDisplaySleep() {
        bleDebugLog("display sleep")
        modernUI?.hideReturnBriefWindows()
        pendingUnlockDevice = nil
        pendingUnlockDeviceRSSI = nil
        displaySleep = true
        cancelUnlockTimers()
        cancelPendingMediaResume()
        resetWatchUnlockAttempts()
        // Do not cancel systemWakeTimer here. It owns the BLE monitoring
        // resume path and the Dock icon restoration. If display sleep happens
        // while wake recovery is still pending, complete it immediately so the
        // later timer cannot schedule an unlock attempt after the display is off.
        if systemWakeTimer != nil {
            completeSystemWakeRecovery()
        }
    }

    @objc func onSystemWake() {
        bleDebugLog("system wake")
        syncAutoLockPauseExpiration()
        systemWakeTimer?.invalidate()
        systemWakeTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: false, block: { [weak self] _ in
            guard let self = self else { return }
            bleDebugLog("delayed system wake job")
            self.syncAutoLockPauseExpiration()
            self.completeSystemWakeRecovery()
            self.scheduleWakeUnlock(after: 1.0)
            DispatchQueue.main.asyncAfter(deadline: .now() + 3.0) { [weak self] in
                self?.evaluateActiveWiFiProfile(showToast: true)
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 12.0) { [weak self] in
                self?.checkScheduledWeeklyReportIfDue()
            }
        })
    }
    
    @objc func onSystemSleep() {
        bleDebugLog("system sleep")
        hideBriefForLock()
        startReplaySegment()
        cancelPendingScreenLock()
        pendingUnlockDevice = nil
        pendingUnlockDeviceRSSI = nil
        pendingLockDevice = nil
        pendingLockDeviceRSSI = nil
        systemSleep = true
        lastSystemSleepStartedAt = Date().timeIntervalSince1970
        cancelPreLockCountdownIfNeeded()
        cancelAllWakeTimers()
        resetWatchUnlockAttempts()
        cancelAutomaticLockChecks()
        ble.suspendMonitoringForSystemSleep()
        // Set activation policy to regular, so the CBCentralManager can scan for peripherals
        // when the Bluetooth will become on again.
        // This enables Dock icon but the screen is off anyway.
        NSApp.setActivationPolicy(.regular)
        exportExternalStatusIfNeeded(force: true)
    }

    @objc func onScreenLocked() {
        bleDebugLog("screen locked")
        checkScreenLockConfirmation()
        markBriefScreenLocked(relock: pendingScreenLock?.source == .antiTamper)
        captureReplayGuards(at: ProcessInfo.processInfo.systemUptime, locked: true, blocked: true)
        cancelUnlockTimers()
        cancelPendingMediaResume()
        resetWatchUnlockAttempts()
        cancelPreLockCountdownIfNeeded()
        exportExternalStatusIfNeeded(force: true)
    }

    @objc func onUnlock() {
        cancelPendingScreenLock()
        captureReplayGuards(at: ProcessInfo.processInfo.systemUptime, locked: false, blocked: automaticLockBlocker() != nil)
        let now = Date().timeIntervalSince1970
        let unlockedDevice = lastTriggeredUnlockDevice ?? pendingUnlockDevice
        let unlockedDeviceRSSI = lastTriggeredUnlockDeviceRSSI ?? pendingUnlockDeviceRSSI
        let unlockMode = currentProximityUnlockMode()
        let triggeredByPasswordUnlock = pendingPasswordUnlockAt > 0
            && (now - pendingPasswordUnlockAt) <= 15.0
        let usedAdaptiveFallback = pendingPasswordUnlockUsedFallback
        let triggeredByWatchUnlock = !triggeredByPasswordUnlock
            && lastWatchUnlockTriggerAt > 0
            && (now - lastWatchUnlockTriggerAt) <= 25.0
        let briefToken = beginBriefUnlock(at: Date(timeIntervalSince1970: now),
                                          automatic: triggeredByPasswordUnlock || triggeredByWatchUnlock)
        pendingUnlockDevice = nil
        pendingUnlockDeviceRSSI = nil
        if passwordUnlockBreaker.consecutiveFailures > 0 || passwordUnlockBreaker.isTripped {
            passwordUnlockBreaker.reset()
            notifyModernUI()
        }
        cancelUnlockTimers()
        cancelPendingMediaResume()
        resetWatchUnlockAttempts()
        // The system can unlock before the delayed wake-recovery timer fires.
        // Finish that recovery now instead of cancelling it; otherwise BLE
        // monitoring stays suspended until the app is restarted.
        completePendingSystemWakeRecoveryIfNeeded()
        inScreensaver = false
        lastSystemSleepStartedAt = 0
        lastScreensaverStartedAt = 0
        if triggeredByPasswordUnlock || triggeredByWatchUnlock {
            unlockedAt = now
            lastAutoLockAt = 0
            lastAutoLockRSSI = nil
            lastAutoLockScope = nil
            if triggeredByPasswordUnlock {
                AppLogger.shared.log(.lock, usedAdaptiveFallback ? "屏幕已通过自适应回退密码解锁" : "屏幕已通过靠近密码自动解锁")
            } else {
                AppLogger.shared.log(.lock, "屏幕已通过 Apple Watch 自动解锁")
            }
            recordActivity(.unlocked, device: unlockedDevice, rssi: unlockedDeviceRSSI)
            runScript("unlocked", device: unlockedDevice, deviceRSSI: unlockedDeviceRSSI)
            playNowPlaying()
        } else if lastAutoLockAt > 0 {
            let uptimeNow = ProcessInfo.processInfo.systemUptime
            let elapsedSinceAutoLock = uptimeNow - lastAutoLockAt
            if let scope = lastAutoLockScope, let rssi = lastAutoLockRSSI,
               elapsedSinceAutoLock <= falseLockAdvisor.quickManualUnlockWindowSeconds {
                signalLearning.record(.correction, rssi: rssi, for: scope)
                if scope.profile == activeWiFiProfileID {
                    falseLockAdvisor.select(scope)
                    falseLockAdvisor.recordManualUnlock(at: uptimeNow, secondsSinceAutoLock: elapsedSinceAutoLock, rssi: rssi)
                }
            }
            lastAutoLockScope = nil
            lastAutoLockAt = 0
            lastAutoLockRSSI = nil
            notifyModernUI()
        }
        Timer.scheduledTimer(withTimeInterval: 2, repeats: false, block: { [weak self] _ in
            guard let self else { return }
            if self.isScreenLocked() {
                if let briefToken, self.briefUnlockToken == briefToken { self.markBriefScreenLocked() }
                return
            }
            bleDebugLog("onUnlock")
            var unusual = false
            let deviceNearby = self.ble.hasNearbyMonitoredDevice()
            if Date().timeIntervalSince1970 >= self.unlockedAt + 10 {
                let autoUnlockEnabled = self.ble.unlockRSSI != self.ble.UNLOCK_DISABLED
                let shouldEmitIntruded = IntruderAlertPolicy.shouldTrigger(
                    hasMonitoredDevices: !self.ble.monitoredUUIDs.isEmpty,
                    autoUnlockEnabled: autoUnlockEnabled,
                    unlockMode: unlockMode,
                    deviceNearby: deviceNearby,
                    onlyWhenAway: self.isIntrudedOnlyWhenAwayEnabled()
                )
                if shouldEmitIntruded {
                    unusual = true
                    self.recordActivity(.intruded)
                    self.runScript("intruded")
                    self.captureIntruderSnapshotIfEnabled()
                    self.handleAntiTamperIntruderEscalation(deviceNearby: deviceNearby)
                } else if autoUnlockEnabled && deviceNearby {
                    AppLogger.shared.log(.lock, "屏幕已手动/Watch 解锁，且监控设备就在附近，已跳过非蓝牙解锁告警")
                }
                self.playNowPlaying()
            }
            self.resolveBriefUnlock(briefToken, unusual: unusual, nearby: deviceNearby)
        })
        manualLock = false
        manualLockGraceUntil = 0
        restoreAudioMuteIfNeeded()
        // A manual unlock must not be immediately undone just because the
        // device is still away. Wait for a fresh proximity/lock transition.
        pendingLockDevice = nil
        pendingLockDeviceRSSI = nil
        cancelAutomaticLockChecks()
        Timer.scheduledTimer(withTimeInterval: 2, repeats: false, block: { [weak self] _ in
            self?.runAutomaticUpdateCheck()
        })
        exportExternalStatusIfNeeded(force: true)
    }

    @objc func onScreensaverStart() {
        bleDebugLog("screensaver start")
        modernUI?.hideReturnBriefWindows()
        inScreensaver = true
        lastScreensaverStartedAt = Date().timeIntervalSince1970
        exportExternalStatusIfNeeded(force: true)
    }

    @objc func onScreensaverStop() {
        bleDebugLog("screensaver stop")
        inScreensaver = false
        lastScreensaverStartedAt = 0
        exportExternalStatusIfNeeded(force: true)
    }


    // MARK: - Keychain & Password Management

    func keychainQuery(service: String) -> [String: Any] {
        [
            String(kSecClass): kSecClassGenericPassword,
            String(kSecAttrAccount): NSUserName(),
            String(kSecAttrService): service,
        ]
    }

    func currentKeychainServiceIdentifier() -> String {
        Bundle.main.bundleIdentifier ?? currentAppBundleIdentifier
    }

    func keychainServiceIdentifiersForLookup() -> [String] {
        [currentKeychainServiceIdentifier()] + legacyMainBundleIdentifiers
    }

    func retrievePasswordData(service: String, allowInteraction: Bool = true) -> (status: OSStatus, data: Data?) {
        var query = keychainQuery(service: service)
        query[String(kSecReturnData)] = kCFBooleanTrue!
        query[String(kSecMatchLimit)] = kSecMatchLimitOne
        if !allowInteraction {
            let context = LAContext()
            context.interactionNotAllowed = true
            query[String(kSecUseAuthenticationContext)] = context
        }

        var item: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        return (status, item as? Data)
    }
    
    /// Performs the actual Keychain presence probe. This must only run on a
    /// background queue because even a non-interactive LAContext setup can
    /// make a synchronous XPC call to LocalAuthentication.
    private func probeStoredPasswordPresence() -> Bool {
        for service in keychainServiceIdentifiersForLookup() {
            var query = keychainQuery(service: service)
            query[String(kSecReturnAttributes)] = kCFBooleanTrue!
            query[String(kSecMatchLimit)] = kSecMatchLimitOne
            let context = LAContext()
            context.interactionNotAllowed = true
            query[String(kSecUseAuthenticationContext)] = context
            let status = SecItemCopyMatching(query as CFDictionary, nil)
            if status == errSecSuccess {
                return true
            }
        }
        return false
    }

    /// Returns the cached presence state immediately. The status-item and
    /// settings UI call this frequently, so no Security.framework work is
    /// allowed on the main thread here.
    func hasStoredPassword() -> Bool {
        if Thread.isMainThread {
            return keychainStoredPasswordPresence
        }
        return probeStoredPasswordPresence()
    }

    func refreshStoredPasswordPresence(completion: ((Bool) -> Void)? = nil) {
        DispatchQueue.global(qos: .utility).async { [weak self] in
            guard let self = self else { return }
            let present = self.probeStoredPasswordPresence()
            DispatchQueue.main.async { [weak self] in
                guard let self = self else { return }
                self.keychainStoredPasswordPresence = present
                self.keychainStoredPasswordPresenceKnown = true
                completion?(present)
                self.notifyModernUI()
            }
        }
    }

    func deleteStoredPassword() {
        for service in keychainServiceIdentifiersForLookup() {
            let query = keychainQuery(service: service)
            SecItemDelete(query as CFDictionary)
        }
        keychainStoredPasswordPresence = false
        keychainStoredPasswordPresenceKnown = true
        passwordUnlockBreaker.reset()
        notifyModernUI()
    }

    func storePassword(_ password: String, silent: Bool = false) {
        guard let pw = password.data(using: .utf8) else {
            if !silent { errorModal("Failed to encode password") }
            return
        }
        
        let deleteQuery = keychainQuery(service: currentKeychainServiceIdentifier())
        SecItemDelete(deleteQuery as CFDictionary)

        let query: [String: Any] = [
            String(kSecClass): kSecClassGenericPassword,
            String(kSecAttrAccount): NSUserName(),
            String(kSecAttrService): currentKeychainServiceIdentifier(),
            String(kSecAttrLabel): "BLEUnlock",
            String(kSecAttrAccessible): kSecAttrAccessibleWhenUnlockedThisDeviceOnly,
            String(kSecValueData): pw,
        ]
        let status = SecItemAdd(query as CFDictionary, nil)
        guard status == errSecSuccess else {
            if !silent {
                let err = SecCopyErrorMessageString(status, nil)
                errorModal("Failed to store password to Keychain", info: err as String? ?? "Status \(status)")
            }
            return
        }
        passwordUnlockBreaker.reset()
        keychainSilentAuthorizationNeedsReview = false
        keychainStoredPasswordPresence = true
        keychainStoredPasswordPresenceKnown = true
        notifyModernUI()
    }

    func fetchPassword(warn: Bool = false, allowInteraction: Bool? = nil) -> String? {
        let locked = isScreenLocked()
        let canInteract = allowInteraction ?? !locked
        var lastFailureStatus: OSStatus?

        for service in keychainServiceIdentifiersForLookup() {
            let result = retrievePasswordData(service: service, allowInteraction: canInteract)
            if result.status == errSecItemNotFound {
                continue
            }
            guard result.status == errSecSuccess else {
                lastFailureStatus = result.status
                continue
            }
            guard let data = result.data else {
                if !locked { errorModal("Failed to convert password") }
                return nil
            }
            guard let password = String(data: data, encoding: .utf8) else {
                if !locked {
                    errorModal("Stored password is unreadable", info: "The Keychain item may be corrupted. Please set the password again.")
                }
                return nil
            }

            if service != currentKeychainServiceIdentifier() && !locked {
                storePassword(password, silent: true)
            }
            return password
        }

        if let status = lastFailureStatus {
            if status == errSecInteractionNotAllowed {
                AppLogger.shared.log(.lock, "锁屏状态下读取钥匙串解锁密码需要系统授权（已跳过阻塞弹窗，请在桌面点击「始终允许」或重新保存解锁密码）", dedupWindow: 30)
                return nil
            }
            if !locked {
                let info = SecCopyErrorMessageString(status, nil)
                errorModal("Failed to retrieve password", info: info as String? ?? "Status \(status)")
            } else {
                AppLogger.shared.log(.lock, "锁屏状态下读取钥匙串解锁密码失败（status=\(status)）", dedupWindow: 30)
            }
            return nil
        }

        bleDebugLog("Password is not stored")
        if warn && !locked {
            errorModal(t("password_not_set"))
        }
        return nil
    }

    /// Silently checks Keychain accessibility right after launching on an unlocked
    /// desktop. If this build needs a one-time Keychain ACL grant, prompts on the
    /// desktop now so automatic unlock never stalls behind a locked screen later.
    func verifyKeychainAuthorizationOnDesktopIfNeeded() {
        guard !isScreenLocked() else { return }
        let mode = currentProximityUnlockMode()
        let wantsUnlock = (mode == .password || mode == .adaptive)
        let wantsWebDAV = webDAVConfig().autoBackupEnabled && webDAVPasswordCache == nil
        let services = keychainServiceIdentifiersForLookup()
        let currentService = currentKeychainServiceIdentifier()

        DispatchQueue.global(qos: .utility).async { [weak self] in
            guard let self = self else { return }
            let needsUnlockPassword = wantsUnlock && self.probeStoredPasswordPresence()
            let needsWebDAVPassword = wantsWebDAV && self.hasWebDAVPassword()
            guard needsUnlockPassword || needsWebDAVPassword else {
                DispatchQueue.main.async { [weak self] in
                    guard let self = self else { return }
                    if self.keychainSilentAuthorizationNeedsReview {
                        self.keychainSilentAuthorizationNeedsReview = false
                        self.notifyModernUI()
                        self.exportExternalStatusIfNeeded(force: true)
                    }
                }
                return
            }

            var unlockNeedsReview = false
            if needsUnlockPassword {
                for service in services {
                    let probe = self.retrievePasswordData(service: service, allowInteraction: false)
                    if probe.status == errSecItemNotFound { continue }
                    if probe.status == errSecInteractionNotAllowed {
                        AppLogger.shared.log(.system, "检测到当前版本尚未授予解锁密码钥匙串权限，正在桌面请求一次授权（请点「始终允许」）")
                        let interactive = self.retrievePasswordData(service: service, allowInteraction: true)
                        if service != currentService, let data = interactive.data,
                           let pw = String(data: data, encoding: .utf8) {
                            DispatchQueue.main.async { [weak self] in
                                self?.storePassword(pw, silent: true)
                            }
                            unlockNeedsReview = false
                        } else {
                            // Re-probe silently after the prompt so clicking "Always Allow"
                            // clears the warning while "Allow Once" / "Deny" keeps it visible.
                            unlockNeedsReview = self.retrievePasswordData(service: service, allowInteraction: false).status == errSecInteractionNotAllowed
                        }
                    } else if probe.status == errSecSuccess, service != currentService,
                              let data = probe.data, let pw = String(data: data, encoding: .utf8) {
                        DispatchQueue.main.async { [weak self] in
                            self?.storePassword(pw, silent: true)
                        }
                    }
                    break
                }
            }

            var webdavNeedsReview = false
            var fetchedWebDAV: String? = nil
            if needsWebDAVPassword {
                let webdavProbe = self.readWebDAVPasswordFromKeychain(allowInteraction: false)
                if webdavProbe.status == errSecInteractionNotAllowed {
                    webdavNeedsReview = true
                } else {
                    fetchedWebDAV = webdavProbe.value
                }
            }

            DispatchQueue.main.async { [weak self] in
                guard let self = self else { return }
                if let fetchedWebDAV {
                    self.webDAVPasswordCache = fetchedWebDAV
                }
                self.keychainSilentAuthorizationNeedsReview = unlockNeedsReview || webdavNeedsReview
                self.notifyModernUI()
                self.exportExternalStatusIfNeeded(force: true)
            }
        }
    }


    /// Non-blocking check (never pops UI) returning true if a stored unlock or
    /// auto-backup WebDAV Keychain item currently requires user authorization.
    func isKeychainSilentAuthorizationNeeded() -> Bool {
        // Do not touch Keychain synchronously here. This method is called from
        // BLEUnlockUIStore.refreshNow() on the main thread while constructing the
        // status-item controller. The actual probe runs in the background above.
        return keychainSilentAuthorizationNeedsReview
    }

    /// Triggers an interactive Keychain authorization prompt on the unlocked
    /// desktop so the user can click "Always Allow" once.
    func authorizeKeychainAccessOnDesktop() {
        guard !isScreenLocked() else { return }
        let mode = currentProximityUnlockMode()
        let wantsUnlock = (mode == .password || mode == .adaptive)
        let wantsWebDAV = webDAVConfig().autoBackupEnabled && webDAVPasswordCache == nil
        let services = keychainServiceIdentifiersForLookup()
        let currentService = currentKeychainServiceIdentifier()

        DispatchQueue.global(qos: .utility).async { [weak self] in
            guard let self = self else { return }
            let needsUnlock = wantsUnlock && self.probeStoredPasswordPresence()
            let needsWebDAV = wantsWebDAV && self.hasWebDAVPassword()
            var unlockNeedsReview = false
            if needsUnlock {
                for service in services {
                    let probe = self.retrievePasswordData(service: service, allowInteraction: false)
                    if probe.status == errSecItemNotFound { continue }
                    if probe.status == errSecInteractionNotAllowed {
                        let interactive = self.retrievePasswordData(service: service, allowInteraction: true)
                        if service != currentService, let data = interactive.data,
                           let pw = String(data: data, encoding: .utf8) {
                            DispatchQueue.main.async { [weak self] in
                                self?.storePassword(pw, silent: true)
                            }
                            unlockNeedsReview = false
                        } else {
                            unlockNeedsReview = self.retrievePasswordData(service: service, allowInteraction: false).status == errSecInteractionNotAllowed
                        }
                    }
                    break
                }
            }
            var webdavNeedsReview = false
            var fetchedWebDAV: String? = nil
            if needsWebDAV {
                // Keep the interactive read off the main thread as well. A
                // WebDAV item can carry the same ACL prompt as the unlock
                // password after a rebuild.
                let interactive = self.readWebDAVPasswordFromKeychain(allowInteraction: true)
                fetchedWebDAV = interactive.value
                let silentCheck = self.readWebDAVPasswordFromKeychain(allowInteraction: false)
                webdavNeedsReview = silentCheck.status == errSecInteractionNotAllowed
                if fetchedWebDAV == nil { fetchedWebDAV = silentCheck.value }
            }
            DispatchQueue.main.async { [weak self] in
                guard let self = self else { return }
                if let fetchedWebDAV {
                    self.webDAVPasswordCache = fetchedWebDAV
                }
                self.keychainSilentAuthorizationNeedsReview = unlockNeedsReview || webdavNeedsReview
                self.notifyModernUI()
                self.exportExternalStatusIfNeeded(force: true)
            }
        }
    }

    @objc func askPassword() {
        modernUI?.openPasswordDialog()
    }
    
}
