import Foundation

// The command-line test target omits the real app delegate. Exercise the
// production return-brief service without touching the screen or the Keychain.
typealias AppDelegate = BriefTestHost

final class BriefTestHost {
    final class Panel {
        var presented: ReturnBrief?
        func showReturnBrief(_ brief: ReturnBrief) { presented = brief }
        func hideReturnBriefWindows() { presented = nil }
        func refreshReturnBrief() {}
        func dismissReturnBrief(id: UUID? = nil) {
            if id == nil || id == presented?.id { presented = nil }
        }
    }

    let returnBriefs: ReturnBriefStore
    let ble: BLE
    var modernUI: Panel? = Panel()
    var systemSleep = false
    var displaySleep = false
    var inScreensaver = false
    var locked = false
    var pendingScreenLock: ScreenLockRequest?
    var briefUnlockToken: BriefUnlockObservation?
    init(_ store: ReturnBriefStore, ble: BLE) {
        returnBriefs = store
        self.ble = ble
    }
    func isScreenLocked() -> Bool { locked }
    func scheduleWebDAVAutoBackupIfNeeded() {}
}

extension FeatureTests {
    static func checkReturnBriefs(ble: BLE) {
        let suite = "BLEUnlock.return-tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(suite + ".json")
        let io = DispatchQueue(label: suite)
        defer {
            io.sync {}
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: file)
        }
        let now = Date()
        func ago(_ seconds: TimeInterval) -> Date { now.addingTimeInterval(-seconds) }
        let store = ReturnBriefStore(defaults: defaults, file: file, io: io)
        let standard = ReturnBriefSettings()
        expect(store.settings == standard && standard.minimumMinutes == 5, "Brief default threshold")
        expect(standard.dismissSeconds == 8, "Brief default countdown")
        var countdownOptions = standard
        countdownOptions.dismissSeconds = 15
        expect(countdownOptions.validated.dismissSeconds == 15, "Valid countdown is preserved")
        countdownOptions.dismissSeconds = 4
        expect(countdownOptions.validated.dismissSeconds == 8, "Invalid countdown falls back to 8 seconds")
        let legacySettings = try? JSONDecoder().decode(ReturnBriefSettings.self, from: Data("{\"enabled\":false}".utf8))
        expect(legacySettings?.enabled == false && legacySettings?.dismissSeconds == 8,
               "Legacy brief settings default the countdown")
        expect(store.unlocked(at: now, unusual: false, nearby: true) == nil, "Ignore unlock without a departure")
        store.record(.scriptRan)
        expect(store.active == nil, "Events cannot start a brief")
        store.start(at: ago(1100), lost: false, alreadyLocked: false)
        store.start(at: ago(1099), lost: true, alreadyLocked: false)
        expect(store.active?.startedAt == ago(1100), "Repeating weak evidence preserves departure time")
        store.reachedDesk(at: ago(1095), screenLocked: false)
        expect(store.history.isEmpty && store.active == nil, "Canceled countdown is not a completed absence")

        store.start(at: ago(1000), lost: false, alreadyLocked: false)
        store.record(.locked, at: ago(992))
        store.record(.locked, at: ago(991))
        store.record(.mediaPaused, at: ago(989))
        store.record(.mediaPaused, at: ago(988))
        store.record(.scriptRan, at: ago(900))
        store.record(.backupSaved, at: ago(901))
        store.reachedDesk(at: ago(704), screenLocked: true)
        expect(store.active?.lockDelay == 8 && store.history.isEmpty, "A nearby device does not imply an unlock")
        let brief = store.unlocked(at: ago(700), unusual: false, nearby: true)!
        expect(brief.events.map(\.kind) == [.away, .locked, .mediaPaused, .backupSaved, .scriptRan, .approached, .unlocked],
               "Chronological events, one lock and one media pause")
        expect(brief.duration == 300 && standard.shouldPresent(brief), "Five minutes qualifies at the boundary")
        expect(store.unlocked(at: ago(699), unusual: false, nearby: true) == nil && store.history.count == 1,
               "Duplicate notifications do not create duplicate briefs")
        var options = standard
        options.alertsOnly = true
        expect(!options.shouldPresent(brief), "Quiet mode suppresses normal briefs")
        options.minimumMinutes = 9999
        options.showBackups = false
        options.showScripts = false
        store.configure(options)
        expect(store.settings.minimumMinutes == 5 && !ReturnBrief.Kind.backupSaved.isVisible(in: options) &&
               !ReturnBrief.Kind.scriptRan.isVisible(in: options) && ReturnBrief.Kind.mediaPaused.isVisible(in: options),
               "Validate threshold and honor independent content switches")
        store.start(at: ago(600), lost: true, alreadyLocked: true)
        store.record(.unplugged, at: ago(588))
        let withheld = store.unlocked(at: ago(580), unusual: true, nearby: false)
        expect(withheld == nil && store.active?.lastScreenEvent == .unusualUnlock,
               "Do not show a brief to someone unlocking while the device is away")
        store.record(.relocked, at: ago(578))
        store.record(.locked, at: ago(577))
        io.sync {}
        let resumed = ReturnBriefStore(defaults: defaults, file: file, io: io)
        expect(resumed.settings == options.validated && resumed.history == [brief] && resumed.active == store.active,
               "Keep history, settings and a locked session across restarts")
        let alert = resumed.unlocked(at: ago(550), unusual: false, nearby: true)!
        expect(alert.lockDelay == nil && alert.events.first?.kind == .lost, "Never invent a lock delay or an away reading")
        expect(alert.events.map(\.kind) == [.lost, .alreadyLocked, .unplugged, .unusualUnlock, .relocked, .unlocked],
               "Join a suspicious unlock and security re-lock into the same brief")
        expect(alert.needsAcknowledgement && resumed.pendingAlert() == alert && resumed.settings.shouldPresent(alert),
               "Warnings override short stays and quiet mode")
        resumed.acknowledge(alert.id)
        expect(resumed.pendingAlert() == nil && resumed.history.first?.acknowledged == true, "Explicit acknowledgement retires alert")
        resumed.start(at: ago(510), lost: false, alreadyLocked: false)
        resumed.record(.unconfirmed, at: ago(500))
        let failed = resumed.reachedDesk(at: ago(490), screenLocked: false)!
        expect(failed.hasAlerts && !failed.sawUnlock && !standard.shouldPresent(failed) && resumed.pendingAlert() == nil,
               "Unconfirmed lock without an unlock stays in history only")
        resumed.start(at: ago(470), lost: false, alreadyLocked: false)
        resumed.record(.unconfirmed, at: ago(465))
        resumed.record(.locked, at: ago(405))
        let retry = resumed.unlocked(at: ago(400), unusual: false, nearby: true)!
        expect(retry.lockDelay == 65 && standard.shouldPresent(retry), "Successful retry retains the prior alert")
        resumed.start(at: ago(390), lost: false, alreadyLocked: true)
        resumed.unlocked(at: ago(385), unusual: true, nearby: false)
        let returned = resumed.reachedDesk(at: ago(380), screenLocked: false)!
        expect(returned.needsAcknowledgement && returned.sawUnlock, "Allow display on trusted return without an intervening re-lock")
        resumed.start(at: ago(379), lost: false, alreadyLocked: true)
        let short = resumed.unlocked(at: ago(80), unusual: false, nearby: true)!
        expect(!standard.shouldPresent(short) && resumed.history.first == short, "Short visits are history only")
        options = standard
        options.minimumMinutes = 0
        expect(options.shouldPresent(short), "Always-show mode")
        options.enabled = false
        resumed.start(at: ago(60), lost: false, alreadyLocked: true)
        resumed.configure(options)
        resumed.start(at: ago(40), lost: false, alreadyLocked: true)
        expect(resumed.active == nil && resumed.pendingAlert() == nil && !options.shouldPresent(alert),
               "Disabling stops capture and presentation")
        resumed.prune(now: ago(80).addingTimeInterval(ReturnBriefStore.retention))
        expect(resumed.history.isEmpty, "Remove history at the seven-day boundary")
        resumed.clear()
        io.sync {}
        expect(!FileManager.default.fileExists(atPath: file.path), "Clear removes local archive")

        let clipped = ReturnBriefStore(defaults: defaults, file: nil, io: io)
        clipped.configure(standard)
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let midnight = calendar.startOfDay(for: now)
        clipped.start(at: midnight.addingTimeInterval(-180), lost: false, alreadyLocked: true)
        let overnightBrief = clipped.unlocked(at: midnight.addingTimeInterval(60), unusual: false, nearby: true)!
        let today = clipped.totals(for: midnight, calendar: calendar)
        let todayDetail = clipped.dayTotals(for: midnight, calendar: calendar)
        let weekTotals = clipped.historyTotals()
        expect(today.visits == 1 && today.seconds == 60, "Clip overnight visits at local midnight")
        expect(todayDetail.visits == 1 && todayDetail.seconds == 60 && todayDetail.clippedFromPriorDay,
               "dayTotals must flag when today's total was clipped from a prior day")
        expect(overnightBrief.duration == 240 && overnightBrief.duration(within: midnight, calendar: calendar) == 60,
               "Overnight brief should expose both full duration and within-day portion")
        expect(weekTotals.visits == 1 && weekTotals.seconds == 240,
               "historyTotals should report full unclipped duration across retained briefs")
        clipped.start(at: ago(30), lost: false, alreadyLocked: true)
        clipped.record(.scriptFailed, at: ago(29))
        for _ in 0..<165 { clipped.record(.scriptRan, at: ago(25)) }
        let capped = clipped.unlocked(at: now, unusual: false, nearby: true)!
        expect(capped.events.count == 128 && capped.omitted > 0 && capped.hasAlerts && capped.sawUnlock,
               "Large bursts stay bounded and retain important events")

        clipped.clear()
        let host = BriefTestHost(clipped, ble: ble)
        let id = UUID()
        let radio = MonitoredDeviceState(uuid: id)
        radio.presence = false
        let uptime = ProcessInfo.processInfo.systemUptime
        for offset in [8.0, 4.0, 1.0] {
            radio.evidence.observe(rssi: -90, now: uptime - offset, unlockRSSI: -60, lockRSSI: -80)
        }
        ble.monitoredUUIDs = [id]
        ble.monitoredStates = [id: radio]
        ble.presence = false
        ble.lockDeviceLogic = .allAway
        ble.proximityTimeout = 5
        host.observeBriefPresence(shouldLock: true, reason: "away", locked: false)
        host.recordBriefEvent(.backupFailed)
        host.recordBriefEvent(.scriptFailed)
        expect(clipped.active?.hasAlerts == false,
               "Unlocked pending brief must ignore desktop backup/script events until lock is confirmed")
        host.markBriefScreenLocked()
        expect(clipped.active?.lockDelay == 8, "Include real sustained weak evidence before the lock")
        let token = host.beginBriefUnlock(at: Date(), automatic: false)
        host.recordBriefEvent(.scriptRan)
        host.markBriefScreenLocked(relock: true)
        host.resolveBriefUnlock(token, unusual: true, nearby: false)
        expect(host.modernUI?.presented == nil && clipped.active?.events.map(\.kind) == [.away, .locked, .unusualUnlock, .relocked],
               "A fast re-lock supersedes the pending callback and preserves the intervening unlock")
        let next = host.beginBriefUnlock(at: Date(), automatic: true)
        host.resolveBriefUnlock(next, unusual: false, nearby: true)
        expect(host.modernUI?.presented?.needsAcknowledgement == true && clipped.active == nil,
               "Show a merged alert only after the actual return")
        host.hideBriefForLock()
        host.locked = true
        host.presentReturnBriefIfNeeded()
        expect(host.modernUI?.presented == nil, "No pending warnings on a locked desktop")
        host.locked = false
        host.inScreensaver = true
        host.presentReturnBriefIfNeeded()
        expect(host.modernUI?.presented == nil, "Never reveal a brief over the screen saver")
        host.inScreensaver = false
        host.presentReturnBriefIfNeeded()
        expect(host.modernUI?.presented?.id == clipped.history.first?.id, "Reopen unacknowledged warnings")
        host.acknowledgeBrief(clipped.history[0].id)
        expect(host.modernUI?.presented == nil && clipped.pendingAlert() == nil, "Acknowledgement dismisses sticky panel")
        host.beginReturnBrief(reason: .lost, device: id, locked: false)
        host.recordBriefEvent(.unconfirmed)
        let late = host.beginBriefUnlock(at: Date(), automatic: false)
        host.resolveBriefUnlock(late, unusual: false, nearby: true)
        expect(host.modernUI?.presented?.events.map(\.kind) == [.lost, .unconfirmed, .unlocked],
               "Late unlock after an unconfirmed lock must not fabricate a lock confirmation")
        host.resetReturnBriefs()
        host.beginReturnBrief(reason: .lost, device: id, locked: true)
        let manual = host.beginBriefUnlock(at: Date(), automatic: false)
        host.resolveBriefUnlock(manual, unusual: true, nearby: false)
        expect(!host.canDisplayReturnBrief && host.modernUI?.presented == nil,
               "Hold timelines until the device returns after an unexpected away unlock")
        host.observeBriefPresence(shouldLock: false, reason: "close", locked: false)
        expect(host.modernUI?.presented?.hasAlerts == true, "Successful unlock and later proximity can complete a brief")
        host.resetReturnBriefs()
        expect(host.modernUI?.presented == nil && clipped.history.isEmpty, "A privacy reset also removes the card")
    }
}
