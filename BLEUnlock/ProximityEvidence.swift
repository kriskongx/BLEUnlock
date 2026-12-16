import Foundation

enum ProximityLockReason: String {
    case away, lost
}

/// Only valid, recent observations may establish proximity. Time uses system uptime.
struct ProximityEvidence {
    private var samples: [Int] = []
    private var closeSince: TimeInterval?
    private var closeSampleCount = 0
    private var rawCloseSince: TimeInterval?
    private var rawCloseCount = 0
    private var weakSince: TimeInterval?
    private var startedAt: TimeInterval?
    private(set) var lastSampleAt: TimeInterval?
    private(set) var filteredRSSI: Int?
    static let maximumSampleGap: TimeInterval = 5
    static let passiveMaximumSampleGap: TimeInterval = 12
    private static let medianWindowSize = 3

    init(startedAt: TimeInterval? = nil) {
        self.startedAt = startedAt
    }

    @discardableResult
    mutating func observe(
        rssi: Int,
        now: TimeInterval,
        unlockRSSI: Int,
        lockRSSI: Int,
        maxSampleGap: TimeInterval = ProximityEvidence.maximumSampleGap
    ) -> Bool {
        guard (-126..<0).contains(rssi) else { return false }
        if let last = lastSampleAt, now - last > maxSampleGap {
            self = Self()
        }
        samples.append(rssi)
        if samples.count > Self.medianWindowSize { samples.removeFirst() }
        let filtered = samples.sorted()[(samples.count - 1) / 2]
        filteredRSSI = filtered
        lastSampleAt = now

        if rssi >= unlockRSSI {
            if rawCloseSince == nil { rawCloseSince = now }
            rawCloseCount += 1
        } else {
            rawCloseSince = nil
            rawCloseCount = 0
        }

        if filtered >= unlockRSSI {
            if closeSince == nil { closeSince = now }
            closeSampleCount += 1
        } else {
            closeSince = nil
            closeSampleCount = 0
        }
        if filtered < lockRSSI {
            if weakSince == nil { weakSince = now }
        } else {
            weakSince = nil
        }
        return true
    }

    func isStablyClose(now: TimeInterval, maxSampleGap: TimeInterval = ProximityEvidence.maximumSampleGap) -> Bool {
        guard let since = closeSince, isFresh(now: now, maxSampleGap: maxSampleGap) else { return false }
        if closeSampleCount >= 2 && now - since >= 0.6 {
            return true
        }
        // When approaching from far away, the 2nd consecutive close sample flips
        // the 3-sample median above unlockRSSI; accept it once raw close evidence
        // has persisted across >= 2 samples and >= 0.6s (prevents 10-15s lag in passive mode
        // while still rejecting any isolated single-sample spike).
        if let rawSince = rawCloseSince, rawCloseCount >= 2 && now - rawSince >= 0.6 {
            return true
        }
        return false
    }

    func isWeak(now: TimeInterval, delay: TimeInterval, maxSampleGap: TimeInterval = ProximityEvidence.maximumSampleGap) -> Bool {
        guard let since = weakSince, isFresh(now: now, maxSampleGap: maxSampleGap) else { return false }
        return now - since >= delay
    }

    func weakDuration(now: TimeInterval, maxSampleGap: TimeInterval = ProximityEvidence.maximumSampleGap) -> TimeInterval? {
        guard let since = weakSince, isFresh(now: now, maxSampleGap: maxSampleGap) else { return nil }
        return max(0, now - since)
    }

    func sampleAge(now: TimeInterval) -> TimeInterval? {
        guard let last = lastSampleAt else { return nil }
        return max(0, now - last)
    }

    /// Returns true if a recent calibrated sample exists at or above `lockRSSI`
    /// (including the desk hysteresis zone between `lockRSSI` and `unlockRSSI`).
    func isNearby(now: TimeInterval, lockRSSI: Int, maxSampleAge: TimeInterval = 15.0) -> Bool {
        guard let age = sampleAge(now: now), age <= maxSampleAge,
              let rssi = filteredRSSI else { return false }
        return rssi >= lockRSSI
    }

    func lockReason(
        now: TimeInterval,
        awayDelay: TimeInterval,
        signalTimeout: TimeInterval,
        maxSampleGap: TimeInterval = ProximityEvidence.maximumSampleGap
    ) -> ProximityLockReason? {
        if isWeak(now: now, delay: awayDelay, maxSampleGap: maxSampleGap) { return .away }
        if let last = lastSampleAt ?? startedAt, now - last >= signalTimeout { return .lost }
        return nil
    }

    /// True while the device has no confirmed lock reason yet but its last
    /// observation (or monitoring start) is still inside `signalTimeout`, i.e.
    /// it will turn into `.lost` on its own if no further sample arrives.
    func isAwaitingSignalLoss(now: TimeInterval, signalTimeout: TimeInterval) -> Bool {
        guard let last = lastSampleAt ?? startedAt else { return false }
        return now - last < signalTimeout
    }

    mutating func expireSignal() {
        samples.removeAll()
        closeSince = nil
        closeSampleCount = 0
        rawCloseSince = nil
        rawCloseCount = 0
        weakSince = nil
        filteredRSSI = nil
        // Keep the last valid timestamp so a real, prolonged loss remains detectable.
    }

    private func isFresh(now: TimeInterval, maxSampleGap: TimeInterval) -> Bool {
        guard let last = lastSampleAt else { return false }
        return now - last <= maxSampleGap
    }
}

struct AutomaticLockDecision: Equatable {
    let reason: ProximityLockReason
    let triggeringIndex: Int
}

enum AutomaticLockSafety {
    static func decision(evidence: [ProximityEvidence], requireAllAway: Bool,
                         now: TimeInterval, idleSeconds: TimeInterval,
                         awayDelay: TimeInterval, signalTimeout: TimeInterval,
                         lockOnSignalLoss: Bool = true, protectWhileActive: Bool = false,
                         maxSampleGap: TimeInterval = ProximityEvidence.maximumSampleGap) -> AutomaticLockDecision? {
        guard !evidence.isEmpty else { return nil }
        let reasons = evidence.map {
            $0.lockReason(now: now, awayDelay: awayDelay, signalTimeout: signalTimeout, maxSampleGap: maxSampleGap)
        }
        // Some Android devices stop advertising while asleep. Users may choose
        // to treat silence as unknown, without changing the default loss policy.
        let eligible = reasons.map { reason -> ProximityLockReason? in
            reason == .lost && !lockOnSignalLoss ? nil : reason
        }
        if requireAllAway && eligible.contains(where: { $0 == nil }) { return nil }
        let confirmed = eligible.compactMap { $0 }
        guard !confirmed.isEmpty else { return nil }
        let reason: ProximityLockReason = requireAllAway
            ? (confirmed.contains(.lost) ? .lost : .away)
            : (confirmed.contains(.away) ? .away : .lost)
        if protectWhileActive {
            let idleRequired = reason == .lost ? max(signalTimeout, awayDelay) : awayDelay
            guard idleSeconds >= idleRequired else { return nil }
        }
        let matchingIndices = eligible.indices.filter { eligible[$0] == reason }
        let triggeringIndex: Int
        if requireAllAway {
            // In all-away mode, point to the LAST device that completed the
            // away/lost condition (most recently seen), not one absent for hours.
            triggeringIndex = matchingIndices.max { a, b in
                (evidence[a].lastSampleAt ?? -Double.greatestFiniteMagnitude) < (evidence[b].lastSampleAt ?? -Double.greatestFiniteMagnitude)
            } ?? matchingIndices[0]
        } else if reason == .away {
            triggeringIndex = matchingIndices.min { a, b in
                (evidence[a].filteredRSSI ?? Int.min) < (evidence[b].filteredRSSI ?? Int.min)
            } ?? matchingIndices[0]
        } else {
            triggeringIndex = matchingIndices.min { a, b in
                (evidence[a].lastSampleAt ?? -Double.greatestFiniteMagnitude) < (evidence[b].lastSampleAt ?? -Double.greatestFiniteMagnitude)
            } ?? matchingIndices[0]
        }
        return AutomaticLockDecision(reason: reason, triggeringIndex: triggeringIndex)
    }

    static func reason(evidence: [ProximityEvidence], requireAllAway: Bool,
                       now: TimeInterval, idleSeconds: TimeInterval,
                       awayDelay: TimeInterval, signalTimeout: TimeInterval,
                       lockOnSignalLoss: Bool = true, protectWhileActive: Bool = false,
                       maxSampleGap: TimeInterval = ProximityEvidence.maximumSampleGap) -> ProximityLockReason? {
        decision(evidence: evidence, requireAllAway: requireAllAway,
                 now: now, idleSeconds: idleSeconds,
                 awayDelay: awayDelay, signalTimeout: signalTimeout,
                 lockOnSignalLoss: lockOnSignalLoss, protectWhileActive: protectWhileActive,
                 maxSampleGap: maxSampleGap)?.reason
    }
}
