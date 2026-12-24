import Foundation

extension FeatureTests {
    static func checkScreenLocks() {
        var request = ScreenLockRequest(source: .automatic(.away), device: UUID(), rssi: -86,
                                        screensaver: false, startedAt: 1)
        expect(request.poll(now: 1, locked: false, canRetry: { true }) == .wait, "Submission alone cannot confirm a lock")
        expect(request.poll(now: 2, locked: true, canRetry: { false }) == .confirmed, "A session lock confirms the request")
        var canceled = request
        expect(canceled.poll(now: 3, locked: false, canRetry: { false }) == .unconfirmed, "Changed guards stop the retry")
        expect(request.poll(now: 3, locked: false, canRetry: { true }) == .retry, "One retry after two seconds")
        expect(request.poll(now: 4, locked: false, canRetry: { true }) == .wait, "No repeat submissions")
        expect(request.poll(now: 5, locked: false, canRetry: { true }) == .unconfirmed, "Timeout must never report success")
        expect(request.poll(now: 5, locked: true, canRetry: { false }) == .confirmed, "A confirmed lock wins over timeout")
        var saver = ScreenLockRequest(source: .manual, device: nil, rssi: nil, screensaver: true, startedAt: 0)
        expect(saver.poll(now: 3, locked: false, canRetry: { true }) == .wait, "Starting the saver is not a lock or immediate retry")
        expect(saver.poll(now: 10, locked: false, canRetry: { true }) == .unconfirmed, "No forced lock in screen saver mode")
        let events = [ActivityEvent(date: Date(), kind: .lockUnconfirmed), ActivityEvent(date: Date(), kind: .lockedAntiTamper)]
        let summary = ActivityHistoryInsightsBuilder.build(from: events)
        expect(summary.todayLocks == 1 && summary.weekAlerts == 1, "Unconfirmed locks count as alerts only")
    }

    static func checkSignalLearning() {
        let defaultsName = "BLEUnlock.tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: defaultsName)!
        defer { defaults.removePersistentDomain(forName: defaultsName) }
        let store = SignalLearningStore(defaults: defaults)
        let scope = LearningScope(device: UUID(), profile: UUID(), offset: 0)
        let other = LearningScope(device: scope.device, profile: nil, offset: 0)
        let offset = LearningScope(device: scope.device, profile: scope.profile, offset: 5)
        let watch = LearningScope(device: UUID(), profile: scope.profile, offset: 0)
        store.observe(scope, rssi: -53, now: 0) { .active }
        store.observe(scope, rssi: -60, now: 2) { .active }
        store.observe(scope, rssi: -45, now: 15) { nil }
        store.record(.away, rssi: 0, for: scope)
        expect(store.samples(for: scope).near == [-53] && store.samples(for: scope).away.isEmpty,
               "Throttle bursts, skip invalid readings and do not infer presence from silence")
        expect([other, offset, watch].allSatisfy { store.samples(for: $0) == SignalLearning() },
               "Learning must be private to device, context and offset")
        let settings = ProximityTuning(unlock: -65, lock: -75, delay: 5)
        expect(store.samples(for: scope).suggestion(for: settings) == nil, "Do not guess from a single packet")
        for _ in 1 ..< SignalLearning.minimumNear { store.record(.active, rssi: -52, for: scope) }
        for _ in 0 ..< SignalLearning.minimumAway { store.record(.away, rssi: -87, for: scope) }
        let first = store.samples(for: scope)
        let suggestion = first.suggestion(for: settings)
        expect(suggestion?.unlock == -60 && suggestion?.delay == 2, "Stable evidence can tighten thresholds in bounded steps")
        expect((suggestion?.lock ?? 0) < -55 && (suggestion?.lock ?? 0) >= -85, "Lock threshold stays in the observed gap")
        let strict = ProximityTuning(unlock: -40, lock: -80, delay: 5)
        expect(first.suggestion(for: strict)?.unlock == -40, "Learning must not relax an existing unlock threshold")
        let lockOnly = ProximityTuning(unlock: nil, lock: -70, delay: 5)
        let proposed = first.suggestion(for: lockOnly)
        expect(proposed != nil && proposed?.unlock == nil, "Lock-only is preserved")
        expect(!settings.canReplace(lockOnly), "A stale draft cannot enable automatic unlocking")
        expect(!ProximityTuning(unlock: -81, lock: -80, delay: 5).canReplace(settings), "Reject reversed thresholds")
        expect(!ProximityTuning(unlock: -50, lock: -80, delay: 0).canReplace(settings), "Reject unsupported delay")
        store.record(.correction, rssi: -75, for: scope)
        store.record(.correction, rssi: -77, for: scope)
        let corrected = store.samples(for: scope).suggestion(for: settings)
        expect(corrected?.lock == -78 && corrected?.delay == 15, "Corrections should inform threshold and delay")
        var overlapping = first
        overlapping.record(.away, rssi: -53)
        expect(overlapping.suggestion(for: settings) == nil, "Overlapping samples are inconclusive")
        for _ in 0..<240 { overlapping.record(.active, rssi: -53) }
        expect(overlapping.near.count == 180, "Long-term learning must be bounded")
        store.setEnabled(false)
        store.observe(watch, rssi: -70, now: 100) { .active }
        store.record(.correction, rssi: -80, for: watch)
        let restored = SignalLearningStore(defaults: defaults)
        expect(!restored.enabled && restored.samples(for: watch) == SignalLearning(), "Pausing survives a restart and stops all collection")
        expect(restored.samples(for: scope) == store.samples(for: scope), "Local signal data should survive a restart")
        restored.remap(from: scope.device, to: watch.device)
        expect(restored.samples(for: watch).corrections.count == 2 && restored.samples(for: scope) == SignalLearning(),
               "A rotation retains the correct samples")
        restored.reset(watch)
        expect(SignalLearningStore(defaults: defaults).samples(for: watch) == SignalLearning(), "Reset must remove stored data")

        let readings = [RSSISamplePoint(uptime: 0, rssi: -50),
                        RSSISamplePoint(uptime: 1, rssi: -82),
                        RSSISamplePoint(uptime: 2, rssi: -83),
                        RSSISamplePoint(uptime: 2.2, rssi: -85),
                        RSSISamplePoint(uptime: 4, rssi: -84)]
        expect(SignalLearning.departureReadings(readings, at: 5, threshold: -80, gap: 5) == [-82, -85, -84],
               "Confirmed departures can use recent distinct readings even if advertising stops")
        expect(SignalLearning.departureReadings(readings, at: 10, threshold: -80, gap: 5).isEmpty,
               "A stale signal must not teach distance")
        expect(SignalLearning.departureReadings(readings, at: 10, threshold: -80, gap: 12).count == 3,
               "Allow sparse but fresh passive readings")
        expect(CalibrationWindow.readings(from: readings, start: 1, now: 3) == [-82, -83],
               "Wizard samples should exclude stale, future and burst readings")
        expect(CalibrationWindow.readings(from: readings, start: 5, now: 10).isEmpty,
               "Do not repeat a cached value while waiting for the next advertisement")
        let generation = restored.generation
        restored.reset(scope)
        expect(generation != restored.generation, "Reset invalidates delayed learning")
        var advisor = FalseLockAdvisor()
        advisor.select(scope)
        advisor.recordCountdownCanceled(at: 0, rssi: -88)
        advisor.select(other)
        advisor.recordCountdownCanceled(at: 1, rssi: -71)
        expect(advisor.suggestion(now: 2, currentLockRSSI: -70) == nil, "Never combine possible false locks across scopes")
        advisor.recordCountdownCanceled(at: 3, rssi: -71)
        expect(advisor.suggestion(now: 4, currentLockRSSI: -70)?.recommendedLockRSSI == -72,
               "Use a small change for a shallow dip")
    }
}

extension FeatureTests {
    static func checkSignalReplay() {
        let a = UUID(), b = UUID()
        let settings = ProximityTuning(unlock: -60, lock: -80, delay: 2)
        func points(_ signals: [Int]) -> [RSSISamplePoint] {
            signals.enumerated().map { RSSISamplePoint(uptime: Double($0.offset), rssi: $0.element) }
        }
        func play(_ inputs: [UUID: [RSSISamplePoint]], end: TimeInterval = 10,
                  roles: [UUID: DeviceRole]? = nil, all: Bool = false,
                  gap: TimeInterval = 5, timeout: TimeInterval? = nil,
                  guards: [ReplayGuardSample] = []) -> SignalReplay {
            let context = ReplayContext(profile: nil, roles: roles ?? [a: .both], offsets: [:], allClose: all,
                                        allAway: all, maxGap: gap, lossTimeout: timeout, start: 0)
            return SignalReplay(context: context, samples: inputs, end: end, guards: guards)
        }
        let clear = ReplayGuardSample(locked: false, uptime: 1, blocked: false, idle: 20, grace: 15)
        let busy = ReplayGuardSample(locked: false, uptime: 3, blocked: false, idle: 1, grace: 15)
        let desk = points([-53, -54, -56, -53, -50, -55, -54, -55, -56, -55])
        let walking = points([-55, -54, -88, -88, -88, -89, -88, -52, -52, -53])
        let run = play([a: walking], guards: [clear, busy])
        let base = run.simulate(settings)
        expect(base.close == 2 && base.away == 1 && base.lost == 0, "Count distinct approach and departure transitions")
        expect(base.deferred == 1 && base.unknown == 0, "Use the latest known activity guard")
        let longerDelay = ProximityTuning(unlock: -60, lock: -80, delay: 15)
        let longer = run.simulate(longerDelay)
        expect(longer.shortDips == 1 && longer.away == 0, "Replayed longer delay should turn a departure into a short dip")
        expect(run.simulate(settings) == base, "Repeated simulations must not mutate evidence")
        expect(play([a: walking], end: 4).simulate(settings).away == 0, "No future samples in a frozen view")
        expect(play([a: walking], guards: [clear]).simulate(settings).deferred == 0, "Allow an idle departure")
        expect(play([a: walking]).simulate(settings).unknown == 1, "Missing guard snapshots must remain unknown")
        expect(play([a: []], end: 70, timeout: 30).simulate(settings) == SignalReplay.Result(), "No phantom event from empty history")
        expect(play([a: desk], end: 70, timeout: 30).simulate(settings).lost == 1, "Include loss timer after the last actual packet")
        expect(play([a: desk], end: 70).simulate(settings).lost == 0, "Respect disabled loss locking")
        expect(play([a: walking], end: 10, roles: [a: .unlockOnly]).simulate(settings).away == 0, "Respect unlock-only roles")
        expect(play([a: desk], roles: [a: .lockOnly]).simulate(settings).close == 0, "Respect lock-only roles")
        let pair: [UUID: DeviceRole] = [a: .both, b: .both]
        expect(play([a: walking, b: desk], roles: pair, all: true).simulate(settings).away == 0, "One device remains nearby")
        expect(play([a: walking, b: desk], roles: pair).simulate(settings).away == 1, "Any-away must fire")
        expect(play([a: walking, b: walking], roles: pair, all: true).simulate(settings).away == 1, "Coalesce simultaneous devices")
        expect(play([a: walking], roles: pair, all: true).simulate(settings).close == 0, "A missing device cannot satisfy all-close")
        let sparse = [RSSISamplePoint(uptime: 0, rssi: -50), RSSISamplePoint(uptime: 8, rssi: -52)]
        expect(play([a: sparse]).simulate(settings).close == 0, "Active mode forgets stale observations")
        expect(play([a: sparse], gap: 12).simulate(settings).close == 1, "Passive mode allows sparse samples")
        let hist = RSSIHistoryStore()
        hist.append(uuid: a, rssi: -85, uptime: 0, inputRSSI: -50)
        hist.append(uuid: a, rssi: -85, uptime: 0.1, inputRSSI: -49)
        hist.append(uuid: a, rssi: -85, uptime: 1, inputRSSI: -49)
        hist.append(uuid: a, rssi: -84, uptime: 8, inputRSSI: -85)
        let captured = hist.samples(for: a, now: 2)
        expect(captured.count == 3 && captured.map(\.inputRSSI) == [-50, -49, -49], "Preserve raw calibrated inputs and exclude future values")
        expect(play([a: captured]).simulate(settings).close == 1, "Do not double-filter chart samples")

        // Verify amortized head-index compaction preserves exact cap and newest samples
        let compactHist = RSSIHistoryStore(windowSeconds: 3600, maxSamplesPerDevice: 100)
        for i in 0..<700 {
            compactHist.append(uuid: a, rssi: -60 - (i % 10), uptime: Double(i))
        }
        let compacted = compactHist.samples(for: a, now: 700)
        expect(compacted.count == 100 && compacted.first?.uptime == 600 && compacted.last?.uptime == 699,
               "Compacted RSSIHistoryStore must retain exact newest cap")
        let disabled = ProximityTuning(unlock: nil, lock: nil, delay: 5)
        expect(run.simulate(disabled) == SignalReplay.Result(), "Disabled features must stay off")

        var prior = ProximityEvidence()
        for time in 0...2 { prior.observe(rssi: -50, now: Double(time), unlockRSSI: -60, lockRSSI: -80) }
        prior.expireSignal()
        expect(!prior.isStablyClose(now: 2), "Applying a draft must invalidate even fresh unlock evidence")
        expect(prior.lockReason(now: 31, awayDelay: 2, signalTimeout: 30) == nil &&
               prior.lockReason(now: 32, awayDelay: 2, signalTimeout: 30) == .lost,
               "Discarding pre-edit readings preserves the original signal-loss deadline")
        let changedProfile = ReplayContext(profile: UUID(), roles: [a: .both], offsets: [:], allClose: false,
                                           allAway: false, maxGap: 5, lossTimeout: 30, start: 11)
        let frozen = SignalReplay(context: changedProfile, samples: [a: walking], end: 10)
        expect(frozen.simulate(settings) == SignalReplay.Result(), "Do not replay frozen samples from a previous profile")

        // Verify staleness boundary does not overwrite .lost when lossTimeout <= maxGap (passive mode)
        let passiveShortTimeout = play([a: [RSSISamplePoint(uptime: 0, rssi: -50)]], end: 20, gap: 12, timeout: 10)
        expect(passiveShortTimeout.simulate(settings).lost == 1,
               "Passive mode with lossTimeout <= maxGap must preserve signal-loss event at t + lossTimeout")
    }
}
