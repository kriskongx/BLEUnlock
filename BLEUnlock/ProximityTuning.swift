import Foundation

/// Nil thresholds preserve disabled features, including the lock-only preset.
struct ProximityTuning: Equatable {
    var unlock: Int?
    var lock: Int?
    var delay: Int

    static let delays = [2, 5, 15, 30, 60, 120, 300]

    func canReplace(_ original: Self) -> Bool {
        guard (unlock == nil) == (original.unlock == nil),
              (lock == nil) == (original.lock == nil),
              lock != nil || delay == original.delay,
              delay == original.delay || Self.delays.contains(delay),
              (lock ?? -100) <= (unlock ?? 1) else { return false }
        return (unlock == original.unlock || (-95 ... -30).contains(unlock ?? 1))
            && (lock == original.lock || (-95 ... -30).contains(lock ?? -100))
    }
}

/// Keep calibration offsets and profiles separate: the same radio may occupy
/// very different parts of the signal range on two desks.
struct LearningScope: Codable, Hashable {
    var device: UUID
    let profile: UUID?
    let offset: Int
}

struct SignalLearning: Codable, Equatable {
    static let minimumNear = 12
    static let minimumAway = 4
    private(set) var near: [Int] = []
    private(set) var away: [Int] = []
    private(set) var corrections: [Int] = []

    enum Observation { case active, away, correction }

    mutating func record(_ kind: Observation, rssi: Int) {
        guard (-126 ..< 0).contains(rssi) else { return }
        switch kind {
        case .active:
            near.append(rssi)
            if near.count > 180 { near.removeFirst() }
        case .away:
            away.append(rssi)
            if away.count > 60 { away.removeFirst() }
        case .correction:
            corrections.append(rssi)
            if corrections.count > 12 { corrections.removeFirst() }
        }
    }

    var hasEnoughSamples: Bool {
        near.count >= Self.minimumNear && away.count >= Self.minimumAway
    }

    /// Select separate weak observations just before departure, never a cached
    /// last-known value. A device can stop advertising immediately after leaving.
    static func departureReadings(_ points: [RSSISamplePoint], at time: TimeInterval,
                                  threshold: Int, gap: TimeInterval) -> [Int] {
        var readings: [Int] = []
        var next = time
        var lastSaved: TimeInterval?
        for sample in points.reversed() where sample.uptime <= time {
            guard next - sample.uptime <= gap, sample.rssi < threshold else { break }
            next = sample.uptime
            guard sample.inputRSSI < threshold, (-126 ..< 0).contains(sample.inputRSSI),
                  lastSaved.map({ $0 - sample.uptime >= 0.8 }) ?? true else { continue }
            readings.append(sample.inputRSSI)
            lastSaved = sample.uptime
            if readings.count == minimumAway { break }
        }
        return readings.reversed()
    }

    /// Reject overlapping ranges instead of inferring that the stronger group
    /// was the desk. A single extreme packet must not widen the unlock radius.
    func suggestion(for current: ProximityTuning) -> ProximityTuning? {
        guard hasEnoughSamples, current.lock != nil || current.unlock != nil else { return nil }
        let desk = near.sorted()
        let distant = away.sorted()
        let deskFloor = desk[desk.count / 10]
        let awayCeiling = distant[distant.count - 1 - distant.count / 10]
        guard deskFloor - awayCeiling >= 8 else { return nil }

        var proposed = current
        if let unlock = current.unlock {
            // Only recommend equal or stronger evidence for automatic unlock.
            proposed.unlock = max(unlock, min(-30, min(unlock + 5, deskFloor - 2)))
        }
        if current.lock != nil {
            let lower = max(-95, awayCeiling + 2)
            let upper = min(deskFloor - 3, (proposed.unlock ?? -30) - 5)
            guard lower <= upper else { return nil }
            var threshold = (lower + upper) / 2
            let repeatedCorrections = corrections.count >= 2
            if repeatedCorrections, let median = DistanceCalibrationCalculator.median(of: corrections) {
                threshold = max(lower, min(threshold, median - 2))
            }
            proposed.lock = threshold
            let jitter = max(DistanceCalibrationCalculator.jitter(of: desk),
                             DistanceCalibrationCalculator.jitter(of: distant))
            proposed.delay = repeatedCorrections || jitter >= 8 ? 15 : (jitter >= 4 ? 5 : 2)
        }
        return proposed.canReplace(current) ? proposed : nil
    }
}

/// Main-thread only. Persist a bounded set of signal values without activity
/// timestamps, network names or the raw replay trace. Excluded from config sync.
final class SignalLearningStore {
    private struct Entry: Codable {
        var scope: LearningScope
        var samples: SignalLearning
    }

    private let defaults: UserDefaults
    private let key = "localSignalLearning"
    private let disabledKey = "disableSignalLearning"
    private var entries: [Entry]
    private var nextCheck: [UUID: TimeInterval] = [:]
    private(set) var enabled: Bool
    private(set) var generation = UUID()

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        self.enabled = !defaults.bool(forKey: disabledKey)
        self.entries = defaults.data(forKey: key).flatMap { try? JSONDecoder().decode([Entry].self, from: $0) } ?? []
    }

    func setEnabled(_ enabled: Bool) {
        generation = UUID()
        self.enabled = enabled
        defaults.set(!enabled, forKey: disabledKey)
        nextCheck.removeAll()
    }

    func samples(for scope: LearningScope) -> SignalLearning {
        entries.first { $0.scope == scope }?.samples ?? SignalLearning()
    }

    func record(_ kind: SignalLearning.Observation, rssi: Int, for scope: LearningScope) {
        record(kind, readings: [rssi], for: scope)
    }

    func record(_ kind: SignalLearning.Observation, readings: [Int], for scope: LearningScope) {
        guard enabled, !readings.isEmpty else { return }
        var values = samples(for: scope)
        for rssi in readings { values.record(kind, rssi: rssi) }
        guard values != samples(for: scope) else { return }
        entries.removeAll { $0.scope == scope }
        entries.append(Entry(scope: scope, samples: values))
        if entries.count > 32 { entries.removeFirst() }
        save()
    }

    /// Sample at most once per 15s per device, even during a burst of advertisements.
    func observe(_ scope: LearningScope, rssi: Int, now: TimeInterval,
                 classify: () -> SignalLearning.Observation?) {
        guard enabled, now >= nextCheck[scope.device, default: 0] else { return }
        nextCheck[scope.device] = now + 15
        if let kind = classify() { record(kind, rssi: rssi, for: scope) }
    }

    func reset(_ scope: LearningScope) {
        generation = UUID()
        entries.removeAll { $0.scope == scope }
        nextCheck.removeValue(forKey: scope.device)
        save()
    }

    func remap(from old: UUID, to new: UUID) {
        guard old != new else { return }
        generation = UUID()
        nextCheck.removeValue(forKey: old)
        let previous = entries.filter { $0.scope.device == old }
        entries.removeAll { $0.scope.device == old }
        for var entry in previous {
            entry.scope.device = new
            if !entries.contains(where: { $0.scope == entry.scope }) { entries.append(entry) }
        }
        save()
    }

    private func save() {
        if entries.isEmpty { defaults.removeObject(forKey: key) }
        else if let data = try? JSONEncoder().encode(entries) { defaults.set(data, forKey: key) }
    }
}

/// The context is also the optimistic concurrency check for Apply and Undo.
struct ReplayContext: Equatable {
    let profile: UUID?
    let roles: [UUID: DeviceRole]
    let offsets: [UUID: Int]
    let allClose: Bool
    let allAway: Bool
    let maxGap: TimeInterval
    let lossTimeout: TimeInterval?
    let start: TimeInterval
}

struct TuningUndo {
    let context: ReplayContext
    let previous: ProximityTuning
    let applied: ProximityTuning
}

struct ReplayGuardSample {
    let locked: Bool
    let uptime: TimeInterval
    let blocked: Bool
    let idle: TimeInterval
    let grace: Int?

    func wouldDefer(at time: TimeInterval, delay: TimeInterval) -> Bool? {
        let age = time - uptime
        guard age >= 0, age <= 6 else { return nil }
        return locked || blocked || UserActivityIdleGuard.shouldDeferLock(
            enabled: grace != nil, idleSeconds: idle + age, graceSeconds: grace ?? 0, lockDelay: delay
        )
    }
}

/// Counts signal conditions, not OS actions. No access to live BLE states, timers,
/// user preferences, scripts, or the Keychain. All devices share one time axis.
struct SignalReplay {
    struct Result: Equatable {
        var away = 0
        var lost = 0
        var close = 0
        var shortDips = 0
        var deferred = 0
        var unknown = 0
    }

    let context: ReplayContext
    let samples: [UUID: [RSSISamplePoint]]
    let end: TimeInterval
    var guards: [ReplayGuardSample]
    private let preparedTraces: [(device: UUID, trace: [RSSISamplePoint])]

    init(context: ReplayContext, samples: [UUID: [RSSISamplePoint]], end: TimeInterval,
         guards: [ReplayGuardSample] = []) {
        self.context = context
        self.samples = samples
        self.end = end
        self.guards = guards
        // Pre-filter each device's ordered trace once so interactive slider drags
        // in SignalTuningSheet do not re-filter full arrays on every dBm step.
        self.preparedTraces = samples.compactMap { device, points in
            guard context.roles[device] != nil else { return nil }
            let trace = points.filter { $0.uptime >= context.start && $0.uptime <= end && (-126 ..< 0).contains($0.inputRSSI) }
            guard !trace.isEmpty else { return nil }
            return (device: device, trace: trace)
        }
    }

    private struct Transition {
        let time: TimeInterval
        let device: UUID
        let close: Bool
        let reason: ProximityLockReason?
    }

    func simulate(_ tuning: ProximityTuning) -> Result {
        var result = Result()
        var changes: [Transition] = []
        let gap = context.maxGap
        let delay = TimeInterval(tuning.delay)
        let unlockThreshold = tuning.unlock ?? tuning.lock ?? 1
        let lockThreshold = tuning.lock ?? tuning.unlock ?? -100
        let lockIDs = Set(context.roles.filter { $0.value.allowsLock }.keys)
        let unlockIDs = Set(context.roles.filter { $0.value.allowsUnlock }.keys)
        for (device, trace) in preparedTraces {
            let canLock = tuning.lock != nil && lockIDs.contains(device)
            let canUnlock = tuning.unlock != nil && unlockIDs.contains(device)
            var evidence = ProximityEvidence()
            var previousClose = false
            var previousReason: ProximityLockReason?
            func emit(_ time: TimeInterval, close: Bool, reason: ProximityLockReason?) {
                guard previousClose != close || previousReason != reason else { return }
                changes.append(Transition(time: time, device: device, close: close, reason: reason))
                previousClose = close
                previousReason = reason
            }
            // The history is ordered. Do not invent evidence before the first
            // packet, after the frozen endpoint or for a device never observed.
            for (index, point) in trace.enumerated() {
                let t = point.uptime
                let next = index + 1 < trace.count ? trace[index + 1].uptime : end.nextUp
                let priorWeak = evidence.weakDuration(now: t, maxSampleGap: gap)
                evidence.observe(rssi: point.inputRSSI, now: t, unlockRSSI: unlockThreshold,
                                 lockRSSI: lockThreshold, maxSampleGap: gap)
                let close = canUnlock && evidence.isStablyClose(now: t, maxSampleGap: gap)
                let weak = evidence.weakDuration(now: t, maxSampleGap: gap)
                if canLock, let priorWeak, priorWeak < delay, weak == nil { result.shortDips += 1 }
                let away = canLock && (weak ?? -1) >= delay
                emit(t, close: close, reason: away ? .away : nil)

                // Include timer firings between packets, even if the device
                // subsequently goes silent. Freshness follows active/passive mode.
                if canLock, let weak, !away {
                    let due = t + (delay - weak)
                    if due < next && due <= t + gap {
                        emit(due, close: false, reason: .away)
                    }
                }
                let staleAt = (t + gap).nextUp
                let lossAt = canLock ? context.lossTimeout.map { t + $0 } : nil
                if staleAt < next && (lossAt == nil || staleAt < lossAt!) {
                    emit(staleAt, close: false, reason: nil)
                }
                if let lossAt, lossAt < next {
                    emit(lossAt, close: false, reason: .lost)
                }
            }
        }

        var close: Set<UUID> = []
        var reasons: [UUID: ProximityLockReason] = [:]
        var wasClose = false
        var wasAway = false
        changes.sort { $0.time < $1.time }
        var guardIndex = 0
        var index = 0
        while index < changes.count {
            let time = changes[index].time
            // Fold simultaneous samples together before evaluating any/all.
            repeat {
                let change = changes[index]
                if change.close { close.insert(change.device) } else { close.remove(change.device) }
                reasons[change.device] = change.reason
                index += 1
            } while index < changes.count && changes[index].time == time
            let nowClose = !close.isEmpty && (!context.allClose || close.count == unlockIDs.count)
            let nowAway = !reasons.isEmpty && (!context.allAway || reasons.count == lockIDs.count)
            if nowClose && !wasClose { result.close += 1 }
            if nowAway && !wasAway {
                let lost = context.allAway ? reasons.values.contains(.lost) : !reasons.values.contains(.away)
                if lost { result.lost += 1 } else { result.away += 1 }
                while guardIndex < guards.count && guards[guardIndex].uptime <= time { guardIndex += 1 }
                let deferred = guardIndex == 0 ? nil : guards[guardIndex - 1].wouldDefer(at: time, delay: delay)
                if deferred == true { result.deferred += 1 }
                if deferred == nil { result.unknown += 1 }
            }
            wasClose = nowClose
            wasAway = nowAway
        }
        return result
    }
}

enum CalibrationWindow {
    static let minimumSamples = 3

    static func readings(from points: [RSSISamplePoint], start: TimeInterval, now: TimeInterval) -> [Int] {
        var last: TimeInterval?
        var values: [Int] = []
        for point in points where point.uptime >= start && point.uptime <= now {
            guard (-126 ..< 0).contains(point.inputRSSI),
                  last.map({ point.uptime - $0 >= 0.25 }) ?? true else { continue }
            last = point.uptime
            values.append(point.inputRSSI)
        }
        return values
    }
}
