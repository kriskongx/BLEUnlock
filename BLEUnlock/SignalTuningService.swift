import Foundation
import Cocoa
import IOKit.pwr_mgt

extension AppDelegate {
    func learningScope(for device: UUID) -> LearningScope {
        LearningScope(device: device, profile: activeWiFiProfileID, offset: deviceRSSIOffset(for: device))
    }

    var currentTuning: ProximityTuning {
        ProximityTuning(unlock: ble.unlockRSSI == ble.UNLOCK_DISABLED ? nil : ble.unlockRSSI,
                        lock: ble.lockRSSI == ble.LOCK_DISABLED ? nil : ble.lockRSSI,
                        delay: Int(ble.proximityTimeout))
    }

    var replayContext: ReplayContext {
        let ids = ble.monitoredUUIDs
        return ReplayContext(
            profile: activeWiFiProfileID,
            roles: Dictionary(uniqueKeysWithValues: ids.map { ($0, deviceRole(for: $0)) }),
            offsets: Dictionary(uniqueKeysWithValues: ids.map { ($0, deviceRSSIOffset(for: $0)) }),
            allClose: ble.unlockDeviceLogic == .allClose, allAway: ble.lockDeviceLogic == .allAway,
            maxGap: ble.effectiveSampleGap, lossTimeout: ble.lockOnSignalLoss ? ble.signalTimeout : nil,
            start: replayStart
        )
    }

    func startReplaySegment() {
        replayStart = ProcessInfo.processInfo.systemUptime
        replayGuards.removeAll()
    }

    func captureReplayGuards(at time: TimeInterval, locked: Bool, blocked: Bool) {
        let value = ReplayGuardSample(locked: locked, uptime: time, blocked: blocked,
                                     idle: SystemContextDetector.secondsSinceLastUserInput(),
                                     grace: prefs.bool(forKey: "preventLockWhileActive") ? userActivityGraceSeconds() : nil)
        if let last = replayGuards.last, time - last.uptime < 0.25 { replayGuards.removeLast() }
        replayGuards.append(value)
        let cutoff = time - RSSIChartTimeRange.maxWindowSeconds - 6
        if let first = replayGuards.firstIndex(where: { $0.uptime >= cutoff }), first > 0 {
            replayGuards.removeFirst(first)
        }
    }

    private func refreshAmbientBlockerCacheIfNeeded(at now: TimeInterval) {
        guard !ambientBlockerCheckInFlight, now - lastAmbientBlockerCheckUptime >= 20 else { return }
        let checkWiFi = !trustedWiFiSSIDs().isEmpty
        let checkAudio = isTrustedAudioGuardEnabled() && !trustedAudioDevices().isEmpty
        let trustedAudioList = checkAudio ? trustedAudioDevices() : []
        let trustedWiFiList = checkWiFi ? trustedWiFiSSIDs() : []
        let checkCall = isPreventLockDuringCallEnabled()
        let checkPresentation = prefs.bool(forKey: preventLockDuringPresentationKey)
        let ignoredAssertions = checkPresentation ? ignoredAssertionProcesses() : []
        let appRuleBlocked = activeAppLockGuardRule() != nil

        if appRuleBlocked {
            cachedAmbientLockBlocked = true
            lastAmbientBlockerCheckUptime = now
            return
        }
        guard checkWiFi || checkAudio || checkCall || checkPresentation else {
            cachedAmbientLockBlocked = false
            lastAmbientBlockerCheckUptime = now
            return
        }

        ambientBlockerCheckInFlight = true
        let checkStart = now
        lastAmbientBlockerCheckUptime = checkStart
        DispatchQueue.global(qos: .utility).async { [weak self] in
            var blocked = false
            if !blocked && checkWiFi, let current = self?.currentWiFiSSID() {
                blocked = trustedWiFiList.contains { $0.caseInsensitiveCompare(current) == .orderedSame }
            }
            if !blocked && checkAudio {
                let connected = SystemContextDetector.connectedAudioOutputDeviceNames()
                blocked = connected.contains { dev in
                    trustedAudioList.contains { $0.caseInsensitiveCompare(dev) == .orderedSame }
                }
            }
            if !blocked && checkCall {
                let state = CallMediaDetector.activeCallMediaKind()
                blocked = state.micActive || state.cameraActive
            }
            if !blocked && checkPresentation {
                blocked = Self.hasActiveDisplaySleepAssertion(ignoredProcesses: ignoredAssertions)
            }
            DispatchQueue.main.async { [weak self] in
                guard let self = self else { return }
                if self.lastAmbientBlockerCheckUptime == checkStart {
                    self.cachedAmbientLockBlocked = blocked
                }
                self.ambientBlockerCheckInFlight = false
            }
        }
    }

    private static func hasActiveDisplaySleepAssertion(ignoredProcesses: [String]) -> Bool {
        var assertionsByProcess: Unmanaged<CFDictionary>?
        guard IOPMCopyAssertionsByProcess(&assertionsByProcess) == kIOReturnSuccess,
              let dict = assertionsByProcess?.takeRetainedValue() as? [NSNumber: [[String: Any]]] else {
            return false
        }
        let ownPID = ProcessInfo.processInfo.processIdentifier
        for (pidNum, assertions) in dict {
            let pid = pidNum.int32Value
            if pid == ownPID { continue }
            for assertion in assertions {
                guard let type = assertion[kIOPMAssertionTypeKey as String] as? String else { continue }
                if type == (kIOPMAssertionTypePreventUserIdleDisplaySleep as String) ||
                   type == (kIOPMAssertionTypeNoDisplaySleep as String) {
                    let procName = NSRunningApplication(processIdentifier: pid)?.localizedName ?? "PID \(pid)"
                    if !ignoredProcesses.contains(where: { $0.caseInsensitiveCompare(procName) == .orderedSame }) {
                        return true
                    }
                }
            }
        }
        return false
    }

    func observeSignal(_ uuid: UUID, input: Int, filtered: Int, now: TimeInterval) {
        rssiHistory.append(uuid: uuid, rssi: filtered, uptime: now, inputRSSI: input)
        // Sample guards once for the whole Mac, not once per device or packet.
        if replayGuards.last.map({ now - $0.uptime >= 5 }) ?? true {
            let locked = isScreenLocked()
            let quickBlocked = locked || autoLockPaused || now < preLockSnoozeUntil || !autoLockSchedule().isActive(at: Date())
            let blocked: Bool
            if quickBlocked {
                blocked = true
            } else if ble.shouldLock || (ble.lockRSSI != ble.LOCK_DISABLED && filtered < ble.lockRSSI + 8) {
                let liveBlocked = automaticLockBlocker() != nil
                cachedAmbientLockBlocked = liveBlocked
                lastAmbientBlockerCheckUptime = now
                blocked = liveBlocked
            } else {
                refreshAmbientBlockerCacheIfNeeded(at: now)
                blocked = cachedAmbientLockBlocked
            }
            captureReplayGuards(at: now, locked: locked, blocked: blocked)
        }
        guard signalLearning.enabled, let state = replayGuards.last, !systemSleep else { return }
        let scope = learningScope(for: uuid)
        signalLearning.observe(scope, rssi: input, now: now) {
            if !state.locked && !self.displaySleep && !self.inScreensaver && state.idle + now - state.uptime < 10 {
                return .active
            }
            // Silence cannot teach a distance. Only use fresh readings after
            // confirmed away locks, outside the rapid-manual-unlock window.
            if state.locked, self.lastAutoLockScope == scope, self.lastAutoLockAt > 0,
               now - self.lastAutoLockAt > self.falseLockAdvisor.quickManualUnlockWindowSeconds,
               filtered < self.ble.lockRSSI {
                return .away
            }
            return nil
        }
    }

    func learnConfirmedDeparture(at lockTime: TimeInterval, requestedAt: TimeInterval) {
        guard signalLearning.enabled, let threshold = currentTuning.lock, requestedAt >= replayStart else { return }
        let generation = signalLearning.generation
        let segment = replayStart
        var batches: [LearningScope: [Int]] = [:]
        for uuid in ble.monitoredUUIDs where deviceRole(for: uuid).allowsLock {
            let points = rssiHistory.samples(for: uuid, now: requestedAt, windowSeconds: 30)
                .filter { $0.uptime >= segment }
            let readings = SignalLearning.departureReadings(points, at: requestedAt, threshold: threshold, gap: ble.effectiveSampleGap)
            if !readings.isEmpty { batches[learningScope(for: uuid)] = readings }
        }
        guard !batches.isEmpty else { return }
        // A rapid unlock is a possible correction. Reset, pause, rotation or
        // a profile switch must also invalidate any pending learning batch.
        let delay = falseLockAdvisor.quickManualUnlockWindowSeconds
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
            guard let self, self.signalLearning.generation == generation, self.replayStart == segment,
                  self.lastAutoLockAt == lockTime, self.isScreenLocked() else { return }
            for (scope, readings) in batches {
                self.signalLearning.record(.away, readings: readings, for: scope)
            }
        }
    }

    /// Commit both thresholds together, without feeding any cached reading back
    /// into the proximity engine as though it were a new unlock observation.
    func applyTuning(_ proposed: ProximityTuning, replacing expected: ProximityTuning,
                     context: ReplayContext, undo: Bool = false) -> Bool {
        guard !suppressAutoBackupScheduling, !systemSleep, !isScreenLocked(), pendingScreenLock == nil,
              replayContext == context, currentTuning == expected, expected != proposed else { return false }
        if undo {
            guard let saved = tuningUndo, saved.context == context, saved.applied == expected,
                  saved.previous == proposed else { return false }
        } else {
            guard proposed.canReplace(expected) else { return false }
        }
        cancelAutomaticLockChecks()
        cancelUnlockTimers()
        ble.unlockRSSI = proposed.unlock ?? ble.UNLOCK_DISABLED
        ble.lockRSSI = proposed.lock ?? ble.LOCK_DISABLED
        ble.proximityTimeout = Double(proposed.delay)
        prefs.set(ble.unlockRSSI, forKey: "unlockRSSI")
        prefs.set(ble.lockRSSI, forKey: "lockRSSI")
        prefs.set(proposed.delay, forKey: "lockDelay")
        syncActiveWiFiProfileIfNeeded { profile in
            profile.unlockRSSI = self.ble.unlockRSSI
            profile.lockRSSI = self.ble.lockRSSI
            profile.lockDelay = proposed.delay
        }
        falseLockAdvisor.reset()
        tuningUndo = undo ? nil : TuningUndo(context: context, previous: expected, applied: proposed)
        ble.invalidateTuningEvidence()
        // A device that already timed out may never advertise again. Keep
        // checking its original loss deadline even after dismissing a countdown.
        if ble.shouldLock && ble.lockOnSignalLoss && proposed.lock != nil {
            startAutomaticLockChecks()
        }
        scheduleWebDAVAutoBackupIfNeeded()
        AppLogger.shared.log(.bluetooth, "已更新接近参数，解锁 \(ble.unlockRSSI) dBm，锁屏 \(ble.lockRSSI) dBm，延迟 \(proposed.delay)s")
        notifyModernUI()
        return true
    }
}
