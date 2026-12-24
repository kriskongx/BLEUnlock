import Cocoa

extension AppDelegate {
    /// All lock paths share one in-flight request. Do not emit lock events from
    /// the submission path: neither opening a saver nor a zero return code proves a lock.
    func requestScreenLock(_ source: ScreenLockRequest.Source, device: UUID? = nil, rssi: Int? = nil) {
        guard pendingScreenLock == nil, !systemSleep, !isScreenLocked() else { return }
        if case .automatic(let reason) = source {
            beginReturnBrief(reason: reason, device: device, locked: false)
        }
        cancelAutomaticLockChecks()
        cancelUnlockTimers()
        pendingLockDevice = nil
        pendingLockDeviceRSSI = nil
        let request = ScreenLockRequest(source: source, device: device, rssi: rssi,
                                        screensaver: prefs.bool(forKey: "screensaver"),
                                        startedAt: ProcessInfo.processInfo.systemUptime)
        pendingScreenLock = request
        let timer = Timer(timeInterval: 0.25, repeats: true) { [weak self] _ in
            self?.checkScreenLockConfirmation()
        }
        lockConfirmationTimer = timer
        RunLoop.main.add(timer, forMode: .common)
        if request.screensaver {
            let url = URL(fileURLWithPath: "/System/Library/CoreServices/ScreenSaverEngine.app")
            if !NSWorkspace.shared.open(url) {
                finishScreenLock(confirmed: false)
                return
            }
        } else {
            submitImmediateLock()
        }
        checkScreenLockConfirmation()
    }

    private func submitImmediateLock() {
        let status = SACLockScreenImmediate()
        if status != 0 {
            AppLogger.shared.log(.lock, "锁屏请求返回错误 \(status)，等待系统状态确认")
        }
    }

    func cancelPendingScreenLock() {
        lockConfirmationTimer?.invalidate()
        lockConfirmationTimer = nil
        pendingScreenLock = nil
    }

    func checkScreenLockConfirmation() {
        guard var request = pendingScreenLock else { return }
        let source = request.source
        let action = request.poll(now: ProcessInfo.processInfo.systemUptime, locked: isScreenLocked()) {
            guard !self.systemSleep, !self.prefs.bool(forKey: "screensaver") else { return false }
            switch source {
            case .manual: return true
            case .antiTamper:
                return self.isAntiTamperRelockOnIntruderEnabled() && !self.ble.hasNearbyMonitoredDevice()
            case .automatic(let reason):
                guard let trigger = self.currentAutomaticLockTrigger() else { return false }
                return trigger.reason == reason && trigger.device == self.pendingScreenLock?.device
            }
        }
        switch action {
        case .wait: break
        case .retry:
            pendingScreenLock = request
            AppLogger.shared.log(.lock, "系统尚未确认锁屏，重试一次")
            submitImmediateLock()
        case .confirmed: finishScreenLock(confirmed: true)
        case .unconfirmed: finishScreenLock(confirmed: false)
        }
    }

    private func finishScreenLock(confirmed: Bool) {
        guard let request = pendingScreenLock else { return }
        cancelPendingScreenLock()
        let now = ProcessInfo.processInfo.systemUptime
        guard confirmed else {
            let detail = request.screensaver ? t("ui_lock_saver_unconfirmed") : t("ui_lock_check_screen")
            AppLogger.shared.log(.lock, "未能确认系统锁屏，未发送成功事件。\(detail)")
            recordActivity(.lockUnconfirmed, device: request.device, rssi: request.rssi, detail: detail)
            notifyLockUnconfirmed()
            modernUI?.showStatusToast(symbol: "exclamationmark.triangle.fill", isGreen: false,
                                      title: t("ui_lock_unconfirmed"), subtitle: detail)
            // Repeated weak packets must not create a tight request/alert loop.
            if case .automatic = request.source, ble.shouldLock {
                automaticLockRetryAfter = now + 60
                if !request.screensaver { startAutomaticLockChecks() }
            }
            return
        }

        AppLogger.shared.log(.lock, "系统已确认锁屏")
        markBriefScreenLocked(relock: request.source == .antiTamper)
        automaticLockRetryAfter = 0
        if request.source != .antiTamper {
            pauseNowPlaying()
            muteAudioIfConfigured()
        }
        switch request.source {
        case .manual:
            manualLock = true
            let grace = manualLockGraceSeconds()
            manualLockGraceUntil = grace > 0 ? now + Double(grace) : 0
            recordActivity(.lockedManual)
            runScript("manual")
        case .automatic(let reason):
            lastAutoLockAt = now
            lastAutoLockRSSI = request.rssi
            lastAutoLockScope = reason == .away ? request.device.map { learningScope(for: $0) } : nil
            if reason == .away { learnConfirmedDeparture(at: now, requestedAt: request.startedAt) }
            recordActivity(reason == .lost ? .lockedSignalLost : .lockedAway, device: request.device, rssi: request.rssi)
            notifyUser(reason.rawValue)
            runScript(reason.rawValue, device: request.device, deviceRSSI: request.rssi)
        case .antiTamper:
            recordActivity(.lockedAntiTamper)
        }
        if !request.screensaver && prefs.bool(forKey: "sleepDisplay") {
            sleepDisplay()
        }
    }
}
