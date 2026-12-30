import AVFoundation
import Cocoa
import CoreImage
import IOKit.ps
import UniformTypeIdentifiers

struct IntruderSnapshotFile: Identifiable, Equatable {
    var id: String { url.path }
    let url: URL
    let fileName: String
    let createdAt: Date
    let sizeBytes: Int
}

// MARK: - Intruder Silent Camera Snapshot Capturer

enum IntruderSnapshotError: LocalizedError {
    case cameraPermissionDenied
    case noCameraAvailable
    case captureFailed(String)
    case captureTimeout

    var errorDescription: String? {
        switch self {
        case .cameraPermissionDenied:
            return t("ui_intruder_cam_denied")
        case .noCameraAvailable:
            return t("ui_intruder_cam_unavailable")
        case .captureFailed(let msg):
            return msg
        case .captureTimeout:
            return t("ui_intruder_cam_timeout")
        }
    }
}

final class IntruderCameraCapturer: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate {
    private let queue = DispatchQueue(label: "com.github.Skyearn.BLEUnlock.camera", qos: .userInitiated)
    private let ciContext = CIContext(options: nil)
    private var session: AVCaptureSession?
    private var completion: ((Result<Data, Error>) -> Void)?
    private var frameCount = 0
    private var startedAt: TimeInterval = 0
    private var timeoutWorkItem: DispatchWorkItem?
    private var finished = false

    deinit {
        cancel()
    }

    func cancel() {
        queue.async { [weak self] in
            self?.finishIfNeeded(result: .failure(IntruderSnapshotError.captureFailed("Cancelled")))
        }
    }

    func captureJPEG(completion: @escaping (Result<Data, Error>) -> Void) {
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized:
            startCaptureSession(completion: completion)
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .video) { [weak self] granted in
                guard let self = self else {
                    DispatchQueue.main.async { completion(.failure(IntruderSnapshotError.captureFailed("Cancelled"))) }
                    return
                }
                if granted {
                    self.startCaptureSession(completion: completion)
                } else {
                    DispatchQueue.main.async { completion(.failure(IntruderSnapshotError.cameraPermissionDenied)) }
                }
            }
        case .denied, .restricted:
            DispatchQueue.main.async { completion(.failure(IntruderSnapshotError.cameraPermissionDenied)) }
        @unknown default:
            DispatchQueue.main.async { completion(.failure(IntruderSnapshotError.cameraPermissionDenied)) }
        }
    }

    private func startCaptureSession(completion: @escaping (Result<Data, Error>) -> Void) {
        queue.async { [weak self] in
            guard let self = self else {
                DispatchQueue.main.async { completion(.failure(IntruderSnapshotError.captureFailed("Cancelled"))) }
                return
            }
            if !self.finished && self.completion != nil {
                self.finishIfNeeded(result: .failure(IntruderSnapshotError.captureFailed("Superseded")))
            } else {
                self.finishIfNeeded(result: nil)
            }
            self.finished = false
            self.frameCount = 0
            self.startedAt = ProcessInfo.processInfo.systemUptime
            self.completion = completion

            guard let device = AVCaptureDevice.default(for: .video) else {
                self.finishIfNeeded(result: .failure(IntruderSnapshotError.noCameraAvailable))
                return
            }

            let session = AVCaptureSession()
            if session.canSetSessionPreset(.hd1280x720) {
                session.sessionPreset = .hd1280x720
            } else if session.canSetSessionPreset(.medium) {
                session.sessionPreset = .medium
            }

            do {
                let input = try AVCaptureDeviceInput(device: device)
                guard session.canAddInput(input) else {
                    self.finishIfNeeded(result: .failure(IntruderSnapshotError.captureFailed("Cannot attach camera input")))
                    return
                }
                session.addInput(input)
            } catch {
                self.finishIfNeeded(result: .failure(error))
                return
            }

            let output = AVCaptureVideoDataOutput()
            output.alwaysDiscardsLateVideoFrames = true
            output.videoSettings = [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            ]
            output.setSampleBufferDelegate(self, queue: self.queue)
            guard session.canAddOutput(output) else {
                self.finishIfNeeded(result: .failure(IntruderSnapshotError.captureFailed("Cannot attach video output")))
                return
            }
            session.addOutput(output)

            self.session = session
            let timeout = DispatchWorkItem { [weak self] in
                self?.finishIfNeeded(result: .failure(IntruderSnapshotError.captureTimeout))
            }
            self.timeoutWorkItem = timeout
            self.queue.asyncAfter(deadline: .now() + 4.0, execute: timeout)
            session.startRunning()
        }
    }

    func captureOutput(
        _ output: AVCaptureOutput,
        didOutput sampleBuffer: CMSampleBuffer,
        from connection: AVCaptureConnection
    ) {
        guard !finished else { return }
        frameCount += 1
        let elapsed = ProcessInfo.processInfo.systemUptime - startedAt
        // Allow ~0.55s / 8 frames for auto-exposure & white balance to settle so the frame is not dark.
        if frameCount < 8 && elapsed < 0.75 {
            return
        }
        guard let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else {
            return
        }
        let ciImage = CIImage(cvPixelBuffer: pixelBuffer)
        guard let cgImage = ciContext.createCGImage(ciImage, from: ciImage.extent) else {
            finishIfNeeded(result: .failure(IntruderSnapshotError.captureFailed("Failed to render camera frame")))
            return
        }
        let rep = NSBitmapImageRep(cgImage: cgImage)
        guard let jpegData = rep.representation(using: .jpeg, properties: [.compressionFactor: 0.82]) else {
            finishIfNeeded(result: .failure(IntruderSnapshotError.captureFailed("Failed to encode JPEG")))
            return
        }
        finishIfNeeded(result: .success(jpegData))
    }

    private func finishIfNeeded(result: Result<Data, Error>?) {
        timeoutWorkItem?.cancel()
        timeoutWorkItem = nil
        if let activeSession = session {
            if activeSession.isRunning {
                activeSession.stopRunning()
            }
            session = nil
        }
        guard let result = result, !finished else { return }
        finished = true
        let cb = completion
        completion = nil
        DispatchQueue.main.async {
            cb?(result)
        }
    }
}

// MARK: - Power Source Monitor (Away Power-Unplug Detection)

final class PowerSourceMonitor {
    private var runLoopSource: CFRunLoopSource?
    private let onChange: (Bool) -> Void

    init(onChange: @escaping (Bool) -> Void) {
        self.onChange = onChange
    }

    deinit {
        stop()
    }

    static func isOnACPower() -> Bool? {
        SystemContextDetector.isOnACPower()
    }

    func start() {
        guard runLoopSource == nil else { return }
        let context = Unmanaged.passUnretained(self).toOpaque()
        let callback: IOPowerSourceCallbackType = { ctx in
            guard let ctx = ctx else { return }
            let monitor = Unmanaged<PowerSourceMonitor>.fromOpaque(ctx).takeUnretainedValue()
            if let onAC = PowerSourceMonitor.isOnACPower() {
                DispatchQueue.main.async {
                    monitor.onChange(onAC)
                }
            }
        }
        if let source = IOPSNotificationCreateRunLoopSource(callback, context)?.takeRetainedValue() {
            runLoopSource = source
            CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        }
    }

    func stop() {
        guard let source = runLoopSource else { return }
        runLoopSource = nil
        let teardown = {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes)
            CFRunLoopSourceInvalidate(source)
        }
        if Thread.isMainThread {
            teardown()
        } else {
            DispatchQueue.main.async(execute: teardown)
        }
    }
}

// MARK: - AppDelegate Extensions: App Lock Guard, Anti-Tamper & External Status

extension AppDelegate {
    // MARK: - Running / Frontmost App Lock-Guard Whitelist

    func appLockGuardRules() -> [AppLockGuardRule] {
        if let cached = appLockGuardRulesCache { return cached }
        if let data = prefs.data(forKey: appLockGuardRulesKey),
           let decoded = try? JSONDecoder().decode([AppLockGuardRule].self, from: data) {
            appLockGuardRulesCache = decoded
            return decoded
        }
        appLockGuardRulesCache = []
        return []
    }

    func saveAppLockGuardRules(_ rules: [AppLockGuardRule]) {
        appLockGuardRulesCache = rules
        if let data = try? JSONEncoder().encode(rules) {
            prefs.set(data, forKey: appLockGuardRulesKey)
        }
        scheduleWebDAVAutoBackupIfNeeded()
        notifyModernUI()
    }

    func addAppLockGuardRule(bundleIdentifier: String, appName: String, matchMode: AppGuardMatchMode = .frontmost) {
        let trimmedID = bundleIdentifier.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedID.isEmpty else { return }
        var rules = appLockGuardRules()
        if let idx = rules.firstIndex(where: { $0.bundleIdentifier.caseInsensitiveCompare(trimmedID) == .orderedSame }) {
            rules[idx].enabled = true
            rules[idx].matchMode = matchMode
            if !appName.isEmpty { rules[idx].appName = appName }
        } else {
            let label = appName.isEmpty ? trimmedID : appName
            rules.append(AppLockGuardRule(bundleIdentifier: trimmedID, appName: label, matchMode: matchMode, enabled: true))
        }
        saveAppLockGuardRules(rules)
        AppLogger.shared.log(.lock, "已添加应用防锁屏规则：\(appName)（\(trimmedID)）")
    }

    func removeAppLockGuardRule(id: UUID) {
        var rules = appLockGuardRules()
        rules.removeAll { $0.id == id }
        saveAppLockGuardRules(rules)
    }

    func moveAppLockGuardRule(from sourceIndex: Int, to destinationIndex: Int) {
        var rules = appLockGuardRules()
        guard sourceIndex >= 0, sourceIndex < rules.count,
              destinationIndex >= 0, destinationIndex < rules.count,
              sourceIndex != destinationIndex else {
            return
        }
        let moved = rules.remove(at: sourceIndex)
        rules.insert(moved, at: destinationIndex)
        saveAppLockGuardRules(rules)
    }

    func setAppLockGuardRuleEnabled(id: UUID, enabled: Bool) {
        var rules = appLockGuardRules()
        if let idx = rules.firstIndex(where: { $0.id == id }) {
            rules[idx].enabled = enabled
            saveAppLockGuardRules(rules)
        }
    }

    func setAppLockGuardRuleMatchMode(id: UUID, mode: AppGuardMatchMode) {
        var rules = appLockGuardRules()
        if let idx = rules.firstIndex(where: { $0.id == id }) {
            rules[idx].matchMode = mode
            saveAppLockGuardRules(rules)
        }
    }

    func activeAppLockGuardRule() -> AppLockGuardRule? {
        let rules = appLockGuardRules()
        guard rules.contains(where: { $0.enabled }) else { return nil }
        let ws = NSWorkspace.shared
        let frontID = ws.frontmostApplication?.bundleIdentifier
        let runningIDs = Set(ws.runningApplications.compactMap { $0.bundleIdentifier })
        return AppLockGuardEvaluator.matchedRule(
            rules: rules,
            frontmostBundleID: frontID,
            runningBundleIDs: runningIDs
        )
    }

    func runningUserApplications() -> [(bundleIdentifier: String, appName: String)] {
        let ownID = Bundle.main.bundleIdentifier?.lowercased() ?? ""
        var seen = Set<String>()
        var results: [(String, String)] = []
        for app in NSWorkspace.shared.runningApplications where app.activationPolicy == .regular {
            guard let bid = app.bundleIdentifier, !bid.isEmpty else { continue }
            let lower = bid.lowercased()
            if lower == ownID || seen.contains(lower) { continue }
            seen.insert(lower)
            let name = app.localizedName ?? bid
            results.append((bid, name))
        }
        return results.sorted { $0.1.localizedStandardCompare($1.1) == .orderedAscending }
    }

    func pickApplicationForLockGuard() {
        let panel = NSOpenPanel()
        panel.title = t("ui_app_guard_choose_panel")
        panel.allowedContentTypes = [.applicationBundle]
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.directoryURL = URL(fileURLWithPath: "/Applications", isDirectory: true)
        NSApp.activate(ignoringOtherApps: true)
        guard panel.runModal() == .OK, let url = panel.url else { return }
        guard let bundle = Bundle(url: url), let bid = bundle.bundleIdentifier, !bid.isEmpty else { return }
        let name = (bundle.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String)
            ?? (bundle.object(forInfoDictionaryKey: "CFBundleName") as? String)
            ?? url.deletingPathExtension().lastPathComponent
        addAppLockGuardRule(bundleIdentifier: bid, appName: name, matchMode: .frontmost)
    }

    func pickApplicationForAssertionWhitelist() {
        let panel = NSOpenPanel()
        panel.title = t("ui_app_guard_choose_panel")
        panel.allowedContentTypes = [.applicationBundle]
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.directoryURL = URL(fileURLWithPath: "/Applications", isDirectory: true)
        NSApp.activate(ignoringOtherApps: true)
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let bundle = Bundle(url: url)
        let name = (bundle?.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String)
            ?? (bundle?.object(forInfoDictionaryKey: "CFBundleName") as? String)
            ?? url.deletingPathExtension().lastPathComponent
        addIgnoredAssertionProcess(name)
    }

    // MARK: - Anti-Tamper: Intruder Snapshot & Away Power-Unplug Alert

    func isIntruderSnapshotEnabled() -> Bool {
        prefs.bool(forKey: intruderSnapshotEnabledKey)
    }

    func setIntruderSnapshotEnabled(_ enabled: Bool) {
        prefs.set(enabled, forKey: intruderSnapshotEnabledKey)
        if enabled {
            if AVCaptureDevice.authorizationStatus(for: .video) == .notDetermined {
                AVCaptureDevice.requestAccess(for: .video) { _ in }
            }
        }
        scheduleWebDAVAutoBackupIfNeeded()
        notifyModernUI()
    }

    func isIntruderSnapshotSendToNotificationsEnabled() -> Bool {
        if prefs.object(forKey: intruderSnapshotSendToNotificationsKey) == nil {
            return true
        }
        return prefs.bool(forKey: intruderSnapshotSendToNotificationsKey)
    }

    func setIntruderSnapshotSendToNotificationsEnabled(_ enabled: Bool) {
        prefs.set(enabled, forKey: intruderSnapshotSendToNotificationsKey)
        scheduleWebDAVAutoBackupIfNeeded()
        notifyModernUI()
    }

    func isPowerUnplugAlertEnabled() -> Bool {
        prefs.bool(forKey: powerUnplugAlertEnabledKey)
    }

    func setPowerUnplugAlertEnabled(_ enabled: Bool) {
        prefs.set(enabled, forKey: powerUnplugAlertEnabledKey)
        if enabled {
            startPowerSourceMonitoringIfNeeded()
        }
        scheduleWebDAVAutoBackupIfNeeded()
        notifyModernUI()
    }

    func isAntiTamperPlayAlarmSoundEnabled() -> Bool {
        prefs.bool(forKey: antiTamperPlayAlarmSoundKey)
    }

    func setAntiTamperPlayAlarmSound(_ enabled: Bool) {
        prefs.set(enabled, forKey: antiTamperPlayAlarmSoundKey)
        scheduleWebDAVAutoBackupIfNeeded()
        notifyModernUI()
    }

    func isAntiTamperRelockOnIntruderEnabled() -> Bool {
        prefs.bool(forKey: antiTamperRelockOnIntruderKey)
    }

    func setAntiTamperRelockOnIntruder(_ enabled: Bool) {
        prefs.set(enabled, forKey: antiTamperRelockOnIntruderKey)
        scheduleWebDAVAutoBackupIfNeeded()
        notifyModernUI()
    }

    func playAntiTamperAlarmSound() {
        let soundName = NSSound.Name("Sosumi")
        for idx in 0..<3 {
            DispatchQueue.main.asyncAfter(deadline: .now() + Double(idx) * 0.45) {
                if let sound = NSSound(named: soundName) {
                    sound.volume = 1.0
                    sound.play()
                } else {
                    NSSound.beep()
                }
            }
        }
    }

    func handleAntiTamperIntruderEscalation(deviceNearby: Bool) {
        if isAntiTamperPlayAlarmSoundEnabled() {
            playAntiTamperAlarmSound()
            AppLogger.shared.log(.lock, "防篡改告警：检测到非蓝牙解锁，已播放警示提示音")
        }
        if isAntiTamperRelockOnIntruderEnabled() && !deviceNearby {
            AppLogger.shared.log(.lock, "防篡改响应：监控设备不在附近，2 秒后将自动二次锁屏")
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) { [weak self] in
                guard let self = self else { return }
                guard !self.isScreenLocked(), !self.ble.hasNearbyMonitoredDevice() else { return }
                AppLogger.shared.log(.lock, "防篡改响应：执行二次锁屏")
                self.requestScreenLock(.antiTamper)
            }
        }
    }

    func listIntruderSnapshots() -> [IntruderSnapshotFile] {
        guard let dir = intruderSnapshotsDirectoryURL(),
              let items = try? FileManager.default.contentsOfDirectory(
                at: dir,
                includingPropertiesForKeys: [.creationDateKey, .fileSizeKey],
                options: [.skipsHiddenFiles]
              ) else {
            return []
        }
        return items
            .filter { $0.pathExtension.lowercased() == "jpg" }
            .compactMap { url -> IntruderSnapshotFile? in
                let vals = try? url.resourceValues(forKeys: [.creationDateKey, .fileSizeKey])
                return IntruderSnapshotFile(
                    url: url,
                    fileName: url.lastPathComponent,
                    createdAt: vals?.creationDate ?? Date.distantPast,
                    sizeBytes: vals?.fileSize ?? 0
                )
            }
            .sorted { $0.createdAt > $1.createdAt }
    }

    func deleteIntruderSnapshot(url: URL) {
        try? FileManager.default.removeItem(at: url)
        intruderSnapshotCountCache = nil
        notifyModernUI()
    }

    func intruderSnapshotsDirectoryURL() -> URL? {
        guard let dir = appSupportDirectoryURL()?.appendingPathComponent("IntruderSnapshots", isDirectory: true) else {
            return nil
        }
        if !FileManager.default.fileExists(atPath: dir.path) {
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        }
        return dir
    }

    func intruderSnapshotCount() -> Int {
        if let cached = intruderSnapshotCountCache { return cached }
        guard let dir = intruderSnapshotsDirectoryURL(),
              let items = try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil) else {
            intruderSnapshotCountCache = 0
            return 0
        }
        let count = items.filter { $0.pathExtension.lowercased() == "jpg" }.count
        intruderSnapshotCountCache = count
        return count
    }

    func openIntruderSnapshotsFolder() {
        guard let dir = intruderSnapshotsDirectoryURL() else { return }
        NSWorkspace.shared.open(dir)
    }

    func clearIntruderSnapshots() {
        guard let dir = intruderSnapshotsDirectoryURL(),
              let items = try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil) else {
            return
        }
        for item in items where item.pathExtension.lowercased() == "jpg" {
            try? FileManager.default.removeItem(at: item)
        }
        intruderSnapshotCountCache = 0
        AppLogger.shared.log(.system, "已清空本地入侵抓拍照片")
        notifyModernUI()
    }

    func captureIntruderSnapshotIfEnabled() {
        guard isIntruderSnapshotEnabled() else { return }
        captureIntruderSnapshot(isTest: false, completion: nil)
    }

    func captureIntruderSnapshot(isTest: Bool, completion: ((Result<URL, Error>) -> Void)?) {
        activeCameraCapturer?.cancel()
        let capturer = IntruderCameraCapturer()
        activeCameraCapturer = capturer
        capturer.captureJPEG { [weak self] result in
            guard let self = self else { return }
            if self.activeCameraCapturer === capturer {
                self.activeCameraCapturer = nil
            }
            switch result {
            case .success(let jpegData):
                guard let dir = self.intruderSnapshotsDirectoryURL() else {
                    completion?(.failure(IntruderSnapshotError.captureFailed("Missing snapshots directory")))
                    return
                }
                let df = DateFormatter()
                df.locale = Locale(identifier: "en_US_POSIX")
                df.calendar = Calendar(identifier: .gregorian)
                df.dateFormat = "yyyy-MM-dd_HH-mm-ss_SSS"
                let prefix = isTest ? "test" : "intruder"
                let uniqueSuffix = UUID().uuidString.prefix(4).lowercased()
                let fileURL = dir.appendingPathComponent("\(prefix)_\(df.string(from: Date()))_\(uniqueSuffix).jpg")
                do {
                    try jpegData.write(to: fileURL, options: .atomic)
                    self.pruneOldIntruderSnapshots(in: dir, maxKeep: 30)
                    self.intruderSnapshotCountCache = nil
                    AppLogger.shared.log(.lock, "已保存摄像头安全抓拍：\(fileURL.lastPathComponent)（\(jpegData.count / 1024) KB）")
                    if !isTest && self.isIntruderSnapshotSendToNotificationsEnabled() {
                        self.sendIntruderPhotoToChannels(jpegData: jpegData, fileName: fileURL.lastPathComponent)
                    }
                    self.notifyModernUI()
                    completion?(.success(fileURL))
                } catch {
                    AppLogger.shared.log(.lock, "保存摄像头抓拍失败：\(error.localizedDescription)")
                    completion?(.failure(error))
                }
            case .failure(let error):
                AppLogger.shared.log(.lock, "摄像头抓拍失败：\(error.localizedDescription)")
                completion?(.failure(error))
            }
        }
    }

    private func pruneOldIntruderSnapshots(in dir: URL, maxKeep: Int) {
        guard let items = try? FileManager.default.contentsOfDirectory(
            at: dir,
            includingPropertiesForKeys: [.creationDateKey],
            options: [.skipsHiddenFiles]
        ) else { return }
        let jpgs = items
            .filter { $0.pathExtension.lowercased() == "jpg" }
            .sorted { a, b in
                let da = (try? a.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? .distantPast
                let db = (try? b.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? .distantPast
                return da > db
            }
        if jpgs.count > maxKeep {
            for old in jpgs.dropFirst(maxKeep) {
                try? FileManager.default.removeItem(at: old)
            }
        }
    }

    private func sendIntruderPhotoToChannels(jpegData: Data, fileName: String) {
        guard isEventNotificationsEnabled() else { return }
        if notificationQuietHours().isSilenced(event: "intruded", at: Date()) {
            AppLogger.shared.log(.system, "入侵抓拍照片推送已被免打扰时段静音", dedupWindow: 15)
            return
        }
        let channels = eventNotificationChannels().filter { $0.enabled && $0.triggers.contains(.intruded) }
        guard !channels.isEmpty else { return }
        let host = Host.current().localizedName ?? ProcessInfo.processInfo.hostName
        let caption = "BLEUnlock · \(t("ui_notif_ev_intruded"))\nMac: \(host)\nPhoto: \(fileName)"
        for channel in channels {
            _ = EventNotificationClient.sendPhotoIfSupported(
                channel: channel,
                caption: caption,
                jpegData: jpegData
            ) { [weak self] result in
                guard let self = self else { return }
                let now = Date()
                switch result {
                case .success(let code):
                    let proto = channel.provider == .email ? "SMTP" : "HTTP"
                    AppLogger.shared.log(.system, "入侵抓拍照片已推送至「\(channel.name)」（\(proto) \(code)）")
                    self.insertNotificationDeliveryRecord(NotificationDeliveryRecord(
                        channelId: channel.id,
                        channelName: channel.effectiveDisplayName,
                        provider: channel.provider,
                        event: "intruded",
                        title: "BLEUnlock · \(t("ui_notif_ev_intruded")) (Photo)",
                        body: caption,
                        date: now,
                        succeeded: true,
                        statusMessage: "\(proto) \(code)"
                    ))
                case .failure(let err):
                    AppLogger.shared.log(.system, "入侵抓拍照片推送失败「\(channel.name)」：\(err.localizedDescription)")
                    self.insertNotificationDeliveryRecord(NotificationDeliveryRecord(
                        channelId: channel.id,
                        channelName: channel.effectiveDisplayName,
                        provider: channel.provider,
                        event: "intruded",
                        title: "BLEUnlock · \(t("ui_notif_ev_intruded")) (Photo)",
                        body: caption,
                        date: now,
                        succeeded: false,
                        statusMessage: err.localizedDescription
                    ))
                }
            }
        }
    }

    func startPowerSourceMonitoringIfNeeded() {
        if lastKnownACPowerState == nil {
            lastKnownACPowerState = PowerSourceMonitor.isOnACPower()
        }
        guard powerSourceMonitor == nil else { return }
        let monitor = PowerSourceMonitor { [weak self] isOnAC in
            self?.handlePowerSourceChanged(isOnAC: isOnAC)
        }
        monitor.start()
        powerSourceMonitor = monitor
    }

    func handlePowerSourceChanged(isOnAC: Bool) {
        let previous = lastKnownACPowerState
        lastKnownACPowerState = isOnAC
        if previous != nil && previous != isOnAC {
            if returnBriefs.active != nil && isScreenLocked() {
                recordBriefEvent(isOnAC ? .pluggedIn : .unplugged)
            }
            evaluateActiveWiFiProfile(showToast: true)
            notifyModernUI()
        }
        guard previous == true && !isOnAC else { return }
        guard isPowerUnplugAlertEnabled() else { return }
        let locked = isScreenLocked()
        let deviceNearby = ble.presence || ble.hasStableUnlockEvidence()
        guard locked && !deviceNearby else {
            AppLogger.shared.log(.system, "检测到电源断开（锁屏=\(locked)，设备附近=\(deviceNearby)），无需告警")
            return
        }
        let host = Host.current().localizedName ?? ProcessInfo.processInfo.hostName
        AppLogger.shared.log(.lock, "离座断电告警：锁屏且蓝牙设备不在附近时外部电源被拔出（\(host)）")
        if isAntiTamperPlayAlarmSoundEnabled() {
            playAntiTamperAlarmSound()
        }
        recordActivity(.powerUnplugged, detail: host)
        runScript("power_unplugged")
    }

    // MARK: - External Ecosystem Status Output (status.json)

    func isExternalStatusExportEnabled() -> Bool {
        if prefs.object(forKey: externalStatusExportEnabledKey) == nil {
            return true
        }
        return prefs.bool(forKey: externalStatusExportEnabledKey)
    }

    func setExternalStatusExportEnabled(_ enabled: Bool) {
        prefs.set(enabled, forKey: externalStatusExportEnabledKey)
        if enabled {
            exportExternalStatusIfNeeded(force: true)
        }
        scheduleWebDAVAutoBackupIfNeeded()
        notifyModernUI()
    }

    func externalStatusFileURL() -> URL? {
        appSupportDirectoryURL()?.appendingPathComponent("status.json")
    }

    func openExternalStatusFileInFinder() {
        exportExternalStatusIfNeeded(force: true) { [weak self] url in
            guard let target = url ?? self?.externalStatusFileURL() else { return }
            NSWorkspace.shared.activateFileViewerSelecting([target])
        }
    }

    func buildExternalStatusSnapshot(includeExpensiveChecks: Bool = true) -> ExternalStatusSnapshot {
        let locked = isScreenLocked()
        let state: String
        if locked {
            state = "locked"
        } else if preLockCountdownActive {
            state = "counting_down"
        } else if autoLockPaused {
            state = "paused"
        } else if ble.passiveMode {
            state = "passive"
        } else {
            state = "unlocked"
        }

        let trustedSSID = activeTrustedWiFiSSID()
        var guardReason: String? = nil
        if autoLockPaused {
            guardReason = "paused"
        } else if !autoLockSchedule().isActive(at: Date()) {
            guardReason = "outside_schedule"
        } else if trustedSSID != nil {
            guardReason = "trusted_wifi"
        } else if let audioDev = activeTrustedAudioDeviceName() {
            guardReason = "trusted_audio:\(audioDev)"
        } else if let appRule = activeAppLockGuardRule() {
            guardReason = "app_guard:\(appRule.appName)"
        } else if includeExpensiveChecks {
            if isPreventLockDuringCallEnabled(), let media = activeCallMediaDescription() {
                guardReason = "active_call:\(media)"
            } else if prefs.bool(forKey: preventLockDuringPresentationKey), let assertion = activeDisplaySleepAssertion() {
                guardReason = "presentation:\(assertion.processName)"
            }
        } else if let prev = lastExportedExternalStatus?.lockGuardReason,
                  prev.hasPrefix("active_call:") || prev.hasPrefix("presentation:") {
            guardReason = prev
        }

        var devices: [ExternalDeviceStatus] = []
        var nearestEff: Int? = nil
        for uuid in ble.monitoredUUIDs.sorted(by: { effectiveDisplayTitle(for: $0) < effectiveDisplayTitle(for: $1) }) {
            let dev = ble.devices[uuid]
            let rawCandidate = dev?.rssi
            let raw: Int? = (rawCandidate != nil && rawCandidate != 0) ? rawCandidate : nil
            let offset = deviceRSSIOffset(for: uuid)
            let eff = displayedRSSI(for: uuid)
            if let eff = eff {
                nearestEff = nearestEff.map { max($0, eff) } ?? eff
            }
            let displayName = effectiveDisplayTitle(for: uuid)
            let modelSub = dev?.displayModelSubtitle()
            let lowerHint = "\(displayName) \(modelSub ?? "")".lowercased()
            let kind: String
            if lowerHint.contains("watch") {
                kind = "watch"
            } else if lowerHint.contains("airpods") || lowerHint.contains("beats") || lowerHint.contains("buds") {
                kind = "airpods"
            } else if lowerHint.contains("iphone") || lowerHint.contains("phone") {
                kind = "iphone"
            } else if lowerHint.contains("ipad") {
                kind = "ipad"
            } else if lowerHint.contains("mac") {
                kind = "mac"
            } else {
                kind = "bluetooth"
            }
            devices.append(ExternalDeviceStatus(
                id: uuid.uuidString,
                name: displayName,
                model: modelSub,
                deviceKind: kind,
                rssi: raw,
                effectiveRSSI: eff,
                offset: offset,
                role: deviceRole(for: uuid).rawValue,
                present: ble.monitoredStates[uuid]?.presence ?? false
            ))
        }

        let profileSummaries = wifiProfiles().map { p in
            ExternalWiFiProfileSummary(
                name: p.name,
                ssids: p.ssids,
                displayNames: p.displayNames,
                powerRequirement: p.powerRequirement.rawValue,
                enabled: p.enabled,
                isActive: activeWiFiProfileID == p.id,
                unlockRSSI: p.unlockRSSI,
                lockRSSI: p.lockRSSI,
                lockDelay: p.lockDelay,
                pauseAutoLock: p.pauseAutoLock
            )
        }
        let scriptSummaries = customScripts().map { s in
            ExternalScriptSummary(
                name: s.displayName,
                path: s.path,
                enabled: s.enabled,
                triggers: s.triggers.map(\.rawValue).sorted()
            )
        }
        let channels = eventNotificationChannels()
        let dav = webDAVConfig()

        let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0"
        return ExternalStatusSnapshot(
            schemaVersion: 2,
            updatedAt: Self.iso8601Formatter.string(from: Date()),
            appVersion: version,
            state: state,
            screenLocked: locked,
            autoLockPaused: autoLockPaused,
            pauseRemainingMinutes: remainingPauseMinutes(),
            passiveMode: ble.passiveMode,
            unlockRSSI: ble.unlockRSSI,
            lockRSSI: ble.lockRSSI,
            lockDelay: Int(ble.proximityTimeout),
            signalTimeout: Int(ble.signalTimeout),
            lockOnSignalLoss: ble.lockOnSignalLoss,
            unlockLogic: ble.unlockDeviceLogic == .allClose ? "all" : "any",
            lockLogic: ble.lockDeviceLogic == .allAway ? "all" : "any",
            activeWiFiSSID: currentWiFiSSID(),
            activeWiFiProfile: activeWiFiProfileName,
            trustedWiFiActive: trustedSSID != nil,
            trustedWiFiSSIDs: trustedWiFiSSIDs(),
            lockGuardReason: guardReason,
            nearestEffectiveRSSI: nearestEff,
            monitoredDevices: devices,
            wifiProfiles: profileSummaries,
            customScriptsEnabled: isCustomScriptEnabled(),
            customScripts: scriptSummaries,
            eventNotificationsEnabled: isEventNotificationsEnabled(),
            enabledNotificationChannels: channels.filter(\.enabled).count,
            webdavConfigured: !dav.serverURL.isEmpty,
            webdavLastSyncAt: dav.lastSyncAt.map { Self.iso8601Formatter.string(from: $0) },
            webdavLastSyncSummary: dav.lastSyncSummary,
            appLockGuardCount: appLockGuardRules().filter(\.enabled).count,
            intruderSnapshotEnabled: isIntruderSnapshotEnabled(),
            intruderSnapshotCount: intruderSnapshotCount(),
            powerUnplugAlertEnabled: isPowerUnplugAlertEnabled(),
            unlockMode: currentProximityUnlockMode().rawValue,
            accessibilityTrusted: checkAccessibility(showPrompt: false),
            bluetoothAuthorized: ble.isBluetoothAuthorized,
            keychainSilentAccessOK: !isKeychainSilentAuthorizationNeeded(),
            passwordBreakerTripped: passwordUnlockBreaker.isTripped,
            clamshellClosedWithoutExternalDisplay: SystemContextDetector.isClamshellClosedWithoutExternalDisplay()
        )
    }

    func exportExternalStatusIfNeeded(force: Bool = false, completion: ((URL?) -> Void)? = nil) {
        guard isExternalStatusExportEnabled(), let url = externalStatusFileURL() else {
            completion?(nil)
            return
        }
        let now = ProcessInfo.processInfo.systemUptime
        if !force && (now - lastExternalStatusExportUptime) < 2.0 {
            return
        }
        let shouldRunExpensive = force || (now - lastExpensiveStatusCheckUptime) >= 10.0
        if shouldRunExpensive {
            lastExpensiveStatusCheckUptime = now
        }
        let snapshot = buildExternalStatusSnapshot(includeExpensiveChecks: shouldRunExpensive)
        // Compare everything except updatedAt to avoid unnecessary disk writes when completely idle.
        let comparable = ExternalStatusSnapshot(
            schemaVersion: snapshot.schemaVersion,
            updatedAt: "",
            appVersion: snapshot.appVersion,
            state: snapshot.state,
            screenLocked: snapshot.screenLocked,
            autoLockPaused: snapshot.autoLockPaused,
            pauseRemainingMinutes: snapshot.pauseRemainingMinutes,
            passiveMode: snapshot.passiveMode,
            unlockRSSI: snapshot.unlockRSSI,
            lockRSSI: snapshot.lockRSSI,
            lockDelay: snapshot.lockDelay,
            signalTimeout: snapshot.signalTimeout,
            lockOnSignalLoss: snapshot.lockOnSignalLoss,
            unlockLogic: snapshot.unlockLogic,
            lockLogic: snapshot.lockLogic,
            activeWiFiSSID: snapshot.activeWiFiSSID,
            activeWiFiProfile: snapshot.activeWiFiProfile,
            trustedWiFiActive: snapshot.trustedWiFiActive,
            trustedWiFiSSIDs: snapshot.trustedWiFiSSIDs,
            lockGuardReason: snapshot.lockGuardReason,
            nearestEffectiveRSSI: snapshot.nearestEffectiveRSSI,
            monitoredDevices: snapshot.monitoredDevices,
            wifiProfiles: snapshot.wifiProfiles,
            customScriptsEnabled: snapshot.customScriptsEnabled,
            customScripts: snapshot.customScripts,
            eventNotificationsEnabled: snapshot.eventNotificationsEnabled,
            enabledNotificationChannels: snapshot.enabledNotificationChannels,
            webdavConfigured: snapshot.webdavConfigured,
            webdavLastSyncAt: snapshot.webdavLastSyncAt,
            webdavLastSyncSummary: snapshot.webdavLastSyncSummary,
            appLockGuardCount: snapshot.appLockGuardCount,
            intruderSnapshotEnabled: snapshot.intruderSnapshotEnabled,
            intruderSnapshotCount: snapshot.intruderSnapshotCount,
            powerUnplugAlertEnabled: snapshot.powerUnplugAlertEnabled,
            unlockMode: snapshot.unlockMode,
            accessibilityTrusted: snapshot.accessibilityTrusted,
            bluetoothAuthorized: snapshot.bluetoothAuthorized,
            keychainSilentAccessOK: snapshot.keychainSilentAccessOK,
            passwordBreakerTripped: snapshot.passwordBreakerTripped,
            clamshellClosedWithoutExternalDisplay: snapshot.clamshellClosedWithoutExternalDisplay
        )
        if !force && comparable == lastExportedExternalStatus && (now - lastExternalStatusExportUptime) < 15.0 {
            completion?(url)
            return
        }
        lastExternalStatusExportUptime = now
        lastExportedExternalStatus = comparable
        historyIOQueue.async {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            if let data = try? encoder.encode(snapshot) {
                try? data.write(to: url, options: .atomic)
            }
            if let completion {
                DispatchQueue.main.async { completion(url) }
            }
        }
    }
}
