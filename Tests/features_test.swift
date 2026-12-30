import Foundation
import Carbon.HIToolbox
import CoreBluetooth

@main
struct FeatureTests {
    static var checks = 0

    static func expect(_ condition: @autoclosure () -> Bool, _ message: String) {
        checks += 1
        guard condition() else {
            fputs("FAIL: \(message)\n", stderr)
            exit(1)
        }
    }

    static func main() {
        // 1. KeyCombo display, encoding, and system-reserved conflict checks
        let combo = KeyCombo(keyCode: UInt32(kVK_ANSI_B), modifiers: UInt32(optionKey | shiftKey | cmdKey))
        expect(combo.displayString == "⌥⇧⌘B", "Expected ⌥⇧⌘B, got \(combo.displayString)")
        expect(!combo.isLikelySystemReserved, "⌥⇧⌘B should not be flagged as system reserved")

        let encoded = try! JSONEncoder().encode(combo)
        let decoded = try! JSONDecoder().decode(KeyCombo.self, from: encoded)
        expect(decoded == combo, "KeyCombo Codable round-trip failed")

        let spotlight = KeyCombo(keyCode: UInt32(kVK_Space), modifiers: UInt32(cmdKey))
        expect(spotlight.isLikelySystemReserved, "⌘Space should be flagged as system reserved")

        let screenshot = KeyCombo(keyCode: UInt32(kVK_ANSI_4), modifiers: UInt32(cmdKey | shiftKey))
        expect(screenshot.isLikelySystemReserved, "⇧⌘4 should be flagged as system reserved")

        let eventIDs = Set(HotKeyAction.allCases.map { $0.eventID })
        expect(eventIDs.count == HotKeyAction.allCases.count, "All HotKeyAction eventIDs must be unique")
        expect(HotKeyAction.from(eventID: HotKeyAction.togglePauseAutoLock.eventID) == .togglePauseAutoLock,
               "HotKeyAction.from(eventID:) must resolve togglePauseAutoLock")

        // 2. Modern Apple device model lookup
        expect(appleDeviceNames["iPhone17,2"] == "iPhone 16 Pro Max", "iPhone 16 Pro Max lookup")
        expect(appleDeviceNames["iPhone18,2"] == "iPhone 17 Pro Max", "iPhone 17 Pro Max lookup")
        expect(appleDeviceNames["iPhone19,3"] == "iPhone 18 Pro Max", "iPhone 18 Pro Max lookup")
        expect(appleDeviceNames["Watch6,6"] == "Apple Watch Series 7", "Apple Watch Series 7 lookup")

        // 3. Device naming & same-name model disambiguation
        let phoneA = Device(uuid: UUID())
        phoneA.blName = "Mr.Kong Iphone"
        phoneA.manufacture = "Apple Inc."
        phoneA.model = "iPhone14,2"
        expect(phoneA.displayPrimaryTitle() == "Mr.Kong Iphone", "Primary title should preserve user name")
        expect(phoneA.displayModelSubtitle() == "iPhone 13 Pro", "Subtitle should show hardware model")

        let phoneB = Device(uuid: UUID())
        phoneB.blName = "Mr.Kong Iphone"
        phoneB.manufacture = "Apple Inc."
        phoneB.model = "iPhone19,3"
        expect(phoneB.displayModelSubtitle() == "iPhone 18 Pro Max", "Second iPhone should show iPhone 18 Pro Max")

        // Model should still resolve if 0x2A24 ModelName arrives without 0x2A29 ManufacturerName
        let phoneModelOnly = Device(uuid: UUID())
        phoneModelOnly.blName = "Mr.Kong Iphone"
        phoneModelOnly.model = "iPhone19,3"
        expect(phoneModelOnly.displayModelSubtitle() == "iPhone 18 Pro Max",
               "Known Apple model ID should resolve even when manufacture is nil")

        let watchToken = Device(uuid: UUID())
        watchToken.blName = "83616DEN"
        watchToken.manufacture = "Apple Inc."
        watchToken.model = "Watch6,6"
        expect(watchToken.displayPrimaryTitle() == "Apple Watch Series 7",
               "Temporary broadcast token should fall back to friendly model name, got \(watchToken.displayPrimaryTitle())")

        // 4. RSSI calibration offset clamping & GATT/MAC disambiguation for same-name iPhones
        let ble = BLE()
        let testUUID = UUID()
        ble.rssiOffsetProvider = { uuid in uuid == testUUID ? 10 : 0 }
        expect(ble.calibratedRSSI(-65, for: testUUID) == -55, "Positive +10 dBm offset should shift -65 to -55")
        expect(ble.calibratedRSSI(-5, for: testUUID) == -1, "Calibrated RSSI should clamp at -1 dBm")
        ble.rssiOffsetProvider = { _ in -20 }
        expect(ble.calibratedRSSI(-115, for: testUUID) == -126, "Calibrated RSSI should clamp at -126 dBm")
        expect(ble.calibratedRSSI(0, for: testUUID) == 0, "Invalid RSSI 0 must remain unchanged")

        let monitoredPhone = Device(uuid: UUID())
        monitoredPhone.blName = "Mr.Kong Iphone"
        monitoredPhone.manufacture = "Apple Inc."
        monitoredPhone.isVisible = true
        ble.monitoredUUIDs = [monitoredPhone.uuid]
        ble.devices[monitoredPhone.uuid] = monitoredPhone
        expect(ble.shouldGATTConnectForInfo(monitoredPhone),
               "Monitored iPhone with manufacture but missing model must still probe GATT 0x180A")
        monitoredPhone.model = "iPhone19,3"
        expect(!ble.shouldGATTConnectForInfo(monitoredPhone),
               "Monitored iPhone with resolved model should stop GATT probing")

        let pairedCandidates = ["F8:C3:CC:E0:77:3D", "44:63:B6:9D:A4:9C"]
        expect(ble.resolveUniquePairedMAC(for: monitoredPhone, candidates: pairedCandidates) == nil,
               "Ambiguous same-name paired MACs must not guess when multiple candidates remain")
        let otherPhone = Device(uuid: UUID())
        otherPhone.blName = "Mr.Kong Iphone"
        otherPhone.macAddr = "f8-c3-cc-e0-77-3d"
        otherPhone.model = "iPhone14,2"
        otherPhone.isVisible = true
        ble.devices[otherPhone.uuid] = otherPhone
        expect(ble.resolveUniquePairedMAC(for: monitoredPhone, candidates: pairedCandidates) == "44:63:B6:9D:A4:9C",
               "Same-name iPhone should resolve the sole remaining unclaimed paired MAC")

        // 5. DeviceRole permissions
        expect(DeviceRole.both.allowsUnlock && DeviceRole.both.allowsLock, "both role must allow unlock and lock")
        expect(DeviceRole.unlockOnly.allowsUnlock && !DeviceRole.unlockOnly.allowsLock, "unlockOnly must disallow lock")
        expect(!DeviceRole.lockOnly.allowsUnlock && DeviceRole.lockOnly.allowsLock, "lockOnly must disallow unlock")

        // 6. AutoLockSchedule daytime & overnight evaluation
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(secondsFromGMT: 0)!
        let disabledSchedule = AutoLockSchedule(enabled: false, startHour: 9, startMinute: 0, endHour: 19, endMinute: 0, activeWeekdays: [])
        expect(disabledSchedule.isActive(at: Date(), calendar: cal), "Disabled schedule must always be active")

        let workday = AutoLockSchedule(enabled: true, startHour: 9, startMinute: 0, endHour: 19, endMinute: 0, activeWeekdays: AutoLockSchedule.workWeekdays)
        let mondayNoon = cal.date(from: DateComponents(year: 2026, month: 12, day: 7, hour: 12, minute: 0))! // Monday
        let mondayLate = cal.date(from: DateComponents(year: 2026, month: 12, day: 7, hour: 21, minute: 0))!
        let sundayNoon = cal.date(from: DateComponents(year: 2026, month: 12, day: 6, hour: 12, minute: 0))! // Sunday
        expect(workday.isActive(at: mondayNoon, calendar: cal), "Monday 12:00 should be active")
        expect(!workday.isActive(at: mondayLate, calendar: cal), "Monday 21:00 should be inactive")
        expect(!workday.isActive(at: sundayNoon, calendar: cal), "Sunday 12:00 should be inactive")

        let overnight = AutoLockSchedule(enabled: true, startHour: 22, startMinute: 0, endHour: 7, endMinute: 0, activeWeekdays: [2]) // Monday night -> Tuesday morning
        let mon23 = cal.date(from: DateComponents(year: 2026, month: 12, day: 7, hour: 23, minute: 0))!
        let tue03 = cal.date(from: DateComponents(year: 2026, month: 12, day: 8, hour: 3, minute: 0))!
        let tue10 = cal.date(from: DateComponents(year: 2026, month: 12, day: 8, hour: 10, minute: 0))!
        expect(overnight.isActive(at: mon23, calendar: cal), "Overnight Mon 23:00 should be active")
        expect(overnight.isActive(at: tue03, calendar: cal), "Overnight Tue 03:00 should be active via Mon shift")
        expect(!overnight.isActive(at: tue10, calendar: cal), "Overnight Tue 10:00 should be inactive")

        // 7. URL Scheme parsing
        expect(BLEUnlockURLAction.parse(URL(string: "bleunlock://lock")!) == .lock, "Parse lock URL")
        expect(BLEUnlockURLAction.parse(URL(string: "bleunlock://pause?minutes=30")!) == .pause(minutes: 30), "Parse pause 30m URL")
        expect(BLEUnlockURLAction.parse(URL(string: "bleunlock://pause?minutes=0")!) == .pause(minutes: 0), "Parse indefinite pause URL")
        expect(BLEUnlockURLAction.parse(URL(string: "bleunlock://pause")!) == .pause(minutes: nil), "Parse default pause URL")
        expect(BLEUnlockURLAction.parse(URL(string: "bleunlock://resume")!) == .resume, "Parse resume URL")
        expect(BLEUnlockURLAction.parse(URL(string: "bleunlock://logs")!) == .openLogs, "Parse logs URL")
        expect(BLEUnlockURLAction.parse(URL(string: "https://example.com/lock")!) == nil, "Ignore non-bleunlock scheme")

        // 8. RSSIHistoryStore multi-window slicing, RSSIChartTimeRange & UUID remapping
        let hist = RSSIHistoryStore(windowSeconds: 60, maxSamplesPerDevice: 10)
        let u1 = UUID()
        let u2 = UUID()
        hist.append(uuid: u1, rssi: -60, uptime: 100)
        hist.append(uuid: u1, rssi: -65, uptime: 120)
        hist.append(uuid: u1, rssi: -70, uptime: 170)
        expect(hist.samples(for: u1, now: 175).count == 2, "Sample at t=100 should expire by t=175")
        hist.remap(from: u1, to: u2)
        expect(hist.samples(for: u1, now: 175).isEmpty, "Old UUID history should be moved")
        expect(hist.samples(for: u2, now: 175).count == 2, "New UUID should inherit history")
        let u2b = UUID()
        hist.append(uuid: u2b, rssi: -58, uptime: 172)
        hist.remap(from: u2, to: u2b)
        let mergedSamples = hist.samples(for: u2b, now: 175)
        expect(mergedSamples.count == 3 && mergedSamples.map(\.uptime) == [120, 170, 172],
               "Remap must merge into existing new-UUID samples in time order")

        let longHist = RSSIHistoryStore(windowSeconds: RSSIChartTimeRange.maxWindowSeconds, maxSamplesPerDevice: 3600)
        let u3 = UUID()
        longHist.append(uuid: u3, rssi: -55, uptime: 100)
        longHist.append(uuid: u3, rssi: -50, uptime: 900)
        longHist.append(uuid: u3, rssi: -45, uptime: 1180)
        expect(longHist.samples(for: u3, now: 1200, windowSeconds: 60).count == 1, "1m window should return only sample within 60s")
        expect(longHist.samples(for: u3, now: 1200, windowSeconds: 300).count == 2, "5m window should return samples within 300s")
        expect(longHist.samples(for: u3, now: 1200, windowSeconds: 1800).count == 3, "30m window should retain all 3 samples")
        expect(RSSIChartTimeRange.formatAge(17.7) == "17.7s", "Sub-minute age formatting")
        expect(RSSIChartTimeRange.formatAge(204) == "3m 24s", "Multi-minute age formatting")
        expect(RSSIChartTimeRange.fiveMinutes.csvTag == "5m", "5m CSV tag")

        // 9. WebDAVConfig URL resolution
        let davDir = WebDAVConfig(serverURL: "https://dav.example.com/dav/BLEUnlock/", username: "u", remoteFileName: "backup.json", lastSyncAt: nil, lastSyncSummary: nil)
        expect(davDir.resolvedFileURL()?.absoluteString == "https://dav.example.com/dav/BLEUnlock/backup.json",
               "Directory URL should append filename")
        let davFile = WebDAVConfig(serverURL: "https://dav.example.com/dav/custom.json", username: "u", remoteFileName: "ignored.json", lastSyncAt: nil, lastSyncSummary: nil)
        expect(davFile.resolvedFileURL()?.absoluteString == "https://dav.example.com/dav/custom.json",
               "Explicit .json URL should be preserved")
        let davBad = WebDAVConfig(serverURL: "ftp://example.com/dav", username: "u", remoteFileName: "b.json", lastSyncAt: nil, lastSyncSummary: nil)
        expect(davBad.resolvedFileURL() == nil, "Non-HTTP(S) WebDAV URL must be rejected")
        let legacyDAVJSON = #"{"serverURL":"https://dav.example.com/dav","username":"admin","remoteFileName":"BLEUnlock-config.json"}"#.data(using: .utf8)!
        let decodedLegacyDAV = try! JSONDecoder().decode(WebDAVConfig.self, from: legacyDAVJSON)
        expect(decodedLegacyDAV.allowInsecureSSL == false, "Legacy WebDAVConfig without allowInsecureSSL should default to false")
        let sslResetErr = NSError(domain: NSURLErrorDomain, code: NSURLErrorSecureConnectionFailed, userInfo: ["_kCFStreamErrorCodeKey": -9816])
        expect(WebDAVClient.describeNetworkError(sslResetErr, allowInsecureSSL: false).contains("-9816"), "SSL -9816 error should provide diagnostic hint")
        let dav500Desc = WebDAVClientError.serverStatus(500, "object not found").errorDescription ?? ""
        expect(dav500Desc.contains("500") && dav500Desc.contains("object not found") && dav500Desc.contains("AList"),
               "WebDAV HTTP 500 error should include response detail and AList/OpenList cache hint")

        // 10. ScriptArgumentParser shell quoting & placeholders
        let parsedArgs = ScriptArgumentParser.parse(
            #"--mode sync --msg "Device {device} ({event})" --rssi '{rssi}' --id {id}"#,
            event: "away",
            rssi: "-68",
            device: "Mr.Kong iPhone",
            deviceID: "aa-bb-cc"
        )
        expect(parsedArgs == ["--mode", "sync", "--msg", "Device Mr.Kong iPhone (away)", "--rssi", "-68", "--id", "aa-bb-cc"],
               "ScriptArgumentParser should respect quotes and expand placeholders")
        expect(ScriptArgumentParser.parse("   ", event: "test").isEmpty, "Empty script args should yield []")
        expect(ScriptArgumentParser.parse(#"a\ b "c\"d""#, event: "test") == ["a b", #"c"d"#], "Escaped spaces and quotes should parse cleanly")

        // 11. DeviceModelFormatter compact labels
        expect(DeviceModelFormatter.compactModelLabel(model: "iPhone 13 Pro", deviceName: "Mr.Kong Iphone") == "13 Pro",
               "Should strip redundant iPhone prefix when device name contains iPhone")
        expect(DeviceModelFormatter.compactModelLabel(model: "iPhone 18 Pro Max", deviceName: "Mr.Kong Iphone") == "18 Pro Max",
               "Should format iPhone 18 Pro Max compactly")
        expect(DeviceModelFormatter.compactModelLabel(model: "Apple Watch Series 7", deviceName: "Mr.Kong Apple Watch") == "Series 7",
               "Should strip redundant Apple Watch prefix")
        expect(DeviceModelFormatter.compactModelLabel(model: "AirPods Pro", deviceName: "Mr.Kong AirPods Pro") == nil,
               "Should omit redundant AirPods Pro tag when already in name")
        expect(DeviceModelFormatter.compactModelLabel(model: "iPhone 15 Pro", deviceName: "Work Phone") == "iPhone 15 Pro",
               "Should preserve full model when device name lacks product family")

        // 12. EventNotificationClient request builders (Bark, Telegram, Feishu, DingTalk, WeCom, PushDeer, ntfy, Webhook)
        let samplePayload = EventNotificationPayload(
            event: "away",
            title: "BLEUnlock · 离开锁屏",
            body: "设备：iPhone · -68 dBm",
            deviceName: "iPhone",
            deviceID: "aa-bb-cc",
            rssi: -68,
            hostName: "MacBook-Pro",
            timestampISO8601: "2026-12-07T05:00:00Z"
        )
        let barkCh = EventNotificationChannel(name: "My Bark", provider: .bark, endpointURL: "https://api.day.app/MyDeviceKey123", chatIDOrTarget: "BLEUnlock")
        if case .success(let req) = EventNotificationClient.buildRequest(for: barkCh, payload: samplePayload) {
            expect(req.url?.absoluteString == "https://api.day.app/MyDeviceKey123", "Bark direct key URL should be preserved")
            let json = (try? JSONSerialization.jsonObject(with: req.httpBody ?? Data())) as? [String: Any]
            expect(json?["title"] as? String == samplePayload.title && json?["group"] as? String == "BLEUnlock", "Bark JSON payload should include title & group")
        } else {
            expect(false, "Bark request build should succeed")
        }

        let barkBaseCh = EventNotificationChannel(name: "Self Bark", provider: .bark, endpointURL: "https://bark.example.com", tokenOrKey: "KEY999")
        if case .success(let req) = EventNotificationClient.buildRequest(for: barkBaseCh, payload: samplePayload) {
            expect(req.url?.absoluteString == "https://bark.example.com/KEY999", "Bark base URL should append device key")
        } else {
            expect(false, "Bark base+key build should succeed")
        }

        let tgCh = EventNotificationChannel(name: "TG", provider: .telegram, endpointURL: "", tokenOrKey: "123:ABC", chatIDOrTarget: "9988")
        if case .success(let req) = EventNotificationClient.buildRequest(for: tgCh, payload: samplePayload) {
            expect(req.url?.absoluteString == "https://api.telegram.org/bot123:ABC/sendMessage", "Telegram sendMessage URL should be constructed")
        } else {
            expect(false, "Telegram request build should succeed")
        }

        let feishuCh = EventNotificationChannel(name: "Feishu", provider: .feishu, endpointURL: "https://open.feishu.cn/open-apis/bot/v2/hook/xyz")
        if case .success(let req) = EventNotificationClient.buildRequest(for: feishuCh, payload: samplePayload) {
            let json = (try? JSONSerialization.jsonObject(with: req.httpBody ?? Data())) as? [String: Any]
            expect(json?["msg_type"] as? String == "text", "Feishu payload should use msg_type=text")
        } else {
            expect(false, "Feishu request build should succeed")
        }

        let wecomCh = EventNotificationChannel(name: "WeCom", provider: .wecom, endpointURL: "https://qyapi.weixin.qq.com/cgi-bin/webhook/send?key=abc")
        if case .success(let req) = EventNotificationClient.buildRequest(for: wecomCh, payload: samplePayload) {
            let json = (try? JSONSerialization.jsonObject(with: req.httpBody ?? Data())) as? [String: Any]
            expect(json?["msgtype"] as? String == "text", "WeCom payload should use msgtype=text")
        } else {
            expect(false, "WeCom request build should succeed")
        }

        let ntfyCh = EventNotificationChannel(name: "ntfy", provider: .ntfy, endpointURL: "https://ntfy.sh/bleunlock-test", tokenOrKey: "tk_secret")
        if case .success(let req) = EventNotificationClient.buildRequest(for: ntfyCh, payload: samplePayload) {
            expect(req.value(forHTTPHeaderField: "Authorization") == "Bearer tk_secret", "ntfy should attach Bearer token")
            expect(req.value(forHTTPHeaderField: "Title") == "BLEUnlock", "ntfy Title header should be ASCII-safe")
        } else {
            expect(false, "ntfy request build should succeed")
        }

        let webhookCh = EventNotificationChannel(name: "Hook", provider: .webhook, endpointURL: "https://hook.example.com/ble", tokenOrKey: "mysecret")
        if case .success(let req) = EventNotificationClient.buildRequest(for: webhookCh, payload: samplePayload) {
            let json = (try? JSONSerialization.jsonObject(with: req.httpBody ?? Data())) as? [String: Any]
            expect(json?["event"] as? String == "away" && json?["rssi"] as? Int == -68, "Webhook JSON should include structured event & rssi")
        } else {
            expect(false, "Webhook request build should succeed")
        }

        // 13. HotKeyAction event IDs are unique & round-trip cleanly
        let allIDs = HotKeyAction.allCases.map(\.eventID)
        expect(Set(allIDs).count == HotKeyAction.allCases.count, "All HotKeyAction eventIDs must be unique")
        expect(HotKeyAction.from(eventID: HotKeyAction.togglePassiveMode.eventID) == .togglePassiveMode,
               "HotKeyAction.from(eventID:) should round-trip togglePassiveMode")
        expect(HotKeyAction.from(eventID: HotKeyAction.rescanDevices.eventID) == .rescanDevices,
               "HotKeyAction.from(eventID:) should round-trip rescanDevices")

        // 14. ANSITextCleaner & ScriptExecutionRecord formatting
        let rawANSI = "\u{1B}[31m\u{1B}[1m× Failed\u{1B}[0m\u{1B}[2m  2026-12-07 13:49:57 · 92s\u{1B}[0m\r\nDone"
        let cleanedANSI = ANSITextCleaner.strip(rawANSI)
        expect(cleanedANSI == "× Failed  2026-12-07 13:49:57 · 92s\nDone", "ANSITextCleaner should strip ANSI CSI color codes cleanly")
        let recStart = Date(timeIntervalSince1970: 1000)
        let rec = ScriptExecutionRecord(
            scriptId: nil,
            scriptName: "sync.sh",
            scriptPath: "/tmp/sync.sh",
            eventLabel: "unlocked",
            arguments: ["--fast"],
            startedAt: recStart,
            finishedAt: recStart.addingTimeInterval(92),
            exitCode: 1,
            output: cleanedANSI
        )
        expect(rec.formattedDuration == "1m 32s", "92s duration should format as 1m 32s")
        expect(rec.summaryLine == "Done", "summaryLine should return last non-empty line")
        expect(!rec.isRunning && !rec.isSuccess, "exitCode 1 record should report finished & failed")

        // 15. ProximityUnlockMode bidirectional mapping & AdaptiveUnlockPolicy
        expect(ProximityUnlockMode.from(wakeWithoutUnlocking: false, triggerWatchUnlock: false) == .password, "password mode mapping")
        expect(ProximityUnlockMode.from(wakeWithoutUnlocking: false, triggerWatchUnlock: true) == .password, "legacy inconsistent flags fallback to password")
        expect(ProximityUnlockMode.from(wakeWithoutUnlocking: true, triggerWatchUnlock: true) == .appleWatch, "appleWatch mode mapping")
        expect(ProximityUnlockMode.from(wakeWithoutUnlocking: true, triggerWatchUnlock: false) == .wakeOnly, "wakeOnly mode mapping")
        expect(ProximityUnlockMode.from(wakeWithoutUnlocking: true, triggerWatchUnlock: true, adaptiveWatchFallback: true) == .adaptive, "adaptive mode mapping")
        expect(ProximityUnlockMode.adaptive.flags == (true, true, true), "adaptive flags round-trip")
        expect(ProximityUnlockMode.appleWatch.flags == (true, true, false), "appleWatch flags round-trip")
        expect(ProximityUnlockMode.wakeOnly.flags == (true, false, false), "wakeOnly flags round-trip")
        expect(ProximityUnlockMode.password.flags == (false, false, false), "password flags round-trip")
        expect(ProximityUnlockMode.adaptive.usesWatchUnlock && ProximityUnlockMode.adaptive.requiresAccessibility, "adaptive mode uses Watch and requires Accessibility")
        expect(AdaptiveUnlockPolicy.clampedFallbackDelay(0) == AdaptiveUnlockPolicy.defaultFallbackDelaySeconds, "zero delay falls back to default")
        expect(AdaptiveUnlockPolicy.clampedFallbackDelay(1) == 3, "delay clamps minimum to 3s")
        expect(AdaptiveUnlockPolicy.clampedFallbackDelay(20) == 10, "delay clamps maximum to 10s")
        expect(
            AdaptiveUnlockPolicy.evaluateFallback(
                mode: .adaptive, screenLocked: true, elapsedSinceFirstWatchTrigger: 1.5,
                fallbackDelaySeconds: 4, hasStoredPassword: true, alreadyFellBack: false
            ) == .waitForWatch(remaining: 2.5),
            "adaptive policy waits while inside Watch window"
        )
        expect(
            AdaptiveUnlockPolicy.evaluateFallback(
                mode: .adaptive, screenLocked: true, elapsedSinceFirstWatchTrigger: 4.0,
                fallbackDelaySeconds: 4, hasStoredPassword: true, alreadyFellBack: false
            ) == .fallbackToPassword,
            "adaptive policy falls back to password once Watch window expires"
        )
        expect(
            AdaptiveUnlockPolicy.evaluateFallback(
                mode: .adaptive, screenLocked: true, elapsedSinceFirstWatchTrigger: 4.5,
                fallbackDelaySeconds: 4, hasStoredPassword: false, alreadyFellBack: false
            ) == .skipNoPassword,
            "adaptive policy skips fallback when no password is stored"
        )
        expect(
            AdaptiveUnlockPolicy.evaluateFallback(
                mode: .adaptive, screenLocked: false, elapsedSinceFirstWatchTrigger: 4.5,
                fallbackDelaySeconds: 4, hasStoredPassword: true, alreadyFellBack: false
            ) == .stop,
            "adaptive policy stops immediately once screen is unlocked"
        )
        expect(
            AdaptiveUnlockPolicy.evaluateFallback(
                mode: .appleWatch, screenLocked: true, elapsedSinceFirstWatchTrigger: 6.0,
                fallbackDelaySeconds: 4, hasStoredPassword: true, alreadyFellBack: false
            ) == .stop,
            "pure appleWatch mode never falls back to password"
        )
        expect(
            AdaptiveUnlockPolicy.evaluateFallback(
                mode: .adaptive, screenLocked: true, elapsedSinceFirstWatchTrigger: 6.0,
                fallbackDelaySeconds: 4, hasStoredPassword: true, alreadyFellBack: true
            ) == .stop,
            "adaptive policy does not fall back twice in one session"
        )

        // 16. Expanded URL scheme actions
        expect(BLEUnlockURLAction.parse(URL(string: "bleunlock://run-script?name=sync.sh")!) == .runScript(name: "sync.sh"), "Parse run-script URL")
        expect(BLEUnlockURLAction.parse(URL(string: "bleunlock://passive?on=1")!) == .passive(enabled: true), "Parse passive on URL")
        expect(BLEUnlockURLAction.parse(URL(string: "bleunlock://passive?on=0")!) == .passive(enabled: false), "Parse passive off URL")
        expect(BLEUnlockURLAction.parse(URL(string: "bleunlock://passive")!) == .passive(enabled: nil), "Parse passive toggle URL")
        expect(BLEUnlockURLAction.parse(URL(string: "bleunlock://webdav-backup")!) == .webdavBackup, "Parse webdav-backup URL")
        expect(BLEUnlockURLAction.parse(URL(string: "bleunlock://profile?name=Office")!) == .profile(name: "Office"), "Parse profile URL")
        expect(BLEUnlockURLAction.parse(URL(string: "bleunlock://profile?name=default")!) == .profile(name: nil), "Parse default profile URL")
        expect(BLEUnlockURLAction.parse(URL(string: "bleunlock://scripts")!) == .openScripts, "Parse scripts URL")
        expect(BLEUnlockURLAction.parse(URL(string: "bleunlock://notifications")!) == .openNotifications, "Parse notifications URL")
        expect(BLEUnlockURLAction.parse(URL(string: "bleunlock://events")!) == .openActivityHistory, "Parse events URL")
        expect(HotKeyAction.from(eventID: HotKeyAction.openActivityHistory.eventID) == .openActivityHistory, "HotKeyAction openActivityHistory round-trip")

        // 17. DingTalk / Feishu HMAC-SHA256 signing, Bark advanced options, PushDeer & validation errors
        let dingSigned = EventNotificationChannel(
            name: "Ding",
            provider: .dingtalk,
            endpointURL: "https://oapi.dingtalk.com/robot/send?access_token=tok123",
            tokenOrKey: "SECtestsecret123"
        )
        if case .success(let req) = EventNotificationClient.buildRequest(for: dingSigned, payload: samplePayload) {
            let urlStr = req.url?.absoluteString ?? ""
            expect(urlStr.contains("timestamp=") && urlStr.contains("sign="), "DingTalk signed URL must include timestamp and sign")
        } else {
            expect(false, "DingTalk signed request build should succeed")
        }

        let feishuSigned = EventNotificationChannel(
            name: "FeishuSigned",
            provider: .feishu,
            endpointURL: "https://open.feishu.cn/open-apis/bot/v2/hook/abc",
            tokenOrKey: "myFeishuSecret"
        )
        if case .success(let req) = EventNotificationClient.buildRequest(for: feishuSigned, payload: samplePayload) {
            let json = (try? JSONSerialization.jsonObject(with: req.httpBody ?? Data())) as? [String: Any]
            expect((json?["timestamp"] as? String)?.isEmpty == false && (json?["sign"] as? String)?.isEmpty == false,
                   "Feishu signed JSON body must include timestamp and sign")
        } else {
            expect(false, "Feishu signed request build should succeed")
        }

        let barkAdv = EventNotificationChannel(
            name: "BarkAdv",
            provider: .bark,
            endpointURL: "https://api.day.app/KEY1",
            barkSound: "alarm",
            barkLevel: "auto",
            barkIcon: "https://example.com/icon.png",
            barkArchive: true
        )
        let intrudedPayload = EventNotificationPayload(
            event: "intruded",
            title: "Alert",
            body: "Body",
            deviceName: "Mac",
            deviceID: "id",
            rssi: nil,
            hostName: "Mac",
            timestampISO8601: "2026-12-07T08:00:00Z"
        )
        if case .success(let req) = EventNotificationClient.buildRequest(for: barkAdv, payload: intrudedPayload) {
            let json = (try? JSONSerialization.jsonObject(with: req.httpBody ?? Data())) as? [String: Any]
            expect(json?["level"] as? String == "timeSensitive", "Bark auto level should upgrade intruded to timeSensitive")
            expect(json?["sound"] as? String == "alarm" && json?["isArchive"] as? String == "1", "Bark advanced sound & archive fields")
        } else {
            expect(false, "Bark advanced request build should succeed")
        }

        let pushDeerCh = EventNotificationChannel(name: "PD", provider: .pushdeer, endpointURL: "", tokenOrKey: "PDU12345")
        if case .success(let req) = EventNotificationClient.buildRequest(for: pushDeerCh, payload: samplePayload) {
            let json = (try? JSONSerialization.jsonObject(with: req.httpBody ?? Data())) as? [String: Any]
            expect(json?["pushkey"] as? String == "PDU12345", "PushDeer request should include pushkey")
        } else {
            expect(false, "PushDeer request build should succeed")
        }

        let badTG = EventNotificationChannel(name: "BadTG", provider: .telegram, endpointURL: "", tokenOrKey: "123", chatIDOrTarget: "")
        if case .failure = EventNotificationClient.buildRequest(for: badTG, payload: samplePayload) {
            expect(true, "Missing Telegram chat_id should fail validation")
        } else {
            expect(false, "Missing Telegram chat_id must fail validation")
        }

        // 18. NotificationQuietHours & NotificationTemplateConfig
        let qh = NotificationQuietHours(enabled: true, startHour: 23, startMinute: 0, endHour: 7, endMinute: 30, allowUrgentBypass: true)
        let nightDate = cal.date(from: DateComponents(year: 2026, month: 12, day: 7, hour: 2, minute: 0))!
        let dayDate = cal.date(from: DateComponents(year: 2026, month: 12, day: 7, hour: 14, minute: 0))!
        expect(qh.isSilenced(event: "away", at: nightDate, calendar: cal), "Routine away event should be silenced during overnight quiet hours")
        expect(!qh.isSilenced(event: "intruded", at: nightDate, calendar: cal), "Urgent intruded event should bypass quiet hours")
        expect(!qh.isSilenced(event: "away", at: dayDate, calendar: cal), "Daytime event should not be silenced")

        let tpl = NotificationTemplateConfig(titleTemplate: "[{host}] {event_name}", bodyTemplate: "{device} @ {rssi}")
        let rendered = tpl.render(defaultTitle: "DefT", defaultBody: "DefB", variables: ["host": "MBP", "event_name": "Away", "device": "iPhone", "rssi": "-65 dBm"])
        expect(rendered.title == "[MBP] Away" && rendered.body == "iPhone @ -65 dBm", "Custom notification template rendering")

        // 19. ScriptEnvParser & WiFiProfile & WebDAV version XML parsing
        let parsedEnv = ScriptEnvParser.parse("# comment\nFOO=bar\nQUOTED=\"hello world\"\nEMPTY=\nINVALID_LINE")
        expect(parsedEnv["FOO"] == "bar" && parsedEnv["QUOTED"] == "hello world" && parsedEnv["EMPTY"] == "", "ScriptEnvParser should parse KEY=VALUE lines cleanly")

        let officeProfile = WiFiProfile(name: "Office", enabled: true, ssids: ["Corp-5G", "Corp-Guest"])
        expect(officeProfile.matches(ssid: "corp-5g") && !officeProfile.matches(ssid: "Home-WiFi"), "WiFiProfile case-insensitive SSID matching")

        let sampleXML = """
        <D:multistatus xmlns:D="DAV:">
          <D:response><D:href>/dav/BLEUnlock/BLEUnlock-config.json</D:href></D:response>
          <D:response><D:href>/dav/BLEUnlock/BLEUnlock-config-20261207-140000.json</D:href></D:response>
          <D:response><D:href>/dav/BLEUnlock/BLEUnlock-config-20261207-160000.json</D:href></D:response>
          <D:response><D:href>/dav/BLEUnlock/other.txt</D:href></D:response>
        </D:multistatus>
        """
        let parsedVersions = WebDAVClient.parsePropfindVersionFileNames(xml: sampleXML, baseFileName: "BLEUnlock-config.json")
        expect(parsedVersions.count == 3 && parsedVersions[0].isLatest && parsedVersions[1].fileName.contains("160000"),
               "WebDAV PROPFIND version parsing should place latest first and sort snapshots newest-first")

        // 20. BackupCrypto encrypt/decrypt round-trip + wrong passphrase + tamper rejection
        let secretPlain = Data("{\"unlockRSSI\":-50,\"secret\":\"top-secret\"}".utf8)
        let encrypted = try! BackupCrypto.encrypt(secretPlain, passphrase: "my-strong-passphrase")
        expect(BackupCrypto.isEncryptedEnvelope(encrypted), "Encrypted output must be recognized as encrypted envelope")
        let decrypted = try! BackupCrypto.decrypt(encrypted, passphrase: "my-strong-passphrase")
        expect(decrypted == secretPlain, "BackupCrypto decrypt round-trip must recover exact plaintext")
        var wrongPassFailed = false
        do {
            _ = try BackupCrypto.decrypt(encrypted, passphrase: "wrong-passphrase")
        } catch {
            wrongPassFailed = true
        }
        expect(wrongPassFailed, "BackupCrypto must reject incorrect passphrase")

        // 21. BackupDiffBuilder diff detection
        let cfgA = BLEUnlockBackupConfig(
            unlockRSSI: -50, lockRSSI: -60, unlockDeviceLogic: "0", lockDeviceLogic: "0",
            lockDelay: 5, signalTimeout: 60, lockOnSignalLoss: true, thresholdRSSI: -70, passiveMode: false,
            preventLockWhileActive: false, preventLockDuringPresentation: false, ignoredAssertionProcesses: [],
            preventLockDuringCall: false, showPreLockCountdown: true, preLockCountdownSeconds: 3,
            preLockSnoozeSeconds: 60, manualLockGraceSeconds: 15, wakeOnProximity: true,
            wakeWithoutUnlocking: false, triggerWatchUnlock: false, pauseNowPlaying: false,
            muteAudioOnLock: false, useScreensaver: false, sleepDisplay: false, trustedWiFiSSIDs: [],
            autoLockSchedule: .defaultSchedule, customScriptEnabled: false, customScriptsData: nil,
            defaultPausePreset: 30, menuBarDisplayStyle: "iconOnly", showInDock: false, autoCheckUpdates: true,
            topQuickActionsData: nil, deviceAliases: [:], deviceRSSIOffsets: [:], deviceRoles: [:], shortcutsData: [:]
        )
        var cfgB = cfgA
        var briefBackup = cfgA
        briefBackup.returnBriefSettings = ReturnBriefSettings(minimumMinutes: 15, alertsOnly: true)
        let importedBrief = try! JSONDecoder().decode(BLEUnlockBackupConfig.self, from: JSONEncoder().encode(briefBackup))
        expect(importedBrief.returnBriefSettings == briefBackup.returnBriefSettings, "Back up return brief preferences")
        expect(BackupDiffBuilder.diff(current: cfgA, incoming: importedBrief).count == 2 &&
               BackupDiffBuilder.diff(current: importedBrief, incoming: cfgA).isEmpty,
               "Show brief settings changes and leave them alone for older backups")
        cfgB.unlockRSSI = -45
        cfgB.wakeWithoutUnlocking = true
        cfgB.triggerWatchUnlock = true
        let diffs = BackupDiffBuilder.diff(current: cfgA, incoming: cfgB)
        expect(diffs.count == 2 && diffs.contains(where: { $0.field == "Unlock RSSI" }) && diffs.contains(where: { $0.field == "Unlock Mode" }),
               "BackupDiffBuilder should detect modified fields accurately")
        var cfgC = cfgB
        cfgC.adaptiveUnlockFallback = true
        let adaptiveDiffs = BackupDiffBuilder.diff(current: cfgB, incoming: cfgC)
        expect(adaptiveDiffs.count == 1 && adaptiveDiffs.first?.field == "Unlock Mode",
               "BackupDiffBuilder should detect appleWatch -> adaptive mode change")
        var cfgD = cfgC
        cfgD.preventLockWhileActive = true
        cfgD.userActivityGraceSeconds = 60
        cfgD.trustedAudioGuardEnabled = true
        cfgD.trustedAudioDevices = ["AirPods Pro"]
        cfgD.pauseNowPlaying = true
        cfgD.enabledMediaApps = ["music", "spotify"]
        cfgD.antiTamperPlayAlarmSound = true
        cfgD.antiTamperRelockOnIntruder = true
        let extendedDiffs = BackupDiffBuilder.diff(current: cfgC, incoming: cfgD)
        expect(extendedDiffs.count == 5,
               "BackupDiffBuilder should detect idle grace, trusted audio, media apps, alarm sound, and auto-relock changes")

        // 22. ANSITextCleaner OSC & CR progress overwrite edge cases
        let progressRaw = "Loading 10%\rLoading 50%\rLoading 100%\n\u{1B}]0;WindowTitle\u{07}Ready"
        expect(ANSITextCleaner.strip(progressRaw) == "Loading 100%\nReady", "ANSITextCleaner should collapse CR progress lines and strip OSC sequences")

        // 23. SemVerComparator semantic version comparisons
        expect(SemVerComparator.isNewer(remote: "v1.16.0", than: "1.15.0"), "1.16.0 must be newer than 1.15.0")
        expect(SemVerComparator.isNewer(remote: "1.15.10", than: "1.15.9"), "1.15.10 must be newer than 1.15.9")
        expect(!SemVerComparator.isNewer(remote: "v1.15.0", than: "1.15.0"), "Equal versions must not be newer")
        expect(!SemVerComparator.isNewer(remote: "v1.15.0", than: "1.16.0"), "Older remote must not trigger downgrade update")
        expect(SemVerComparator.isNewer(remote: "1.16.0", than: "1.16.0-beta.1"), "Stable release must be newer than prerelease")

        // 24. NotificationQuietHours 30-minute boundary precision
        let halfHourQuiet = NotificationQuietHours(enabled: true, startHour: 22, startMinute: 30, endHour: 7, endMinute: 30, allowUrgentBypass: true)
        var qhCal = Calendar(identifier: .gregorian)
        qhCal.timeZone = TimeZone(secondsFromGMT: 0)!
        let dt2215 = qhCal.date(from: DateComponents(year: 2026, month: 6, day: 1, hour: 22, minute: 15))!
        let dt2230 = qhCal.date(from: DateComponents(year: 2026, month: 6, day: 1, hour: 22, minute: 30))!
        let dt0715 = qhCal.date(from: DateComponents(year: 2026, month: 6, day: 2, hour: 7, minute: 15))!
        let dt0730 = qhCal.date(from: DateComponents(year: 2026, month: 6, day: 2, hour: 7, minute: 30))!
        expect(!halfHourQuiet.isSilenced(event: "locked", at: dt2215, calendar: qhCal), "22:15 must be before 22:30 quiet start")
        expect(halfHourQuiet.isSilenced(event: "locked", at: dt2230, calendar: qhCal), "22:30 must be inside 22:30-07:30 quiet hours")
        expect(halfHourQuiet.isSilenced(event: "locked", at: dt0715, calendar: qhCal), "07:15 must be inside 22:30-07:30 quiet hours")
        expect(!halfHourQuiet.isSilenced(event: "locked", at: dt0730, calendar: qhCal), "07:30 must be outside 22:30-07:30 quiet hours")
        expect(!halfHourQuiet.isSilenced(event: "intruded", at: dt0715, calendar: qhCal), "Intruded alert must bypass quiet hours when configured")
        expect(!halfHourQuiet.isSilenced(event: "power_unplugged", at: dt0715, calendar: qhCal), "Power unplugged alert must bypass quiet hours when configured")

        // 25. PureMD5 RFC 1321 test vectors
        expect(PureMD5.hexDigest(of: Data()) == "d41d8cd98f00b204e9800998ecf8427e", "MD5 of empty data must match RFC 1321")
        expect(PureMD5.hexDigest(of: Data("abc".utf8)) == "900150983cd24fb0d6963f7d28e17f72", "MD5 of 'abc' must match RFC 1321")
        expect(PureMD5.hexDigest(of: Data("message digest".utf8)) == "f96b697d7cb7938d525a2f31aaf161d0", "MD5 of 'message digest' must match RFC 1321")

        // 26. DistanceCalibrationCalculator
        let goodCal = DistanceCalibrationCalculator.compute(
            nearSamples: [-42, -44, -43, -45, -43, -44],
            farSamples: [-72, -74, -71, -73, -75, -72]
        )
        expect(goodCal != nil, "Good calibration samples must produce a recommendation")
        if let rec = goodCal {
            expect(rec.nearMedian == -44 || rec.nearMedian == -43, "Near median should be around -44..-43 dBm")
            expect(rec.farMedian == -73 || rec.farMedian == -72, "Far median should be around -73..-72 dBm")
            expect(rec.recommendedUnlockRSSI > rec.recommendedLockRSSI + 5, "Unlock RSSI must maintain hysteresis above Lock RSSI")
            expect(rec.recommendedAwayDelay == 2, "Low jitter far samples should recommend 2s away delay")
            expect(rec.quality == .good, "Well-separated calm samples should have .good quality")
        }
        let smallGapCal = DistanceCalibrationCalculator.compute(
            nearSamples: [-50, -51, -50],
            farSamples: [-55, -54, -55]
        )
        expect(smallGapCal?.quality == .smallGap, "Close near/far signals should be flagged as .smallGap")
        expect(smallGapCal != nil && smallGapCal!.recommendedUnlockRSSI - smallGapCal!.recommendedLockRSSI >= 6,
               "Even narrow-gap calibration must preserve at least 6 dBm hysteresis")
        let noisyCal = DistanceCalibrationCalculator.compute(
            nearSamples: [-42, -44, -43],
            farSamples: [-60, -80, -62, -82, -64, -84]
        )
        expect(noisyCal?.quality == .noisy && noisyCal?.recommendedAwayDelay == 15,
               "High-jitter far samples should recommend 15s delay and .noisy quality")

        // 27. AppLockGuardEvaluator
        let rules = [
            AppLockGuardRule(bundleIdentifier: "com.googlecode.iterm2", appName: "iTerm2", matchMode: .frontmost, enabled: true),
            AppLockGuardRule(bundleIdentifier: "com.microsoft.rdc.macos", appName: "Windows App", matchMode: .running, enabled: true),
            AppLockGuardRule(bundleIdentifier: "com.apple.Safari", appName: "Safari", matchMode: .running, enabled: false),
        ]
        expect(AppLockGuardEvaluator.matchedRule(rules: rules, frontmostBundleID: "com.googlecode.iTerm2", runningBundleIDs: ["com.googlecode.iterm2"])?.appName == "iTerm2",
               "Frontmost rule should match case-insensitively")
        expect(AppLockGuardEvaluator.matchedRule(rules: rules, frontmostBundleID: "com.apple.Finder", runningBundleIDs: ["com.googlecode.iterm2"]) == nil,
               "Frontmost-only rule must not match when app is only in background")
        expect(AppLockGuardEvaluator.matchedRule(rules: rules, frontmostBundleID: "com.apple.Finder", runningBundleIDs: ["com.microsoft.rdc.macos"])?.appName == "Windows App",
               "Running rule must match even when app is in background")
        expect(AppLockGuardEvaluator.matchedRule(rules: rules, frontmostBundleID: "com.apple.Safari", runningBundleIDs: ["com.apple.Safari"]) == nil,
               "Disabled app guard rule must never match")

        // 28. ActivityHistoryInsightsBuilder
        let nowRef = Date()
        let yesterday = nowRef.addingTimeInterval(-36 * 3600)
        let twoWeeksAgo = nowRef.addingTimeInterval(-14 * 86400)
        let sampleEvents: [ActivityEvent] = [
            ActivityEvent(date: nowRef, kind: .unlocked, deviceName: "iPhone"),
            ActivityEvent(date: nowRef, kind: .lockedAway, deviceName: "iPhone"),
            ActivityEvent(date: nowRef, kind: .lockCanceled, deviceName: "iPhone"),
            ActivityEvent(date: nowRef, kind: .lockCanceled, deviceName: "iPhone"),
            ActivityEvent(date: yesterday, kind: .lockCanceled, deviceName: "Watch"),
            ActivityEvent(date: yesterday, kind: .unlocked, deviceName: "Watch"),
            ActivityEvent(date: yesterday, kind: .powerUnplugged, detail: "MacBook"),
            ActivityEvent(date: yesterday, kind: .intruded),
            ActivityEvent(date: twoWeeksAgo, kind: .unlocked, deviceName: "OldDevice"),
        ]
        let insights = ActivityHistoryInsightsBuilder.build(from: sampleEvents, now: nowRef)
        expect(insights.todayUnlocks == 1 && insights.todayLocks == 1, "Today insights should count only today's unlocks/locks")
        expect(insights.weekUnlocks == 2 && insights.weekLocks == 1, "Week insights should exclude events older than 7 days")
        expect(insights.weekCanceledLocks == 3 && insights.highCancelRateHint, "3 canceled locks out of 4 attempts must trigger sensitivity hint")
        expect(insights.weekAlerts == 2, "Week alerts must count both intruded and powerUnplugged")
        expect(insights.topDevices.first?.name == "iPhone" && insights.topDevices.first?.count == 2, "Top device must rank iPhone first")
        expect(ActivityHistoryInsightsBuilder.normalizedTriggerDeviceName("全部 4 台设备（最后：Mr.Kong Apple Watch）") == "Mr.Kong Apple Watch",
               "Aggregate zh label should resolve to actual trigger device")
        expect(ActivityHistoryInsightsBuilder.normalizedTriggerDeviceName("All 4 devices (last: Watch)") == "Watch",
               "Aggregate en label should resolve to actual trigger device")
        expect(ActivityHistoryInsightsBuilder.normalizedTriggerDeviceName("Mr.Kong AirPods Pro") == "Mr.Kong AirPods Pro",
               "Plain device name should be unchanged")

        // 29. New URL scheme actions (calibrate & status)
        expect(BLEUnlockURLAction.parse(URL(string: "bleunlock://calibrate")!) == .openCalibration, "bleunlock://calibrate must parse to .openCalibration")
        expect(BLEUnlockURLAction.parse(URL(string: "bleunlock://status")!) == .exportStatus, "bleunlock://status must parse to .exportStatus")

        // 30. In-app update release parser, SHA-256 verification, and bundle validation
        let releaseJSON = """
        {
          "tag_name": "v1.18.0",
          "html_url": "https://github.com/kriskongx/BLEUnlock/releases/tag/v1.18.0",
          "body": "## What's New\\n- In-app updater\\n",
          "assets": [
            {
              "name": "BLEUnlock-v1.18.0.dmg",
              "browser_download_url": "https://github.com/kriskongx/BLEUnlock/releases/download/v1.18.0/BLEUnlock-v1.18.0.dmg"
            },
            {
              "name": "BLEUnlock-v1.18.0.dmg.sha256",
              "browser_download_url": "https://github.com/kriskongx/BLEUnlock/releases/download/v1.18.0/BLEUnlock-v1.18.0.dmg.sha256"
            }
          ]
        }
        """.data(using: .utf8)!
        let parsedRelease = UpdateReleaseParser.parseReleaseInfo(from: releaseJSON)
        expect(parsedRelease?.version == "v1.18.0", "Release parser should extract tag_name")
        expect(parsedRelease?.releaseNotes == "## What's New\n- In-app updater", "Release parser should trim body notes")
        let pkg = parsedRelease.map { UpdateReleaseParser.makePackage(from: $0) }
        expect(pkg?.downloadURL?.lastPathComponent == "BLEUnlock-v1.18.0.dmg", "Package should pick .dmg download URL")
        expect(pkg?.sha256URL?.lastPathComponent == "BLEUnlock-v1.18.0.dmg.sha256", "Package should match corresponding .dmg.sha256 asset")

        expect(AppUpdateInstaller.isAllowedDownloadURL(URL(string: "https://github.com/a/b.dmg")!), "HTTPS GitHub download URL must be allowed")
        expect(AppUpdateInstaller.isAllowedDownloadURL(URL(string: "https://objects.githubusercontent.com/a/b.dmg")!), "HTTPS GitHub release CDN download URL must be allowed")
        expect(!AppUpdateInstaller.isAllowedDownloadURL(URL(string: "https://evil.example.com/a.dmg")!), "Arbitrary non-GitHub HTTPS host must be rejected")
        expect(!AppUpdateInstaller.isAllowedDownloadURL(URL(string: "http://github.com/a/b.dmg")!), "HTTP download URL must be rejected")
        expect(!AppUpdateInstaller.isAllowedDownloadURL(URL(string: "file:///tmp/a.dmg")!), "file:// URL must be rejected")

        let sampleHash = "2cf24dba5fb0a30e26e83b2ac5b9e29e1b161e5c1fa7425e73043362938b9824"
        let otherHash  = "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855"
        let multiLineSHA = """
        \(otherHash)  other.zip
        \(sampleHash.uppercased())  *BLEUnlock-v1.18.0.dmg
        """
        expect(AppUpdateInstaller.parseSHA256Text(multiLineSHA, expectedFilename: "BLEUnlock-v1.18.0.dmg") == sampleHash,
               "SHA-256 parser should match exact filename and lowercase hex")
        expect(AppUpdateInstaller.parseSHA256Text("  \(sampleHash)  \n") == sampleHash,
               "SHA-256 parser should accept bare 64-hex line")
        expect(AppUpdateInstaller.parseSHA256Text("not-a-valid-hash file.dmg") == nil,
               "SHA-256 parser must reject invalid hex")

        let tmpUpdateDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("BLEUnlock-UpdateTests-\(UUID().uuidString)", isDirectory: true)
        try! FileManager.default.createDirectory(at: tmpUpdateDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpUpdateDir) }

        let helloFile = tmpUpdateDir.appendingPathComponent("hello.bin")
        try! Data("hello".utf8).write(to: helloFile)
        let computedHelloHash = try! AppUpdateInstaller.sha256Hex(of: helloFile)
        expect(computedHelloHash == sampleHash, "Streaming SHA-256 of 'hello' must match standard vector")

        expect(AppUpdateInstaller.resolveInstallDestination(currentBundleURL: URL(fileURLWithPath: "/Applications/BLEUnlock.app")).path == "/Applications/BLEUnlock.app",
               "Installed /Applications bundle should update in place")
        expect(AppUpdateInstaller.resolveInstallDestination(currentBundleURL: URL(fileURLWithPath: "/Volumes/BLEUnlock/BLEUnlock.app")).path == "/Applications/BLEUnlock.app",
               "Running from mounted /Volumes DMG should install into /Applications/BLEUnlock.app")
        expect(AppUpdateInstaller.resolveInstallDestination(currentBundleURL: URL(fileURLWithPath: "/private/var/folders/xx/AppTranslocation/ABC/d/BLEUnlock.app")).path == "/Applications/BLEUnlock.app",
               "AppTranslocation path should redirect install to /Applications/BLEUnlock.app")

        let plistXML = """
        <?xml version="1.0" encoding="UTF-8"?>
        <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
        <plist version="1.0">
        <dict>
          <key>system-entities</key>
          <array>
            <dict><key>dev-entry</key><string>/dev/disk5</string></dict>
            <dict><key>dev-entry</key><string>/dev/disk5s1</string><key>mount-point</key><string>/Volumes/BLEUnlock 1</string></dict>
          </array>
        </dict>
        </plist>
        """.data(using: .utf8)!
        expect(AppUpdateInstaller.parseMountPoint(fromHdiutilPlistData: plistXML)?.path == "/Volumes/BLEUnlock 1",
               "hdiutil plist parser should extract mount-point cleanly")

        let fakeApp = tmpUpdateDir.appendingPathComponent("BLEUnlock.app", isDirectory: true)
        let fakeContents = fakeApp.appendingPathComponent("Contents", isDirectory: true)
        let fakeMacOS = fakeContents.appendingPathComponent("MacOS", isDirectory: true)
        try! FileManager.default.createDirectory(at: fakeMacOS, withIntermediateDirectories: true)
        let infoDict: [String: Any] = [
            "CFBundleIdentifier": "com.github.Skyearn.BLEUnlock",
            "CFBundleExecutable": "BLEUnlock",
            "CFBundleShortVersionString": "1.18.0"
        ]
        let infoData = try! PropertyListSerialization.data(fromPropertyList: infoDict, format: .xml, options: 0)
        try! infoData.write(to: fakeContents.appendingPathComponent("Info.plist"))
        try! Data("#!/bin/sh\n".utf8).write(to: fakeMacOS.appendingPathComponent("BLEUnlock"))

        let validated = try? AppUpdateInstaller.validateAppBundle(
            at: fakeApp,
            expectedBundleIdentifiers: ["com.github.Skyearn.BLEUnlock"]
        )
        expect(validated?.bundleID == "com.github.Skyearn.BLEUnlock" && validated?.version == "1.18.0",
               "Valid mock app bundle should pass bundle validation")
        let mismatched = try? AppUpdateInstaller.validateAppBundle(
            at: fakeApp,
            expectedBundleIdentifiers: ["com.other.App"]
        )
        expect(mismatched == nil, "Mismatched bundle identifier must fail validation")

        // 31. Adaptive fast-path & password unlock failure circuit breaker
        expect(AdaptiveUnlockPolicy.shouldFastFallback(
            mode: .adaptive, hasMonitoredWatch: true, isAnyWatchNearby: false,
            triggerIsWatch: false, hasStoredPassword: true, circuitBreakerOpen: false
        ), "Non-Watch unlock while monitored Watch is absent should skip Watch wait")
        expect(!AdaptiveUnlockPolicy.shouldFastFallback(
            mode: .adaptive, hasMonitoredWatch: true, isAnyWatchNearby: true,
            triggerIsWatch: false, hasStoredPassword: true, circuitBreakerOpen: false
        ), "When Watch is nearby, Adaptive mode must wait for Watch first")
        expect(!AdaptiveUnlockPolicy.shouldFastFallback(
            mode: .adaptive, hasMonitoredWatch: true, isAnyWatchNearby: false,
            triggerIsWatch: false, hasStoredPassword: true, circuitBreakerOpen: true
        ), "Tripped password circuit breaker must block adaptive fast-fallback")

        var breaker = PasswordUnlockCircuitBreaker(maxConsecutiveFailures: 2)
        expect(!breaker.isTripped && breaker.consecutiveFailures == 0, "Fresh circuit breaker starts closed")
        expect(!breaker.recordFailure() && !breaker.isTripped, "First failure must not trip 2-failure breaker")
        expect(breaker.recordFailure() && breaker.isTripped, "Second consecutive failure must trip breaker")
        expect(!breaker.recordFailure() && breaker.isTripped, "Already-tripped breaker stays open without re-tripping")
        breaker.reset()
        expect(!breaker.isTripped && breaker.consecutiveFailures == 0, "Breaker reset clears state")

        // 32. Chart event markers & multi-device per-device offset calibration
        let chartNowDate = Date()
        let chartNowUptime: TimeInterval = 5000
        let chartEvents: [ActivityEvent] = [
            ActivityEvent(date: chartNowDate.addingTimeInterval(-30), kind: .unlocked, deviceName: "iPhone", rssi: -52),
            ActivityEvent(date: chartNowDate.addingTimeInterval(-120), kind: .lockedAway, deviceName: "Watch", rssi: -84),
            ActivityEvent(date: chartNowDate.addingTimeInterval(-600), kind: .lockedSignalLost, deviceName: "Watch", rssi: -88),
            ActivityEvent(date: chartNowDate.addingTimeInterval(-45), kind: .scriptExecuted, deviceName: nil, detail: "test.sh"),
        ]
        let markers5m = RSSIChartEventMarker.markers(from: chartEvents, nowDate: chartNowDate, nowUptime: chartNowUptime, windowSeconds: 300)
        expect(markers5m.count == 2, "5-minute window should include 2 proximity events and exclude scriptRan and 10m-old event")
        expect(markers5m.first?.kind == .lockedAway && markers5m.last?.kind == .unlocked, "Event markers must be sorted oldest-to-newest")

        let airpodsOffset = DistanceCalibrationCalculator.recommendedDeviceOffset(
            nearMedian: -66, farMedian: -86, currentOffset: 0, globalUnlockRSSI: -60, globalLockRSSI: -80
        )
        expect(airpodsOffset == 6, "Weak AirPods (-76 mid vs -70 global mid) should recommend +6 dBm offset")
        let clampedOffset = DistanceCalibrationCalculator.recommendedDeviceOffset(
            nearMedian: -90, farMedian: -100, currentOffset: 0, globalUnlockRSSI: -50, globalLockRSSI: -70
        )
        expect(clampedOffset == 20, "Recommended device offset must clamp to +20 dBm max")

        // 33. Diagnostic text redaction & update codesign identity comparison
        let rawDiag = "curl https://admin:s3cr3t@nas.local/dav?token=abcd1234&chat_id=99999 /Users/alice/scripts/run.sh bot123456:ABCDEF1234567890 Authorization: Bearer xyz987"
        let redactedDiag = DiagnosticTextRedactor.redact(rawDiag, username: "alice")
        expect(!redactedDiag.contains("s3cr3t") && !redactedDiag.contains("abcd1234") && !redactedDiag.contains("99999"),
               "Redactor must mask credentials and sensitive query params")
        expect(!redactedDiag.contains("ABCDEF1234567890") && !redactedDiag.contains("xyz987") && !redactedDiag.contains("/Users/alice/"),
               "Redactor must mask bot tokens, Bearer tokens, and local username paths")

        let devID1 = AppUpdateInstaller.parseCodeSignIdentity(from: """
        Identifier=com.github.Skyearn.BLEUnlock
        Authority=Apple Development: dev@example.com (TEAM123)
        TeamIdentifier=H33R6F788H
        """)
        let devID2 = AppUpdateInstaller.parseCodeSignIdentity(from: """
        Identifier=com.github.Skyearn.BLEUnlock
        Authority=Developer ID Application: dev@example.com
        TeamIdentifier=H33R6F788H
        """)
        let adhocID = AppUpdateInstaller.parseCodeSignIdentity(from: "Signature=adhoc\nTeamIdentifier=not set")
        let unsignedID = AppUpdateInstaller.parseCodeSignIdentity(from: "BLEUnlock.app: code object is not signed at all")
        expect(!AppUpdateInstaller.signatureChangesRequirePermissionReapproval(current: devID1, candidate: devID2),
               "Same TeamIdentifier should not trigger signature change warning")
        expect(AppUpdateInstaller.signatureChangesRequirePermissionReapproval(current: devID1, candidate: adhocID),
               "Signed -> Ad-hoc must trigger signature change warning")
        expect(AppUpdateInstaller.signatureChangesRequirePermissionReapproval(current: devID1, candidate: unsignedID),
               "Signed -> Unsigned must trigger signature change warning")

        // 34. Display & Power Context Profiles + backward-compatible JSON decode
        let legacyProfileJSON = """
        {"id":"11111111-1111-1111-1111-111111111111","name":"LegacyOffice","enabled":true,"ssids":["CorpWiFi"],"unlockRSSI":-55,"lockRSSI":-75,"lockDelay":5,"pauseAutoLock":false,"intrudedOnlyWhenAway":true}
        """.data(using: .utf8)!
        let decodedLegacyProfile = try? JSONDecoder().decode(WiFiProfile.self, from: legacyProfileJSON)
        expect(decodedLegacyProfile != nil && decodedLegacyProfile!.displayNames.isEmpty && decodedLegacyProfile!.powerRequirement == .any,
               "Legacy WiFiProfile JSON without displayNames/powerRequirement must decode cleanly")

        let deskProfile = WiFiProfile(
            name: "DeskMonitor",
            ssids: [],
            displayNames: ["LG UltraFine", "Studio Display"],
            powerRequirement: .acPower,
            unlockRSSI: -60,
            lockRSSI: -80,
            lockDelay: 5
        )
        expect(deskProfile.matches(ssid: "", connectedDisplays: ["Built-in Retina Display", "Studio Display"], onACPower: true),
               "Display + AC profile should match even without Wi-Fi SSID")
        expect(!deskProfile.matches(ssid: "", connectedDisplays: ["Studio Display"], onACPower: false),
               "AC-only profile must not match on battery power")
        expect(!deskProfile.matches(ssid: "", connectedDisplays: ["Built-in Retina Display"], onACPower: true),
               "Display profile must not match when external monitor is disconnected")

        // 35. Clamshell unlock guard policy
        expect(ClamshellUnlockGuard.shouldSkipUnlock(clamshellClosed: true, hasExternalDisplay: false),
               "Closed laptop lid with no external monitor must skip proximity unlock")
        expect(!ClamshellUnlockGuard.shouldSkipUnlock(clamshellClosed: true, hasExternalDisplay: true),
               "Closed laptop lid docked to an external display must still allow unlock")
        expect(!ClamshellUnlockGuard.shouldSkipUnlock(clamshellClosed: false, hasExternalDisplay: false),
               "Open laptop lid must allow unlock normally")

        // 36. UserActivityIdleGuard policy
        expect(UserActivityIdleGuard.effectiveThreshold(graceSeconds: 30, lockDelay: 5) == 30,
               "Effective idle threshold should use graceSeconds when larger than lockDelay")
        expect(UserActivityIdleGuard.effectiveThreshold(graceSeconds: 15, lockDelay: 60) == 60,
               "Effective idle threshold should never be shorter than lockDelay")
        expect(UserActivityIdleGuard.shouldDeferLock(enabled: true, idleSeconds: 12, graceSeconds: 30, lockDelay: 5),
               "Active user within 30s grace must defer automatic lock")
        expect(!UserActivityIdleGuard.shouldDeferLock(enabled: true, idleSeconds: 35, graceSeconds: 30, lockDelay: 5),
               "Idle user past 30s grace must allow automatic lock")
        expect(!UserActivityIdleGuard.shouldDeferLock(enabled: false, idleSeconds: 1, graceSeconds: 30, lockDelay: 5),
               "Disabled activity guard must not defer automatic lock")

        // 37. FalseLockAdvisor rolling suggestion & dismiss cooldown
        var advisor = FalseLockAdvisor(rollingWindowSeconds: 3600, triggerThresholdCount: 2, quickManualUnlockWindowSeconds: 15, dismissCooldownSeconds: 3600)
        advisor.recordCountdownCanceled(at: 100, rssi: -74)
        expect(advisor.suggestion(now: 120, currentLockRSSI: -70) == nil,
               "Single false-lock sample must not trigger suggestion yet")
        advisor.recordManualUnlock(at: 150, secondsSinceAutoLock: 45, rssi: -72)
        expect(advisor.suggestion(now: 160, currentLockRSSI: -70) == nil,
               "Manual unlock after 45s (>15s window) must not count as a false lock")
        advisor.recordManualUnlock(at: 200, secondsSinceAutoLock: 8, rssi: -76)
        let sugg = advisor.suggestion(now: 210, currentLockRSSI: -70)
        expect(sugg != nil && sugg!.eventCount == 2 && sugg!.recommendedLockRSSI == -75 && sugg!.medianRSSI == -74,
               "Two false-lock signals should suggest relaxing lockRSSI by 5 dBm with median RSSI")
        advisor.dismiss(at: 220)
        expect(advisor.suggestion(now: 230, currentLockRSSI: -70) == nil,
               "Dismissed advisor must stay silent during cooldown")

        // 38. Extended Context Profile (audio devices, schedule window, on-enter script)
        let scriptID = UUID()
        let audioScheduleProfile = WiFiProfile(
            name: "WorkHeadphones",
            ssids: [],
            displayNames: [],
            audioDeviceNames: ["AirPods Pro"],
            powerRequirement: .any,
            schedule: AutoLockSchedule(enabled: true, startHour: 9, startMinute: 0, endHour: 18, endMinute: 0, activeWeekdays: [2, 3, 4, 5, 6]),
            onEnterScriptID: scriptID,
            unlockRSSI: -60,
            lockRSSI: -80,
            lockDelay: 10
        )
        var profileCal = Calendar(identifier: .gregorian)
        profileCal.timeZone = TimeZone.current
        let profileNoon = profileCal.date(from: DateComponents(year: 2026, month: 12, day: 14, hour: 12, minute: 0))!
        let profileNight = profileCal.date(from: DateComponents(year: 2026, month: 12, day: 14, hour: 21, minute: 0))!
        expect(audioScheduleProfile.matches(ssid: "", connectedDisplays: [], connectedAudioDevices: ["MacBook Pro Speakers", "AirPods Pro"], onACPower: Bool?.none, date: profileNoon),
               "Profile with audio device + schedule should match inside schedule when AirPods Pro connected")
        expect(!audioScheduleProfile.matches(ssid: "", connectedDisplays: [], connectedAudioDevices: ["AirPods Pro"], onACPower: Bool?.none, date: profileNight),
               "Profile with schedule must not match outside active hours")
        expect(!audioScheduleProfile.matches(ssid: "", connectedDisplays: [], connectedAudioDevices: ["MacBook Pro Speakers"], onACPower: Bool?.none, date: profileNoon),
               "Profile with audio device must not match when required audio device is disconnected")
        if let encodedProfile = try? JSONEncoder().encode(audioScheduleProfile),
           let decodedProfile = try? JSONDecoder().decode(WiFiProfile.self, from: encodedProfile) {
            expect(decodedProfile.audioDeviceNames == ["AirPods Pro"] && decodedProfile.onEnterScriptID == scriptID && decodedProfile.schedule?.enabled == true,
                   "Extended WiFiProfile fields must round-trip cleanly through Codable")
        } else {
            expect(false, "Extended WiFiProfile Codable round-trip failed")
        }

        // 39. One-click ProximityPreset matching & security invariants
        expect(ProximityPreset.matching(unlockEnabled: true, unlockRSSI: -60, lockEnabled: true, lockRSSI: -78, lockDelay: 5) == .office,
               "Office preset parameters should match .office")
        expect(ProximityPreset.matching(unlockEnabled: true, unlockRSSI: -68, lockEnabled: true, lockRSSI: -88, lockDelay: 15) == .home,
               "Home preset parameters should match .home")
        expect(ProximityPreset.matching(unlockEnabled: false, unlockRSSI: -100, lockEnabled: true, lockRSSI: -70, lockDelay: 2) == .highSecurity,
               "High security preset should disable unlock and match .highSecurity")
        expect(ProximityPreset.matching(unlockEnabled: true, unlockRSSI: -55, lockEnabled: true, lockRSSI: -75, lockDelay: 5) == nil,
               "Custom thresholds must not falsely match a built-in preset")
        let stdSnap = PrePresetSnapshot.standardDefault
        expect(ProximityPreset.matching(unlockEnabled: stdSnap.unlockRSSI != -100, unlockRSSI: stdSnap.unlockRSSI, lockEnabled: stdSnap.lockRSSI != -100, lockRSSI: stdSnap.lockRSSI, lockDelay: stdSnap.lockDelay) == nil,
               "PrePresetSnapshot.standardDefault must never match a built-in preset so canceling always unchecks")
        if let snapData = try? JSONEncoder().encode(stdSnap),
           let decodedSnap = try? JSONDecoder().decode(PrePresetSnapshot.self, from: snapData) {
            expect(decodedSnap == stdSnap, "PrePresetSnapshot must round-trip cleanly through Codable")
        } else {
            expect(false, "PrePresetSnapshot Codable round-trip failed")
        }

        // 40. IntruderAlertPolicy (High-Security / Lock-Only & Wake-Only away protection)
        expect(!IntruderAlertPolicy.shouldTrigger(hasMonitoredDevices: false, autoUnlockEnabled: true, unlockMode: .adaptive, deviceNearby: false, onlyWhenAway: true),
               "Must not trigger intruder alert when no devices are monitored")
        expect(IntruderAlertPolicy.shouldTrigger(hasMonitoredDevices: true, autoUnlockEnabled: false, unlockMode: .wakeOnly, deviceNearby: false, onlyWhenAway: true),
               "High-Security / Lock-Only mode must still trigger intruder anti-tamper when away")
        expect(!IntruderAlertPolicy.shouldTrigger(hasMonitoredDevices: true, autoUnlockEnabled: false, unlockMode: .wakeOnly, deviceNearby: true, onlyWhenAway: false),
               "Lock-Only / Wake-Only mode must not false-alarm when user unlocks manually while nearby")
        expect(!IntruderAlertPolicy.shouldTrigger(hasMonitoredDevices: true, autoUnlockEnabled: true, unlockMode: .adaptive, deviceNearby: true, onlyWhenAway: true),
               "When onlyWhenAway is enabled and device is nearby, manual/Watch unlock must not alert")
        expect(IntruderAlertPolicy.shouldTrigger(hasMonitoredDevices: true, autoUnlockEnabled: true, unlockMode: .adaptive, deviceNearby: true, onlyWhenAway: false),
               "When onlyWhenAway is disabled and auto-unlock is active, manual unlock nearby should alert")

        // 41. Notification provider API error detection, DingTalk strict sign encoding, and full channel redaction
        expect(EventNotificationClient.providerAPIError(for: .dingtalk, data: Data(#"{"errcode":310000,"errmsg":"sign not match"}"#.utf8)) != nil,
               "DingTalk non-zero errcode on HTTP 200 must be detected as an error")
        expect(EventNotificationClient.providerAPIError(for: .wecom, data: Data(#"{"errcode":0,"errmsg":"ok"}"#.utf8)) == nil,
               "WeCom errcode=0 must be treated as success")
        expect(EventNotificationClient.providerAPIError(for: .feishu, data: Data(#"{"StatusCode":19021,"StatusMessage":"sign match fail"}"#.utf8)) != nil,
               "Feishu non-zero StatusCode must be detected as an error")
        expect(EventNotificationClient.providerAPIError(for: .pushdeer, data: Data(#"{"code":80403,"error":"invalid key"}"#.utf8)) != nil,
               "PushDeer non-zero code must be detected as an error")
        expect(EventNotificationClient.providerAPIError(for: .bark, data: Data(#"{"code":400,"message":"device key empty"}"#.utf8)) != nil,
               "Bark non-200 code must be detected as an error")
        expect(EventNotificationClient.providerAPIError(for: .telegram, data: Data(#"{"ok":false,"description":"Unauthorized"}"#.utf8)) != nil,
               "Telegram ok=false must be detected as an error")

        let dingChannel = EventNotificationChannel(
            name: "Ding",
            provider: .dingtalk,
            endpointURL: "https://oapi.dingtalk.com/robot/send?access_token=tok123",
            tokenOrKey: "SECtestsecretkey1234567890"
        )
        let dingTestPayload = EventNotificationPayload(
            event: "locked_away",
            title: "Locked",
            body: "Mac locked",
            deviceName: "iPhone",
            deviceID: "ID",
            rssi: -82,
            hostName: "Mac",
            timestampISO8601: "2026-12-23T00:00:00Z"
        )
        if case .success(let dingReq) = EventNotificationClient.buildRequest(for: dingChannel, payload: dingTestPayload),
           let rawQuery = dingReq.url?.query {
            expect(rawQuery.contains("timestamp=") && rawQuery.contains("sign="),
                   "Signed DingTalk request must append timestamp and sign query params")
            expect(!rawQuery.contains("+"),
                   "DingTalk sign query param must percent-encode '+' instead of leaving raw '+'")
        } else {
            expect(false, "Signed DingTalk request build failed")
        }

        let redactWebhookCh = EventNotificationChannel(
            name: "Hook",
            provider: .webhook,
            endpointURL: "https://hooks.example.com/secret-path?api_key=abc123",
            tokenOrKey: "Bearer my-secret-token"
        )
        let redactedWebhook = redactWebhookCh.redactedForBackup()
        expect(redactedWebhook.tokenOrKey.isEmpty && !redactedWebhook.endpointURL.contains("secret-path") && !redactedWebhook.endpointURL.contains("abc123"),
               "Webhook backup redaction must strip token, path, and query secrets")

        let redactNtfyCh = EventNotificationChannel(
            name: "Ntfy",
            provider: .ntfy,
            endpointURL: "https://ntfy.sh/my-private-topic-999",
            tokenOrKey: "tk_secret"
        )
        let redactedNtfy = redactNtfyCh.redactedForBackup()
        expect(redactedNtfy.tokenOrKey.isEmpty && !redactedNtfy.endpointURL.contains("my-private-topic-999"),
               "ntfy backup redaction must strip token and private topic path")

        // 42. BackupCrypto decrypt rejects malformed salt / MAC lengths
        let badSaltEnvelope = Data(#"{"bleunlockEncryptedBackup":true,"version":1,"salt":"AAAA","iv":"AAAAAAAAAAAAAAAAAAAAAA==","ciphertext":"AAAA","mac":"AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA="}"#.utf8)
        do {
            _ = try BackupCrypto.decrypt(badSaltEnvelope, passphrase: "pass")
            expect(false, "BackupCrypto.decrypt must reject non-16-byte salt")
        } catch BackupCryptoError.invalidEnvelope {
            expect(true, "BackupCrypto.decrypt rejected short salt with .invalidEnvelope")
        } catch {
            expect(false, "BackupCrypto.decrypt threw unexpected error for short salt: \(error)")
        }
        let badMacEnvelope = Data(#"{"bleunlockEncryptedBackup":true,"version":1,"salt":"AAAAAAAAAAAAAAAAAAAAAA==","iv":"AAAAAAAAAAAAAAAAAAAAAA==","ciphertext":"AAAA","mac":"AAAA"}"#.utf8)
        do {
            _ = try BackupCrypto.decrypt(badMacEnvelope, passphrase: "pass")
            expect(false, "BackupCrypto.decrypt must reject non-32-byte MAC")
        } catch BackupCryptoError.invalidEnvelope {
            expect(true, "BackupCrypto.decrypt rejected short MAC with .invalidEnvelope")
        } catch {
            expect(false, "BackupCrypto.decrypt threw unexpected error for short MAC: \(error)")
        }

        // 43. Email (SMTP) notification config, MIME builder, response parser & redaction
        let qqEmail = EventNotificationChannel(
            name: "My QQ Mail",
            provider: .email,
            endpointURL: "smtp.qq.com:465",
            tokenOrKey: "authcode123",
            chatIDOrTarget: "",
            smtpUsername: "alice@qq.com",
            smtpSecurity: "auto"
        )
        if case .success(let parsedQQ) = SMTPNotificationClient.parseConfig(for: qqEmail) {
            expect(parsedQQ.host == "smtp.qq.com" && parsedQQ.port == 465 && parsedQQ.security == .ssl,
                   "Port 465 with auto security must resolve to implicit SSL")
            expect(parsedQQ.fromAddress == "alice@qq.com" && parsedQQ.recipients == ["alice@qq.com"],
                   "Empty recipient should default to sender email address")
        } else {
            expect(false, "Valid QQ SMTP channel should parse cleanly")
        }

        let gmailMulti = EventNotificationChannel(
            name: "Gmail",
            provider: .email,
            endpointURL: "smtp.gmail.com:587",
            tokenOrKey: "app-pass",
            chatIDOrTarget: "bob@example.com，carol@example.com; dave@example.com",
            smtpUsername: "apikey",
            smtpFromAddress: "alerts@mydomain.com",
            smtpSecurity: "auto"
        )
        if case .success(let parsedGmail) = SMTPNotificationClient.parseConfig(for: gmailMulti) {
            expect(parsedGmail.port == 587 && parsedGmail.security == .starttls,
                   "Port 587 with auto security must resolve to STARTTLS")
            expect(parsedGmail.fromAddress == "alerts@mydomain.com" && parsedGmail.recipients == ["bob@example.com", "carol@example.com", "dave@example.com"],
                   "Custom From address and multi-separator recipients must parse cleanly")
        } else {
            expect(false, "Valid Gmail multi-recipient channel should parse cleanly")
        }

        let injectedEmail = EventNotificationChannel(
            name: "Bad",
            provider: .email,
            endpointURL: "smtp.qq.com:465",
            tokenOrKey: "pass",
            chatIDOrTarget: "ok@example.com\r\nRCPT TO:<evil@example.com>",
            smtpUsername: "alice@qq.com"
        )
        if case .failure = SMTPNotificationClient.parseConfig(for: injectedEmail) {
            expect(true, "SMTP config parser rejected CR/LF header injection in recipient")
        } else {
            expect(false, "SMTP config parser must reject CR/LF injection")
        }

        let missingPassEmail = EventNotificationChannel(
            name: "NoPass",
            provider: .email,
            endpointURL: "smtp.qq.com:465",
            tokenOrKey: "",
            smtpUsername: "alice@qq.com"
        )
        if case .failure = EventNotificationClient.validateConfig(for: missingPassEmail) {
            expect(true, "SMTP config parser rejected username without password")
        } else {
            expect(false, "SMTP config parser must reject missing password when username is provided")
        }

        let mimePlain = String(
            data: SMTPNotificationClient.buildMIMEMessage(
                from: "alice@qq.com",
                recipients: ["bob@example.com"],
                subject: "BLEUnlock · 离开锁屏",
                body: "Mac locked\n.dot-line",
                jpegAttachment: nil
            ),
            encoding: .utf8
        )!
        expect(mimePlain.contains("Subject: =?UTF-8?B?"), "Non-ASCII Subject must use RFC 2047 UTF-8 Base64 encoding")
        expect(mimePlain.hasSuffix("\r\n.\r\n"), "SMTP MIME payload must end with CRLF dot CRLF terminator")
        expect(SMTPNotificationClient.dotStuff("hello\n.world").contains("\r\n..world\r\n.\r\n"),
               "SMTP dot-stuffing must escape leading dots")

        let fakeJPEG = Data([0xFF, 0xD8, 0xFF, 0xE0, 0x00, 0x10])
        let mimePhoto = String(
            data: SMTPNotificationClient.buildMIMEMessage(
                from: "alice@qq.com",
                recipients: ["bob@example.com"],
                subject: "Intruder Alert",
                body: "Snapshot attached",
                jpegAttachment: fakeJPEG
            ),
            encoding: .utf8
        )!
        expect(mimePhoto.contains("Content-Type: multipart/mixed;") &&
               mimePhoto.contains("Content-Disposition: attachment; filename=\"intruder.jpg\""),
               "Email with JPEG attachment must build multipart/mixed MIME message")

        var smtpBuf = Data("250-smtp.example.com\r\n250-STARTTLS\r\n250 AUTH PLAIN LOGIN\r\n".utf8)
        let ehloResp = SMTPNotificationClient.parseCompleteSMTPResponse(from: &smtpBuf)
        expect(ehloResp?.code == 250 && ehloResp?.lines.count == 3 && smtpBuf.isEmpty,
               "Multi-line SMTP response parser must collect continuation lines and consume buffer")
        let mechs = SMTPNotificationClient.supportedAuthMechanisms(from: ehloResp?.lines ?? [])
        expect(mechs.contains("PLAIN") && mechs.contains("LOGIN"),
               "EHLO capability parser must extract AUTH PLAIN and LOGIN")

        let emailWithCredURL = EventNotificationChannel(
            name: "Mail",
            provider: .email,
            endpointURL: "smtps://secretuser:secretpass@smtp.example.com:465",
            tokenOrKey: "topsecret",
            chatIDOrTarget: "me@example.com",
            smtpUsername: "me@example.com"
        )
        let redactedEmail = emailWithCredURL.redactedForBackup()
        expect(redactedEmail.tokenOrKey.isEmpty &&
               !redactedEmail.endpointURL.contains("secretpass") &&
               redactedEmail.endpointURL == "smtps://smtp.example.com:465",
               "Email backup redaction must strip password and URL credentials while keeping server host:port")

        // 44. Weekly Report aggregation, scheduler & OpenAI/Claude AI client
        var wrCal = Calendar(identifier: .gregorian)
        wrCal.timeZone = TimeZone(secondsFromGMT: 8 * 3600)!
        let wrNow = wrCal.date(from: DateComponents(year: 2026, month: 12, day: 30, hour: 10, minute: 0))!
        let wrEvents: [ActivityEvent] = [
            ActivityEvent(date: wrNow.addingTimeInterval(-3600), kind: .unlocked, deviceName: "iPhone"),
            ActivityEvent(date: wrNow.addingTimeInterval(-7200), kind: .lockedAway, deviceName: "iPhone"),
            ActivityEvent(date: wrNow.addingTimeInterval(-10000), kind: .lockCanceled, deviceName: "iPhone"),
            ActivityEvent(date: wrNow.addingTimeInterval(-20000), kind: .scriptExecuted, detail: "sync.sh"),
            ActivityEvent(date: wrNow.addingTimeInterval(-25000), kind: .intruded),
            ActivityEvent(date: wrNow.addingTimeInterval(-10 * 86400), kind: .unlocked, deviceName: "OldDevice")
        ]
        let wrSnap = WeeklyReportBuilder.build(
            events: wrEvents,
            briefs: [],
            scriptHistory: [],
            configContext: WeeklyReportConfigContext(unlockRSSI: -60, lockRSSI: -75, lockDelay: 5, passiveMode: false, unlockMode: "adaptive"),
            now: wrNow,
            calendar: wrCal
        )
        expect(wrSnap.totalUnlocks == 1 && wrSnap.totalAutoLocks == 1 && wrSnap.totalCanceledLocks == 1 && wrSnap.cancelRatePercent == 50,
               "WeeklyReportBuilder should count 7-day events and exclude 10-day-old events")
        expect(wrSnap.dailyStats.count == 7 && wrSnap.totalAlerts == 1 && wrSnap.totalScriptsOK == 1,
               "WeeklyReportBuilder should produce 7 daily buckets and aggregate alerts & scripts")
        let wrBody = WeeklyReportBuilder.formatNotificationBody(snapshot: wrSnap, hostName: "MyMac", chinese: true)
        expect(wrBody.contains("自动解锁：1") && wrBody.contains("取消率 50%"),
               "Formatted weekly report body should include key Chinese summary metrics")

        let monConfig = WeeklyReportConfig(enabled: true, weekday: 2, hour: 9, minute: 0) // Monday 09:00
        let monAfter = wrCal.date(from: DateComponents(year: 2026, month: 12, day: 28, hour: 10, minute: 30))! // Mon 10:30
        let dueKey = WeeklyReportScheduler.duePeriodKey(config: monConfig, now: monAfter, calendar: wrCal)
        expect(dueKey == "2026-12-28-09:00", "Weekly scheduler must detect due report shortly after scheduled slot")
        var sentMonConfig = monConfig
        sentMonConfig.lastSentPeriodKey = dueKey
        expect(WeeklyReportScheduler.duePeriodKey(config: sentMonConfig, now: monAfter, calendar: wrCal) == nil,
               "Weekly scheduler must not re-send for the same period key")
        let thuLate = wrCal.date(from: DateComponents(year: 2026, month: 12, day: 31, hour: 15, minute: 0))! // >48h after Mon 09:00
        expect(WeeklyReportScheduler.duePeriodKey(config: monConfig, now: thuLate, calendar: wrCal) == nil,
               "Weekly scheduler must skip catch-up outside 48h window")

        expect(AIAnalysisClient.resolvedEndpointURL(format: .openAI, raw: "https://api.openai.com/v1")?.absoluteString == "https://api.openai.com/v1/chat/completions",
               "OpenAI /v1 base URL should resolve to /v1/chat/completions")
        expect(AIAnalysisClient.resolvedEndpointURL(format: .openAI, raw: "https://api.deepseek.com")?.absoluteString == "https://api.deepseek.com/v1/chat/completions",
               "OpenAI root URL should resolve to /v1/chat/completions")
        expect(AIAnalysisClient.resolvedEndpointURL(format: .claude, raw: "https://api.anthropic.com")?.absoluteString == "https://api.anthropic.com/v1/messages",
               "Claude root URL should resolve to /v1/messages")
        expect(AIAnalysisClient.resolvedEndpointURL(format: .claude, raw: "https://proxy.example.com/v1/messages")?.absoluteString == "https://proxy.example.com/v1/messages",
               "Full Claude messages URL must not be duplicated")

        let localOllama = AIAnalysisConfig(enabled: true, format: .openAI, endpointURL: "http://127.0.0.1:11434/v1", apiKey: "", model: "qwen2.5:7b")
        if case .success(let ollamaReq) = AIAnalysisClient.buildRequest(config: localOllama, systemPrompt: "sys", userPrompt: "hi") {
            expect(ollamaReq.url?.absoluteString == "http://127.0.0.1:11434/v1/chat/completions",
                   "Local Ollama OpenAI request should succeed without API key")
        } else {
            expect(false, "Local Ollama AI request build failed")
        }

        let claudeCfg = AIAnalysisConfig(enabled: true, format: .claude, endpointURL: "https://api.anthropic.com/v1", apiKey: "sk-ant-test", model: "claude-sonnet-4-5")
        if case .success(let claudeReq) = AIAnalysisClient.buildRequest(config: claudeCfg, systemPrompt: "sys", userPrompt: "hi") {
            expect(claudeReq.value(forHTTPHeaderField: "x-api-key") == "sk-ant-test" &&
                   claudeReq.value(forHTTPHeaderField: "anthropic-version") == "2023-06-01",
                   "Claude request must attach x-api-key and anthropic-version headers")
        } else {
            expect(false, "Claude AI request build failed")
        }

        let openAIRespData = Data(#"{"choices":[{"message":{"content":"Great week!"}}]}"#.utf8)
        expect(AIAnalysisClient.extractAssistantText(format: .openAI, data: openAIRespData) == "Great week!",
               "OpenAI response extractor should parse message.content string")
        let claudeRespData = Data(#"{"content":[{"type":"thinking","thinking":"hmm"},{"type":"text","text":"All thresholds healthy."}]}"#.utf8)
        expect(AIAnalysisClient.extractAssistantText(format: .claude, data: claudeRespData) == "All thresholds healthy.",
               "Claude response extractor should ignore thinking blocks and return text content")
        let redactedAI = claudeCfg.redactedForBackup()
        expect(redactedAI.apiKey.isEmpty && redactedAI.model == "claude-sonnet-4-5",
               "AI config backup redaction must strip API key while preserving model")

        // 45. 15/30-day weekly report range, cross-day departure counting & AI insight section parser
        let snap15 = WeeklyReportBuilder.build(
            events: wrEvents,
            briefs: [],
            scriptHistory: [],
            configContext: nil,
            periodDays: 15,
            now: wrNow,
            calendar: wrCal
        )
        expect(snap15.periodDays == 15 && snap15.dailyStats.count == 15 && snap15.totalUnlocks == 2,
               "15-day report should produce 15 daily buckets and include 10-day-old events")

        let parsedAI = AIInsightParser.parse("""
        1) 本周概览与使用规律
        共自动解锁 12 次，主设备为 iPhone。

        2) 安全与自动化健康度
        - 取消率 0%，表现良好
        - 脚本 36 次全部成功

        3) 阈值与体验优化建议
        当前 `unlockRSSI=-60` 稳定，保持现状即可。
        """)
        expect(parsedAI.count == 3 &&
               parsedAI[0].kind == .overview && parsedAI[0].title == "本周概览与使用规律" &&
               parsedAI[1].kind == .security && parsedAI[1].bullets.count == 2 &&
               parsedAI[2].kind == .tuning && parsedAI[2].paragraphs.count == 1,
               "AIInsightParser must extract structured sections, bullets, and semantic kinds cleanly")

        let denseParsed = AIInsightParser.parse("""
        1) 周期概览与使用规律
        本周自动解锁12次、自动锁定8次。设备以 iPhone 为主 (18次)。共8次离开，累计93小时。
        """)
        expect(denseParsed.count == 1 && denseParsed[0].bullets.count == 3 && denseParsed[0].paragraphs.isEmpty,
               "AIInsightParser must split dense multi-sentence paragraphs into separate scannable bullets")

        // 46. HTML Email multipart/alternative, markdown/XSS escaping & hidden AI model name
        var wrWithAI = wrSnap
        wrWithAI.aiSummary = "1) 周期概览与使用规律\n- **状态**：`unlockRSSI=-60` 稳定。"
        wrWithAI.aiModelUsed = "gpt-6-luna"
        let plainWeeklyWithAI = WeeklyReportBuilder.formatNotificationBody(snapshot: wrWithAI, hostName: "My<Mac>", chinese: true)
        expect(plainWeeklyWithAI.contains("【AI 智能分析】") && !plainWeeklyWithAI.contains("gpt-6-luna"),
               "Plain-text weekly report must not expose concrete AI model name")
        let htmlWeekly = WeeklyReportBuilder.formatNotificationHTML(snapshot: wrWithAI, hostName: "My<Mac>", chinese: true)
        expect(htmlWeekly.contains("<!DOCTYPE html>") && htmlWeekly.contains("My&lt;Mac&gt;") &&
               htmlWeekly.contains("<strong") && htmlWeekly.contains("<code") &&
               !htmlWeekly.contains("gpt-6-luna"),
               "Weekly HTML email must escape host HTML, render inline markdown, and hide AI model name")
        let mimeAlt = String(
            data: SMTPNotificationClient.buildMIMEMessage(
                from: "alice@qq.com",
                recipients: ["bob@example.com"],
                subject: "Weekly Report",
                body: plainWeeklyWithAI,
                htmlBody: htmlWeekly,
                jpegAttachment: nil
            ),
            encoding: .utf8
        )!
        expect(mimeAlt.contains("Content-Type: multipart/alternative;") &&
               mimeAlt.contains("Content-Type: text/plain; charset=\"UTF-8\"") &&
               mimeAlt.contains("Content-Type: text/html; charset=\"UTF-8\""),
               "SMTP HTML email must produce multipart/alternative with text/plain and text/html parts")
        let mimeMixedAlt = String(
            data: SMTPNotificationClient.buildMIMEMessage(
                from: "alice@qq.com",
                recipients: ["bob@example.com"],
                subject: "Intruder Alert",
                body: "Alert",
                htmlBody: "<b>Alert</b>",
                jpegAttachment: fakeJPEG
            ),
            encoding: .utf8
        )!
        expect(mimeMixedAlt.contains("Content-Type: multipart/mixed;") &&
               mimeMixedAlt.contains("Content-Type: multipart/alternative;") &&
               mimeMixedAlt.contains("Content-Disposition: attachment; filename=\"intruder.jpg\""),
               "SMTP photo+HTML email must nest multipart/alternative inside multipart/mixed")

        checkScreenLocks()
        checkSignalLearning()
        checkSignalReplay()
        checkReturnBriefs(ble: ble)
        print("Passed \(checks) feature, naming, hotkey, crypto, notification, profile, semver, updater, and calibration checks")
    }
}
