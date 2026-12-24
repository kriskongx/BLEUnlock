import Foundation
import Combine

struct BriefUnlockObservation: Equatable {
    let id = UUID()
    let date: Date
    let automatic: Bool
}

struct ReturnBriefSettings: Codable, Equatable {
    static let intervals = [0, 1, 3, 5, 10, 15, 30, 60]
    static let dismissIntervals = [3, 5, 8, 10, 15, 30]
    static let defaultDismissSeconds = 8
    var enabled = true
    var minimumMinutes = 5
    var alertsOnly = false
    var showSecurity = true
    var showPower = true
    var showBackups = true
    var showScripts = true
    var showMedia = true
    var showToday = true
    var dismissSeconds = 8

    init(enabled: Bool = true, minimumMinutes: Int = 5, alertsOnly: Bool = false,
         showSecurity: Bool = true, showPower: Bool = true, showBackups: Bool = true,
         showScripts: Bool = true, showMedia: Bool = true, showToday: Bool = true,
         dismissSeconds: Int = 8) {
        self.enabled = enabled
        self.minimumMinutes = minimumMinutes
        self.alertsOnly = alertsOnly
        self.showSecurity = showSecurity
        self.showPower = showPower
        self.showBackups = showBackups
        self.showScripts = showScripts
        self.showMedia = showMedia
        self.showToday = showToday
        self.dismissSeconds = dismissSeconds
    }

    private enum CodingKeys: String, CodingKey {
        case enabled, minimumMinutes, alertsOnly, showSecurity, showPower, showBackups
        case showScripts, showMedia, showToday, dismissSeconds
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        enabled = try container.decodeIfPresent(Bool.self, forKey: .enabled) ?? true
        minimumMinutes = try container.decodeIfPresent(Int.self, forKey: .minimumMinutes) ?? 5
        alertsOnly = try container.decodeIfPresent(Bool.self, forKey: .alertsOnly) ?? false
        showSecurity = try container.decodeIfPresent(Bool.self, forKey: .showSecurity) ?? true
        showPower = try container.decodeIfPresent(Bool.self, forKey: .showPower) ?? true
        showBackups = try container.decodeIfPresent(Bool.self, forKey: .showBackups) ?? true
        showScripts = try container.decodeIfPresent(Bool.self, forKey: .showScripts) ?? true
        showMedia = try container.decodeIfPresent(Bool.self, forKey: .showMedia) ?? true
        showToday = try container.decodeIfPresent(Bool.self, forKey: .showToday) ?? true
        dismissSeconds = try container.decodeIfPresent(Int.self, forKey: .dismissSeconds) ?? Self.defaultDismissSeconds
    }

    var validated: Self {
        var copy = self
        if !Self.intervals.contains(minimumMinutes) { copy.minimumMinutes = 5 }
        if !Self.dismissIntervals.contains(dismissSeconds) { copy.dismissSeconds = Self.defaultDismissSeconds }
        return copy
    }

    func shouldPresent(_ brief: ReturnBrief) -> Bool {
        guard enabled, brief.endedAt != nil, brief.sawUnlock else { return false }
        if brief.hasAlerts { return !brief.acknowledged }
        return !alertsOnly && brief.duration >= Double(minimumMinutes) * 60
    }
}

/// A brief retains only event types and local timestamps. No device names,
/// script content, credentials, file paths or guest identity are stored.
struct ReturnBrief: Codable, Identifiable, Equatable {
    enum Kind: String, Codable {
        case away, lost, locked, alreadyLocked, relocked, unconfirmed
        case unusualUnlock, unplugged, pluggedIn, mediaPaused
        case backupSaved, backupFailed, uploadSaved, uploadFailed, scriptRan, scriptFailed
        case approached, unlocked

        var isAlert: Bool {
            switch self {
            case .unusualUnlock, .unconfirmed, .unplugged, .backupFailed, .uploadFailed, .scriptFailed:
                return true
            default: return false
            }
        }

        func isVisible(in settings: ReturnBriefSettings) -> Bool {
            switch self {
            case .unplugged, .pluggedIn: return settings.showPower
            case .backupSaved, .backupFailed, .uploadSaved, .uploadFailed: return settings.showBackups
            case .scriptRan, .scriptFailed: return settings.showScripts
            case .mediaPaused: return settings.showMedia
            default: return settings.showSecurity
            }
        }
    }

    struct Event: Codable, Equatable {
        let kind: Kind
        let date: Date
    }

    let id: UUID
    let startedAt: Date
    private(set) var events: [Event]
    fileprivate(set) var endedAt: Date?
    fileprivate(set) var acknowledged = false
    private(set) var omitted = 0

    init(startedAt: Date, lost: Bool) {
        id = UUID()
        self.startedAt = startedAt
        events = [Event(kind: lost ? .lost : .away, date: startedAt)]
    }

    var duration: TimeInterval { max(0, (endedAt ?? startedAt).timeIntervalSince(startedAt)) }

    func duration(within day: Date, calendar: Calendar = .current) -> TimeInterval? {
        guard let end = endedAt, let interval = calendar.dateInterval(of: .day, for: day),
              end > interval.start, startedAt < interval.end else { return nil }
        return max(0, min(interval.end, end).timeIntervalSince(max(interval.start, startedAt)))
    }
    var hasAlerts: Bool { events.contains { $0.kind.isAlert } }
    var needsAcknowledgement: Bool { hasAlerts && !acknowledged }
    var sawUnlock: Bool { events.contains { $0.kind == .unlocked || $0.kind == .unusualUnlock } }
    var firstLock: Event? { events.first { [.locked, .alreadyLocked, .relocked].contains($0.kind) } }
    var lastScreenEvent: Kind? {
        events.last { [.locked, .alreadyLocked, .relocked, .unlocked, .unusualUnlock].contains($0.kind) }?.kind
    }
    var isLocked: Bool {
        guard let lastScreenEvent else { return false }
        return [.locked, .alreadyLocked, .relocked].contains(lastScreenEvent)
    }
    var lockDelay: Int? {
        guard let firstLock, firstLock.kind == .locked else { return nil }
        return Int(max(0, firstLock.date.timeIntervalSince(startedAt)).rounded())
    }

    static func preview(alert: Bool, now: Date = Date()) -> ReturnBrief {
        let start = now.addingTimeInterval(-26 * 60)
        var brief = ReturnBrief(startedAt: start, lost: false)
        brief.add(.locked, at: start.addingTimeInterval(8))
        brief.add(.mediaPaused, at: start.addingTimeInterval(9))
        if alert { brief.add(.unplugged, at: start.addingTimeInterval(380)) }
        brief.add(.backupSaved, at: start.addingTimeInterval(738))
        brief.add(.scriptRan, at: start.addingTimeInterval(925))
        brief.add(.approached, at: now.addingTimeInterval(-4))
        brief.add(.unlocked, at: now)
        brief.endedAt = now
        return brief
    }

    fileprivate mutating func add(_ kind: Kind, at date: Date) {
        guard endedAt == nil, date >= startedAt else { return }
        if kind == .locked || kind == .alreadyLocked || kind == .relocked {
            guard !isLocked else { return }
        }
        if kind == .approached || kind == .mediaPaused {
            guard !events.contains(where: { $0.kind == kind }) else { return }
        }
        // Keep the departure, first lock and security events even if a script loops.
        if events.count >= 128 {
            omitted += 1
            if let index = events.firstIndex(where: { [.scriptRan, .backupSaved, .uploadSaved, .pluggedIn].contains($0.kind) }) {
                events.remove(at: index)
            } else if let index = events.indices.dropFirst().first(where: { i in
                events[i] != firstLock && events[(i+1)...].contains { $0.kind == events[i].kind }
            }) {
                events.remove(at: index)
            } else {
                return
            }
        }
        let event = Event(kind: kind, date: date)
        if let index = events.firstIndex(where: { $0.date > date }) { events.insert(event, at: index) }
        else { events.append(event) }
    }
}

/// Wall time includes system sleep. The screen notification and the lock
/// confirmation poll may arrive in either order for the same lock.
final class ReturnBriefStore: ObservableObject {
    private struct Archive: Codable, Equatable {
        var active: ReturnBrief?
        var history: [ReturnBrief] = []
    }

    static let retention: TimeInterval = 7 * 24 * 60 * 60
    private static let settingsKey = "returnBriefSettings"
    private let defaults: UserDefaults
    private let file: URL?
    private let io: DispatchQueue
    private var expiryTimer: Timer?
    @Published private var archive: Archive
    @Published private(set) var settings: ReturnBriefSettings
    var active: ReturnBrief? { archive.active }
    var history: [ReturnBrief] { archive.history }

    init(defaults: UserDefaults, file: URL?, io: DispatchQueue) {
        self.defaults = defaults
        self.file = file
        self.io = io
        settings = defaults.data(forKey: Self.settingsKey)
            .flatMap { try? JSONDecoder().decode(ReturnBriefSettings.self, from: $0) }?.validated ?? ReturnBriefSettings()
        archive = file.flatMap { try? Data(contentsOf: $0) }
            .flatMap { try? JSONDecoder().decode(Archive.self, from: $0) } ?? Archive()
        prune()
        scheduleExpiry()
    }

    deinit { expiryTimer?.invalidate() }

    func configure(_ value: ReturnBriefSettings) {
        settings = value.validated
        defaults.set(try? JSONEncoder().encode(settings), forKey: Self.settingsKey)
        if !settings.enabled { discardActive() }
    }

    func start(at date: Date, lost: Bool, alreadyLocked: Bool) {
        guard settings.enabled, active == nil else { return }
        var entry = ReturnBrief(startedAt: date, lost: lost)
        if alreadyLocked { entry.add(.alreadyLocked, at: date) }
        archive.active = entry
        save()
    }

    func record(_ kind: ReturnBrief.Kind, at date: Date = Date()) {
        guard settings.enabled, var entry = active else { return }
        entry.add(kind, at: date)
        guard entry != active else { return }
        archive.active = entry
        save()
    }

    /// Keep a suspicious unlock open until a device returns or another lock
    /// and legitimate unlock are observed. Nothing is shown on that desktop.
    @discardableResult
    func unlocked(at date: Date, unusual: Bool, nearby: Bool) -> ReturnBrief? {
        guard settings.enabled, var entry = active,
              entry.isLocked || (!entry.sawUnlock && entry.events.contains { $0.kind == .unconfirmed }) else { return nil }
        entry.add(unusual ? .unusualUnlock : .unlocked, at: date)
        if unusual && !nearby {
            archive.active = entry
            save()
            return nil
        }
        return finish(entry, at: date)
    }

    /// A failed lock without a subsequent unlock is history only. A canceled
    /// countdown alone must never create a completed absence.
    @discardableResult
    func reachedDesk(at date: Date = Date(), screenLocked: Bool) -> ReturnBrief? {
        guard var entry = active else { return nil }
        entry.add(.approached, at: date)
        if screenLocked || entry.isLocked {
            if entry != active {
                archive.active = entry
                save()
            }
            return nil
        }
        if entry.hasAlerts { return finish(entry, at: date) }
        discardActive()
        return nil
    }

    private func finish(_ entry: ReturnBrief, at date: Date) -> ReturnBrief? {
        guard date >= entry.startedAt else {
            discardActive()
            return nil
        }
        var brief = entry
        brief.endedAt = date
        archive.active = nil
        archive.history.insert(brief, at: 0)
        if archive.history.count > 512 { archive.history.removeLast() }
        save()
        return brief
    }

    func discardActive() {
        guard active != nil else { return }
        archive.active = nil
        save()
    }

    func acknowledge(_ id: UUID) {
        guard let index = history.firstIndex(where: { $0.id == id }), history[index].needsAcknowledgement else { return }
        archive.history[index].acknowledged = true
        save()
    }

    func clear() {
        archive = Archive()
        save()
    }

    func pendingAlert() -> ReturnBrief? {
        history.first { $0.needsAcknowledgement && settings.shouldPresent($0) }
    }

    struct DayTotals: Equatable {
        let visits: Int
        let seconds: TimeInterval
        let clippedFromPriorDay: Bool
    }

    func dayTotals(for day: Date, calendar: Calendar = .current) -> DayTotals {
        guard let interval = calendar.dateInterval(of: .day, for: day) else {
            return DayTotals(visits: 0, seconds: 0, clippedFromPriorDay: false)
        }
        var visits = 0
        var seconds: TimeInterval = 0
        var clipped = false
        for brief in history {
            guard let end = brief.endedAt, end > interval.start, brief.startedAt < interval.end else { continue }
            visits += 1
            if brief.startedAt < interval.start { clipped = true }
            seconds += max(0, min(interval.end, end).timeIntervalSince(max(interval.start, brief.startedAt)))
        }
        return DayTotals(visits: visits, seconds: seconds, clippedFromPriorDay: clipped)
    }

    func totals(for day: Date, calendar: Calendar = .current) -> (visits: Int, seconds: TimeInterval) {
        let summary = dayTotals(for: day, calendar: calendar)
        return (summary.visits, summary.seconds)
    }

    func historyTotals() -> (visits: Int, seconds: TimeInterval) {
        let completed = history.filter { $0.endedAt != nil }
        return (completed.count, completed.reduce(0) { $0 + $1.duration })
    }

    func prune(now: Date = Date()) {
        let cutoff = now.addingTimeInterval(-Self.retention)
        var cleaned = archive
        cleaned.history.removeAll { ($0.endedAt ?? .distantPast) <= cutoff }
        if let active, active.startedAt <= cutoff { cleaned.active = nil }
        if cleaned != archive {
            archive = cleaned
            save()
        } else {
            scheduleExpiry()
        }
    }

    private func scheduleExpiry() {
        expiryTimer?.invalidate()
        expiryTimer = nil
        let earliest = (history.compactMap(\.endedAt) + [active?.startedAt].compactMap { $0 }).min()
        guard let first = earliest else { return }
        let fireDate = max(Date().addingTimeInterval(1), first.addingTimeInterval(Self.retention))
        let timer = Timer(fire: fireDate, interval: 0, repeats: false) { [weak self] _ in
            self?.prune()
        }
        RunLoop.main.add(timer, forMode: .common)
        expiryTimer = timer
    }

    private func save() {
        scheduleExpiry()
        guard let file else { return }
        let snapshot = archive
        io.async {
            if snapshot.active == nil && snapshot.history.isEmpty {
                try? FileManager.default.removeItem(at: file)
                return
            }
            do {
                let data = try JSONEncoder().encode(snapshot)
                try data.write(to: file, options: .atomic)
                try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
            } catch {
                NSLog("BLEUnlock could not save local return briefs (%ld)", (error as NSError).code)
            }
        }
    }
}
