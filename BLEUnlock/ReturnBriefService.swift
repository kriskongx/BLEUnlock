import Cocoa

extension AppDelegate {
    func configureReturnBriefs(_ value: ReturnBriefSettings) {
        returnBriefs.configure(value)
        if !returnBriefs.settings.enabled {
            briefUnlockToken = nil
            modernUI?.dismissReturnBrief()
        } else {
            modernUI?.refreshReturnBrief()
        }
        scheduleWebDAVAutoBackupIfNeeded()
    }

    func resetReturnBriefs() {
        briefUnlockToken = nil
        modernUI?.dismissReturnBrief()
        returnBriefs.clear()
    }

    func beginReturnBrief(reason: ProximityLockReason, device: UUID?, locked: Bool) {
        guard returnBriefs.settings.enabled, returnBriefs.active == nil, briefUnlockToken == nil else { return }
        // Use the onset of a continuous weak signal, including any countdown.
        // For loss we only know when the timeout fired, not when the person left.
        let now = Date()
        var elapsed: TimeInterval = 0
        if reason == .away, !locked, let device {
            elapsed = ble.monitoredStates[device]?.evidence.weakDuration(
                now: ProcessInfo.processInfo.systemUptime, maxSampleGap: ble.effectiveSampleGap
            ) ?? 0
        }
        let start = min(now, max(now.addingTimeInterval(-elapsed), returnBriefs.history.first?.endedAt ?? .distantPast))
        returnBriefs.start(at: start, lost: reason == .lost, alreadyLocked: locked)
    }

    func observeBriefPresence(shouldLock: Bool, reason: String, locked: Bool) {
        guard returnBriefs.settings.enabled, !systemSleep, briefUnlockToken == nil else { return }
        if shouldLock && (reason == "away" || reason == "lost") {
            guard returnBriefs.active == nil,
                  let trigger = ble.automaticLockTrigger(idleSeconds: 0, protectWhileActive: false) else { return }
            beginReturnBrief(reason: trigger.reason, device: trigger.device, locked: locked)
        } else if reason == "close", returnBriefs.active != nil,
                  !shouldLock || ble.hasStableUnlockEvidence() {
            if let brief = returnBriefs.reachedDesk(screenLocked: locked), brief.sawUnlock {
                presentReturnBriefIfNeeded(brief)
            }
        }
    }

    func recordBriefEvent(_ kind: ReturnBrief.Kind) {
        guard briefUnlockToken == nil else { return }
        if [.scriptRan, .scriptFailed, .backupSaved, .backupFailed, .uploadSaved, .uploadFailed].contains(kind) {
            guard returnBriefs.active?.isLocked == true else { return }
        }
        returnBriefs.record(kind)
    }

    func hideBriefForLock() {
        briefUnlockToken = nil
        modernUI?.hideReturnBriefWindows()
    }

    func markBriefScreenLocked(relock: Bool = false) {
        // A second lock may interrupt the two-second non-BLE unlock check.
        // Preserve the actual intervening unlock without opening a panel.
        if let observation = briefUnlockToken, returnBriefs.active?.isLocked == true {
            let awayUnlock = !observation.automatic && !ble.hasNearbyMonitoredDevice()
            returnBriefs.record(awayUnlock ? .unusualUnlock : .unlocked, at: observation.date)
        }
        hideBriefForLock()
        returnBriefs.record(relock ? .relocked : .locked)
    }

    /// The existing non-BLE unlock check runs two seconds after the notification.
    /// Keep a token so a re-lock, a reset or a newer unlock invalidates old callbacks.
    func beginBriefUnlock(at date: Date, automatic: Bool) -> BriefUnlockObservation? {
        guard returnBriefs.settings.enabled, returnBriefs.active != nil || returnBriefs.pendingAlert() != nil else { return nil }
        let token = BriefUnlockObservation(date: date, automatic: automatic)
        briefUnlockToken = token
        return token
    }

    func resolveBriefUnlock(_ token: BriefUnlockObservation?, unusual: Bool, nearby: Bool) {
        guard let token, briefUnlockToken == token else { return }
        briefUnlockToken = nil
        guard !isScreenLocked(), !systemSleep else { return }
        let unexpected = unusual || (!token.automatic && !nearby)
        let brief = returnBriefs.unlocked(at: token.date, unusual: unexpected, nearby: nearby)
        guard !unexpected || nearby else { return }
        presentReturnBriefIfNeeded(brief)
    }

    var canDisplayReturnBrief: Bool {
        !systemSleep && !displaySleep && !inScreensaver && !isScreenLocked() &&
            pendingScreenLock == nil && briefUnlockToken == nil && returnBriefs.active?.lastScreenEvent != .unusualUnlock
    }

    func presentReturnBriefIfNeeded(_ latest: ReturnBrief? = nil) {
        guard canDisplayReturnBrief, returnBriefs.settings.enabled else { return }
        returnBriefs.prune()
        if let brief = returnBriefs.pendingAlert() ?? latest, returnBriefs.settings.shouldPresent(brief) {
            modernUI?.showReturnBrief(brief)
        }
    }

    func acknowledgeBrief(_ id: UUID) {
        returnBriefs.acknowledge(id)
        modernUI?.dismissReturnBrief(id: id)
        presentReturnBriefIfNeeded()
    }
}
