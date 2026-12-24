import Foundation
import CoreBluetooth
import IOBluetooth
import os.log

enum UnlockDeviceLogic: Int {
    case anyClose = 0
    case allClose = 1
}

enum LockDeviceLogic: Int {
    case allAway = 0
    case anyAway = 1
}

class MonitoredDeviceState {
    /// Mutable so a privacy-rotation remap can move the state to the new UUID.
    var uuid: UUID
    weak var peripheral: CBPeripheral?
    var proximityTimer: Timer?
    var signalTimer: Timer?
    var evidence = ProximityEvidence()
    var lastReadAt = 0.0
    var activeModeTimer: Timer?
    var connectionTimer: Timer?
    var presence = true
    var lastRSSI: Int?
    /// Last calibrated RSSI ever observed; survives signal loss so a `.lost`
    /// lock can be attributed with the device's own final signal value.
    var lastKnownRSSI: Int?
    var lastCloseNotifyAt: TimeInterval = 0

    init(uuid: UUID) {
        self.uuid = uuid
    }

    var active: Bool {
        activeModeTimer != nil
    }

    func invalidateTimers() {
        proximityTimer?.invalidate()
        signalTimer?.invalidate()
        activeModeTimer?.invalidate()
        connectionTimer?.invalidate()
        proximityTimer = nil
        signalTimer = nil
        activeModeTimer = nil
        connectionTimer = nil
    }
}

/// Cached paired device list for IOBluetooth MAC resolution.
/// Refreshed lazily to avoid querying system daemon on every BLE discovery.
var cachedPairedDevices: [(name: String, address: String, hasDeviceClass: Bool)]?
var cachedPairedDevicesTimestamp: TimeInterval = 0
let pairedDevicesCacheTTL: TimeInterval = 30

func refreshPairedDevicesCache() {
    let now = Date().timeIntervalSince1970
    guard now - cachedPairedDevicesTimestamp > pairedDevicesCacheTTL else { return }
    cachedPairedDevicesTimestamp = now
    guard let paired = IOBluetoothDevice.pairedDevices() else {
        cachedPairedDevices = nil
        return
    }
    cachedPairedDevices = paired.compactMap { d in
        guard let dev = d as? IOBluetoothDevice,
              let name = dev.name,
              let addr = dev.addressString else { return nil }
        let hasClass = dev.deviceClassMajor != 0 || dev.deviceClassMinor != 0
        return (name: name, address: addr, hasDeviceClass: hasClass)
    }
}

func resolveAllMACsForDeviceName(_ name: String) -> [String] {
    refreshPairedDevicesCache()
    guard let devices = cachedPairedDevices else { return [] }
    let matches = devices.filter { $0.name.caseInsensitiveCompare(name) == .orderedSame }
    guard !matches.isEmpty else { return [] }
    // Prefer classic Bluetooth entries first, then BLE-only, deduplicated by canonical MAC.
    let ordered = matches.filter(\.hasDeviceClass) + matches.filter { !$0.hasDeviceClass }
    var seen = Set<String>()
    var result: [String] = []
    for item in ordered {
        let norm = canonicalMAC(item.address)
        if seen.insert(norm).inserted {
            result.append(item.address)
        }
    }
    return result
}

func resolveMACForDeviceName(_ name: String) -> String? {
    resolveAllMACsForDeviceName(name).first
}

class BLE: NSObject, CBCentralManagerDelegate, CBPeripheralDelegate {
    let UNLOCK_DISABLED = 1
    let LOCK_DISABLED = -100
    var centralMgr : CBCentralManager!
    var devices : [UUID : Device] = [:]
    weak var delegate: BLEDelegate?
    var scanMode = false
    /// The device menu is open and lists nearby devices.
    var menuScanning = false

    /// A scan is needed while the device menu lists nearby devices, or while a monitored device has no active-mode connection to read RSSI from.
    var needsScan: Bool {
        menuScanning || monitoredStates.values.contains { !$0.active }
    }
    var monitoredUUIDs: Set<UUID> = [] {
        didSet {
            macInheritLog("monitoredUUIDs changed: oldCount=\(oldValue.count) newCount=\(monitoredUUIDs.count) uuids=\(monitoredUUIDs.map(\.uuidString).sorted().joined(separator: ", "))")
        }
    }
    var monitoredStates: [UUID: MonitoredDeviceState] = [:]

    // MARK: GATT info-connect throttle
    // Background probing stays strictly serial (1 connection) for monitored
    // devices only. While the device menu is open (`menuScanning`), up to 4
    // connectable peripherals are probed concurrently so an unresponsive device
    // cannot stall nearby phones behind its timeout.
    struct GATTInfoRecord {
        var backoffUntil: TimeInterval = 0
        var resolved = false
        var attempts = 0
    }
    class ActiveGATTInfoProbe {
        let uuid: UUID
        let isScopedMonitored: Bool
        var watchdogTimer: Timer?
        var nameGraceTimer: Timer?
        var readsPending = 0
        var gotConcreteName = false
        var gotDeviceInfoValue = false
        var gotModelValue = false
        var readError = false

        init(uuid: UUID, isScopedMonitored: Bool) {
            self.uuid = uuid
            self.isScopedMonitored = isScopedMonitored
        }

        func invalidateTimers() {
            watchdogTimer?.invalidate()
            watchdogTimer = nil
            nameGraceTimer?.invalidate()
            nameGraceTimer = nil
        }
    }
    var gattInfoState: [UUID: GATTInfoRecord] = [:]
    var activeGATTInfoProbes: [UUID: ActiveGATTInfoProbe] = [:]
    var gattInfoConnectQueue: [UUID] = []
    let gattInfoConnectTimeout: TimeInterval = 12
    let gattInfoMenuProbeTimeout: TimeInterval = 3.0
    let gattInfoNameGraceInterval: TimeInterval = 0.8
    let gattInfoMenuMaxConcurrent = 4
    let gattInfoBackgroundMaxConcurrent = 1
    let gattInfoConnectQueueMax = 24
    let gattInfoUnknownMaxAttempts = 2

    private var currentGATTInfoConcurrencyLimit: Int {
        menuScanning ? gattInfoMenuMaxConcurrent : gattInfoBackgroundMaxConcurrent
    }

    /// Remap monitored UUID when a physical device's UUID rotates (e.g. privacy rotation).
    /// Transfers monitoredState to the new peripheral and persists the updated set.
    @discardableResult
    func remapMonitoredUUID(from oldUUID: UUID, to newUUID: UUID, peripheral: CBPeripheral?) -> Bool {
        guard isMonitoring(uuid: oldUUID) else { return false }
        // Only remap when the old UUID is no longer visible — if it's still
        // being detected, keep tracking it to prevent flip-flop.
        guard let dev = devices[oldUUID], !dev.isVisible else { return false }
        var updatedUUIDs = monitoredUUIDs
        updatedUUIDs.remove(oldUUID)
        updatedUUIDs.insert(newUUID)
        if let oldState = monitoredStates.removeValue(forKey: oldUUID) {
            // Stop active-mode/connection timers tied to the old peripheral before
            // moving the state over, and clear any pre-existing state at newUUID.
            oldState.activeModeTimer?.invalidate()
            oldState.activeModeTimer = nil
            oldState.connectionTimer?.invalidate()
            oldState.connectionTimer = nil
            if let oldPeripheral = oldState.peripheral, oldPeripheral.identifier != newUUID {
                centralMgr.cancelPeripheralConnection(oldPeripheral)
            }
            if let overwritten = monitoredStates.removeValue(forKey: newUUID) {
                overwritten.invalidateTimers()
            }
            // Keep the state's own uuid in sync with its dictionary key; otherwise
            // callbacks keyed by `state.uuid` (RSSI history, offsets, roles, logs)
            // keep targeting the stale UUID after rotation.
            oldState.uuid = newUUID
            if let p = peripheral {
                oldState.peripheral = p
            }
            monitoredStates[newUUID] = oldState
        }
        monitoredUUIDs = updatedUUIDs
        UserDefaults.standard.set(monitoredUUIDs.map { $0.uuidString }, forKey: "devices")
        macInheritLog(" remapMonitoredUUID: \(oldUUID) -> \(newUUID)")
        bleDebugLog("Remapped monitoring from \(oldUUID) to \(newUUID)")
        return true
    }


    var presence = false
    var shouldLock = false
    var unlockDeviceLogic: UnlockDeviceLogic = .anyClose
    var lockDeviceLogic: LockDeviceLogic = .allAway
    var lockRSSI = -80
    var unlockRSSI = -60
    var proximityTimeout = 5.0
    var signalTimeout = 60.0
    var lockOnSignalLoss = true
    var powerWarn = true
    var passiveMode = false
    var effectiveSampleGap: TimeInterval {
        passiveMode ? ProximityEvidence.passiveMaximumSampleGap : ProximityEvidence.maximumSampleGap
    }
    var thresholdRSSI = -70
    /// Optional per-device RSSI calibration offset provider (in dBm, e.g. +10 for AirPods).
    var rssiOffsetProvider: ((UUID) -> Int)?
    /// Optional per-device proximity role provider (both / unlockOnly / lockOnly).
    var deviceRoleProvider: ((UUID) -> DeviceRole)?
    /// Optional lookup returning whether a canonical MAC is already known to belong
    /// to another device outside `devices` (e.g., persisted `deviceMACs` or `recentDevices`).
    var externalMACConflictChecker: ((String, Device) -> Bool)?
    /// Device, calibrated input, filtered output and original sample timestamp.
    var onCalibratedRSSI: ((UUID, Int, Int, TimeInterval) -> Void)?
    var lastAuthorizationRefreshAt = 0.0
    let minimumAuthorizationRefreshInterval = 2.0
    var monitoringSuspended = false

    var isBluetoothAuthorized: Bool {
        switch CBManager.authorization {
        case .allowedAlways:
            return true
        case .denied, .restricted:
            return false
        case .notDetermined:
            return centralMgr.state == .poweredOn || centralMgr.state == .poweredOff
        @unknown default:
            return centralMgr.state != .unauthorized
        }
    }

    var needsPermissionRecovery: Bool {
        guard scanMode || !monitoredUUIDs.isEmpty else { return false }
        switch centralMgr.state {
        case .unauthorized, .unknown, .resetting:
            return true
        default:
            return false
        }
    }

    func recoverAfterPermissionChangeIfNeeded() {
        guard !monitoringSuspended else { return }
        if centralMgr.state == .poweredOn {
            scanForPeripherals()
            return
        }
        guard needsPermissionRecovery else { return }
        let now = Date().timeIntervalSince1970
        guard now - lastAuthorizationRefreshAt >= minimumAuthorizationRefreshInterval else { return }
        lastAuthorizationRefreshAt = now
        bleDebugLog("Refreshing Bluetooth authorization state")
        centralMgr.stopScan()
        centralMgr.delegate = nil
        centralMgr = CBCentralManager(delegate: self, queue: nil)
    }

    func scanForPeripherals() {
        guard !monitoringSuspended else { return }
        guard needsScan else { return }
        guard !centralMgr.isScanning else { return }
        guard centralMgr.state == .poweredOn else { return }
        centralMgr.scanForPeripherals(withServices: nil, options: [CBCentralManagerScanOptionAllowDuplicatesKey: true])
        //print("Start scanning")
    }

    func startScanning() {
        menuScanning = true
        scanMode = true
        scanForPeripherals()
        // Allow visible monitored or Apple devices that still lack a hardware model
        // to re-probe when the user explicitly opens the device menu.
        for (uuid, device) in devices where device.isVisible && device.normalizedName(device.model) == nil {
            if isMonitoring(uuid: uuid) || device.isAppleDevice {
                if var rec = gattInfoState[uuid], !rec.resolved {
                    rec.backoffUntil = 0
                    rec.attempts = 0
                    gattInfoState[uuid] = rec
                }
            }
        }
        // Immediately probe already-visible connectable devices (strongest first)
        // that were discovered while the menu was closed.
        let candidates = devices.values
            .filter { $0.isVisible && $0.peripheral != nil }
            .sorted { $0.rssi > $1.rssi }
        for device in candidates {
            if let peripheral = device.peripheral {
                tryGATTConnectForInfo(peripheral)
            }
        }
    }

    func retryMissingDeviceInfoProbes() {
        for (uuid, device) in devices where device.normalizedName(device.model) == nil {
            gattInfoState.removeValue(forKey: uuid)
            if device.isVisible, let peripheral = device.peripheral {
                tryGATTConnectForInfo(peripheral)
            }
        }
        scanForPeripherals()
    }

    func stopScanning() {
        menuScanning = false
        // Immediately cancel any unmonitored menu-only GATT probes so closing
        // the device menu leaves zero background GATT traffic.
        cancelUnmonitoredGATTInfoProbes()
        // Keep scanMode true when devices are monitored so UUID rotations
        // are still detected during background/locked-screen operation.
        if !monitoredUUIDs.isEmpty {
            if !needsScan { centralMgr.stopScan() }
            return
        }
        scanMode = false
        resetGATTInfoConnectState()
        if !needsScan {
            centralMgr.stopScan()
        }
    }

    func setPassiveMode(_ mode: Bool) {
        passiveMode = mode
        if passiveMode {
            for state in monitoredStates.values {
                state.activeModeTimer?.invalidate()
                state.activeModeTimer = nil
                state.connectionTimer?.invalidate()
                state.connectionTimer = nil
                if let p = state.peripheral {
                    centralMgr.cancelPeripheralConnection(p)
                }
            }
        }
        scanForPeripherals()
    }

    func suspendMonitoringForSystemSleep() {
        guard !monitoringSuspended else { return }
        monitoringSuspended = true
        resetGATTInfoConnectState()
        centralMgr.stopScan()

        for state in monitoredStates.values {
            state.invalidateTimers()
            state.lastRSSI = nil
            state.lastReadAt = 0
            state.evidence = ProximityEvidence()
            state.presence = false
            if let peripheral = state.peripheral, peripheral.state != .disconnected {
                centralMgr.cancelPeripheralConnection(peripheral)
            }
        }

        for device in devices.values {
            device.scanTimer?.invalidate()
            device.scanTimer = nil
            device.isVisible = false
            if !isMonitoring(uuid: device.uuid),
               let peripheral = device.peripheral,
               peripheral.state != .disconnected {
                centralMgr.cancelPeripheralConnection(peripheral)
            }
        }

        presence = false
        shouldLock = false
        updateAggregateRSSI()
    }

    func resumeMonitoringAfterSystemWake() {
        guard monitoringSuspended else { return }
        monitoringSuspended = false
        // Give never-reseen devices a start time and re-arm signal loss timers
        // so devices that stay absent after wake can still trigger `.lost`.
        let now = ProcessInfo.processInfo.systemUptime
        for state in monitoredStates.values {
            if state.evidence.lastSampleAt == nil {
                state.evidence = ProximityEvidence(startedAt: now)
            }
            resetSignalTimer(for: state)
        }
        guard scanMode || !monitoredUUIDs.isEmpty else { return }
        scanForPeripherals()
    }

    func isMonitoring(uuid: UUID) -> Bool {
        monitoredUUIDs.contains(uuid)
    }

    func stopMonitoring(_ state: MonitoredDeviceState) {
        state.invalidateTimers()
        if let p = state.peripheral {
            centralMgr.cancelPeripheralConnection(p)
        }
    }

    func startMonitor(uuid: UUID) {
        startMonitor(uuids: Set([uuid]))
    }

    func startMonitor(uuids: Set<UUID>) {
        let removed = monitoredUUIDs.subtracting(uuids)
        for uuid in removed {
            if let state = monitoredStates.removeValue(forKey: uuid) {
                stopMonitoring(state)
            }
        }

        monitoredUUIDs = uuids
        for uuid in uuids {
            let state = monitoredStates[uuid] ?? MonitoredDeviceState(uuid: uuid)
            state.presence = true
            state.evidence = ProximityEvidence(startedAt: ProcessInfo.processInfo.systemUptime)
            state.proximityTimer?.invalidate()
            state.proximityTimer = nil

            if let device = devices[uuid] {
                state.peripheral = device.peripheral ?? state.peripheral
                state.lastRSSI = nil
            } else {
                state.lastRSSI = nil
            }

            monitoredStates[uuid] = state
            resetSignalTimer(for: state)
        }

        presence = uuids.contains { role(for: $0).allowsUnlock }
        shouldLock = false
        updateAggregateRSSI()
        if !uuids.isEmpty {
            scanMode = true
            scanForPeripherals()
        } else if !menuScanning {
            scanMode = false
            resetGATTInfoConnectState()
            if centralMgr.state == .poweredOn {
                centralMgr.stopScan()
            }
        }
    }

    func setUnlockDeviceLogic(_ logic: UnlockDeviceLogic) {
        unlockDeviceLogic = logic
        updateAggregatePresence(reason: "logic")
    }

    func setLockDeviceLogic(_ logic: LockDeviceLogic) {
        lockDeviceLogic = logic
        updateAggregatePresence(reason: "logic")
    }

    func role(for uuid: UUID) -> DeviceRole {
        deviceRoleProvider?(uuid) ?? .both
    }

    func updateAggregatePresence(reason: String, device: UUID? = nil, deviceRSSI: Int? = nil, notify: Bool = true) {
        let states = monitoredUUIDs.compactMap { monitoredStates[$0] }
        let unlockStates = states.filter { role(for: $0.uuid).allowsUnlock }
        let lockStates = states.filter { role(for: $0.uuid).allowsLock }
        let newPresence: Bool
        let newShouldLock: Bool
        if unlockStates.isEmpty {
            newPresence = false
        } else {
            switch unlockDeviceLogic {
            case .anyClose:
                newPresence = unlockStates.contains(where: { $0.presence })
            case .allClose:
                newPresence = unlockStates.allSatisfy { $0.presence }
            }
        }
        if lockStates.isEmpty {
            newShouldLock = false
        } else {
            switch lockDeviceLogic {
            case .allAway:
                newShouldLock = lockStates.allSatisfy { !$0.presence }
            case .anyAway:
                newShouldLock = lockStates.contains(where: { !$0.presence })
            }
        }
        guard newPresence != presence || newShouldLock != shouldLock else { return }
        presence = newPresence
        shouldLock = newShouldLock
        if notify {
            delegate?.updatePresence(shouldUnlock: newPresence, shouldLock: newShouldLock, reason: reason, device: device, deviceRSSI: deviceRSSI)
        }
    }

    func updateAggregateRSSI() {
        let visibleStates = monitoredStates.values.filter { $0.lastRSSI != nil }
        let bestRSSI = visibleStates.compactMap(\.lastRSSI).max()
        let active = visibleStates.contains(where: { $0.active })
        delegate?.updateRSSI(rssi: bestRSSI, active: active)
    }

    func hasStableUnlockEvidence() -> Bool {
        let now = ProcessInfo.processInfo.systemUptime
        let gap = effectiveSampleGap
        let states = monitoredUUIDs.compactMap { monitoredStates[$0] }.filter { role(for: $0.uuid).allowsUnlock }
        guard !states.isEmpty else { return false }
        switch unlockDeviceLogic {
        case .anyClose: return states.contains { $0.evidence.isStablyClose(now: now, maxSampleGap: gap) }
        case .allClose: return states.allSatisfy { $0.evidence.isStablyClose(now: now, maxSampleGap: gap) }
        }
    }

    /// Returns true if any monitored device is currently present, stably close,
    /// or freshly observed at or above the lock threshold (desk/hysteresis zone).
    /// Prevents false intruder alerts when the owner manually unlocks at their desk
    /// before RSSI crosses the stricter `unlockRSSI`.
    func hasNearbyMonitoredDevice(maxSampleAge: TimeInterval = 15.0) -> Bool {
        if presence || hasStableUnlockEvidence() {
            return true
        }
        let now = ProcessInfo.processInfo.systemUptime
        let effectiveLock = lockRSSI == LOCK_DISABLED ? unlockRSSI : lockRSSI
        return monitoredUUIDs.compactMap { monitoredStates[$0] }.contains { state in
            state.presence || state.evidence.isNearby(now: now, lockRSSI: effectiveLock, maxSampleAge: maxSampleAge)
        }
    }

    func hasFreshWeakEvidence() -> Bool {
        let now = ProcessInfo.processInfo.systemUptime
        let gap = effectiveSampleGap
        return monitoredUUIDs.compactMap { monitoredStates[$0] }
            .filter { role(for: $0.uuid).allowsLock }
            .contains {
                $0.evidence.isWeak(now: now, delay: 0, maxSampleGap: gap)
            }
    }

    /// A lock-eligible device that is already away (presence=false) but sits in
    /// the gap between "no longer fresh" and "signal timeout": neither `.away`
    /// nor `.lost` yet. Lock polling must survive this gap, otherwise an
    /// all-away decision that becomes true only when the device times out is
    /// never re-evaluated (no new sample, presence already false => no event).
    func hasPendingSignalLoss() -> Bool {
        guard lockOnSignalLoss else { return false }
        let now = ProcessInfo.processInfo.systemUptime
        let gap = effectiveSampleGap
        return monitoredUUIDs.compactMap { monitoredStates[$0] }
            .filter { role(for: $0.uuid).allowsLock && !$0.presence }
            .contains {
                $0.evidence.lockReason(now: now, awayDelay: proximityTimeout,
                                       signalTimeout: signalTimeout, maxSampleGap: gap) == nil
                    && $0.evidence.isAwaitingSignalLoss(now: now, signalTimeout: signalTimeout)
            }
    }

    struct AutomaticLockTrigger {
        let reason: ProximityLockReason
        let device: UUID?
        let rssi: Int?
    }

    func automaticLockTrigger(idleSeconds: TimeInterval, protectWhileActive: Bool) -> AutomaticLockTrigger? {
        let lockStates = monitoredUUIDs
            .filter { role(for: $0).allowsLock }
            .compactMap { monitoredStates[$0] }
        guard !lockStates.isEmpty else { return nil }
        guard let decision = AutomaticLockSafety.decision(
            evidence: lockStates.map(\.evidence),
            requireAllAway: lockDeviceLogic == .allAway,
            now: ProcessInfo.processInfo.systemUptime, idleSeconds: idleSeconds,
            awayDelay: proximityTimeout, signalTimeout: signalTimeout,
            lockOnSignalLoss: lockOnSignalLoss, protectWhileActive: protectWhileActive,
            maxSampleGap: effectiveSampleGap) else {
            return nil
        }
        let culprit = lockStates[decision.triggeringIndex]
        return AutomaticLockTrigger(
            reason: decision.reason,
            device: culprit.uuid,
            rssi: culprit.evidence.filteredRSSI ?? culprit.lastRSSI ?? culprit.lastKnownRSSI
        )
    }

    func automaticLockReason(idleSeconds: TimeInterval, protectWhileActive: Bool) -> ProximityLockReason? {
        automaticLockTrigger(idleSeconds: idleSeconds, protectWhileActive: protectWhileActive)?.reason
    }

    func resetSignalTimer(for state: MonitoredDeviceState) {
        state.signalTimer?.invalidate()
        state.signalTimer = Timer.scheduledTimer(withTimeInterval: signalTimeout, repeats: false, block: { [weak self, weak state] _ in
            guard let self = self, let state = state else { return }
            bleDebugLog("Device \(state.uuid) is lost")
            let lastRSSI = state.lastRSSI
            state.lastRSSI = nil
            state.activeModeTimer?.invalidate()
            state.activeModeTimer = nil
            state.connectionTimer?.invalidate()
            state.connectionTimer = nil
            state.proximityTimer?.invalidate()
            state.proximityTimer = nil
            state.evidence.expireSignal()
            self.updateAggregateRSSI()
            let hadPresence = state.presence
            let wasShouldLock = self.shouldLock
            state.presence = false
            self.updateAggregatePresence(reason: "lost", device: state.uuid, deviceRSSI: lastRSSI)
            if !hadPresence && wasShouldLock && self.shouldLock {
                // Device was already away; its timeout may be the last missing
                // piece of an all-away decision. Re-arm automatic lock checks.
                self.delegate?.updatePresence(shouldUnlock: self.presence, shouldLock: true,
                                              reason: "lost", device: state.uuid, deviceRSSI: lastRSSI)
            }
        })
        if let timer = state.signalTimer {
            RunLoop.main.add(timer, forMode: .common)
        }
    }

    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        switch central.state {
        case .poweredOn:
            bleDebugLog("Bluetooth powered on")
            lastAuthorizationRefreshAt = 0
            if !monitoringSuspended {
                let now = ProcessInfo.processInfo.systemUptime
                for state in monitoredStates.values {
                    if state.evidence.lastSampleAt == nil {
                        state.evidence = ProximityEvidence(startedAt: now)
                    }
                    if state.signalTimer == nil {
                        resetSignalTimer(for: state)
                    }
                }
                scanForPeripherals()
            }
            powerWarn = false
        case .poweredOff:
            bleDebugLog("Bluetooth powered off")
            lastAuthorizationRefreshAt = 0
            resetGATTInfoConnectState()
            for state in monitoredStates.values {
                state.invalidateTimers()
                state.lastRSSI = nil
                state.evidence = ProximityEvidence()
                state.presence = false
            }
            presence = false
            shouldLock = false
            updateAggregateRSSI()
            if powerWarn {
                powerWarn = false
                delegate?.bluetoothPowerWarn()
            }
        case .resetting:
            bleDebugLog("Bluetooth resetting")
            resetGATTInfoConnectState()
            for state in monitoredStates.values {
                state.activeModeTimer?.invalidate()
                state.activeModeTimer = nil
                state.connectionTimer?.invalidate()
                state.connectionTimer = nil
                state.peripheral = nil
            }
            for device in devices.values {
                device.peripheral = nil
            }
        default:
            break
        }
    }
    
    func calibratedRSSI(_ rawRSSI: Int, for uuid: UUID) -> Int {
        guard rawRSSI < 0 && rawRSSI > -127 else { return rawRSSI }
        let offset = rssiOffsetProvider?(uuid) ?? 0
        guard offset != 0 else { return rawRSSI }
        return max(-126, min(-1, rawRSSI + offset))
    }

    func updateMonitoredState(_ state: MonitoredDeviceState, rssi: Int) {
        let now = ProcessInfo.processInfo.systemUptime
        let gap = effectiveSampleGap
        let wasStablyClose = state.evidence.isStablyClose(now: now, maxSampleGap: gap)
        let effectiveRSSI = calibratedRSSI(rssi, for: state.uuid)
        guard state.evidence.observe(rssi: effectiveRSSI, now: now,
                                     unlockRSSI: unlockRSSI == UNLOCK_DISABLED ? lockRSSI : unlockRSSI,
                                     lockRSSI: lockRSSI == LOCK_DISABLED ? unlockRSSI : lockRSSI,
                                     maxSampleGap: gap),
              let estimatedRSSI = state.evidence.filteredRSSI else { return }
        state.lastRSSI = estimatedRSSI
        state.lastKnownRSSI = estimatedRSSI
        onCalibratedRSSI?(state.uuid, effectiveRSSI, estimatedRSSI, now)
        updateAggregateRSSI()

        if state.evidence.isStablyClose(now: now, maxSampleGap: gap) {
            if !state.presence {
                bleDebugLog("Device \(state.uuid) is stably close")
                state.presence = true
                state.lastCloseNotifyAt = now
                updateAggregatePresence(reason: "close", device: state.uuid, deviceRSSI: estimatedRSSI)
            } else if !wasStablyClose || (presence && now - state.lastCloseNotifyAt >= 3.0) {
                // Fresh close evidence can arrive after display wake, a short dropout,
                // or while the screen is still locked awaiting a follow-up unlock attempt.
                state.lastCloseNotifyAt = now
                delegate?.updatePresence(shouldUnlock: presence, shouldLock: shouldLock, reason: "close", device: state.uuid, deviceRSSI: estimatedRSSI)
            }
        }

        if estimatedRSSI >= (lockRSSI == LOCK_DISABLED ? unlockRSSI : lockRSSI) {
            if let timer = state.proximityTimer {
                timer.invalidate()
                bleDebugLog("Proximity timer canceled for \(state.uuid)")
                state.proximityTimer = nil
            }
        } else if state.presence && state.proximityTimer == nil {
            state.proximityTimer = Timer.scheduledTimer(withTimeInterval: proximityTimeout, repeats: false, block: { [weak self, weak state] _ in
                guard let self = self, let state = state else { return }
                state.proximityTimer = nil
                // A weak sample followed by silence does not prove continued distance.
                guard state.evidence.isWeak(now: ProcessInfo.processInfo.systemUptime,
                                            delay: self.proximityTimeout,
                                            maxSampleGap: self.effectiveSampleGap) else { return }
                bleDebugLog("Device \(state.uuid) is away")
                let lastRSSI = state.lastRSSI
                state.presence = false
                self.updateAggregatePresence(reason: "away", device: state.uuid, deviceRSSI: lastRSSI)
            })
            if let timer = state.proximityTimer {
                RunLoop.main.add(timer, forMode: .common)
            }
            bleDebugLog("Proximity timer started for \(state.uuid)")
        } else if !state.presence && shouldLock {
            // Re-arm automatic lock checks if shouldLock is already true and fresh weak evidence
            // arrives after a previous timer stopped during a temporary advertising gap.
            delegate?.updatePresence(shouldUnlock: presence, shouldLock: shouldLock, reason: "away", device: state.uuid, deviceRSSI: estimatedRSSI)
        }
        resetSignalTimer(for: state)
    }

    /// Preserve real loss deadlines. A configuration edit is not evidence that
    /// a device has just advertised, entered or left.
    func invalidateTuningEvidence() {
        for state in monitoredStates.values {
            state.proximityTimer?.invalidate()
            state.proximityTimer = nil
            state.evidence.expireSignal()
        }
    }

    /// Re-evaluates proximity timers immediately after the user changes lock/unlock RSSI or delay.
    func recheckProximityAfterThresholdChange() {
        let now = ProcessInfo.processInfo.systemUptime
        let gap = effectiveSampleGap
        let effectiveLock = lockRSSI == LOCK_DISABLED ? unlockRSSI : lockRSSI
        let effectiveUnlock = unlockRSSI == UNLOCK_DISABLED ? lockRSSI : unlockRSSI
        for state in monitoredStates.values {
            guard let rssi = state.lastRSSI else { continue }
            // Only re-evaluate using the original observation timestamp if the sample
            // is still fresh; never fabricate a new timestamp for stale readings.
            if let lastAt = state.evidence.lastSampleAt, now - lastAt <= gap {
                _ = state.evidence.observe(rssi: rssi, now: lastAt, unlockRSSI: effectiveUnlock, lockRSSI: effectiveLock, maxSampleGap: gap)
            }
            if rssi >= effectiveLock {
                state.proximityTimer?.invalidate()
                state.proximityTimer = nil
            } else if state.presence && state.proximityTimer == nil {
                state.proximityTimer = Timer.scheduledTimer(withTimeInterval: proximityTimeout, repeats: false, block: { [weak self, weak state] _ in
                    guard let self = self, let state = state else { return }
                    state.proximityTimer = nil
                    guard state.evidence.isWeak(now: ProcessInfo.processInfo.systemUptime,
                                                delay: self.proximityTimeout,
                                                maxSampleGap: self.effectiveSampleGap) else { return }
                    let lastRSSI = state.lastRSSI
                    state.presence = false
                    self.updateAggregatePresence(reason: "away", device: state.uuid, deviceRSSI: lastRSSI)
                })
                if let timer = state.proximityTimer {
                    RunLoop.main.add(timer, forMode: .common)
                }
            }
        }
        let wasShouldLock = shouldLock
        let wasPresence = presence
        updateAggregatePresence(reason: "threshold", notify: true)
        if shouldLock && shouldLock == wasShouldLock && presence == wasPresence {
            delegate?.updatePresence(shouldUnlock: presence, shouldLock: shouldLock, reason: "threshold", device: nil, deviceRSSI: nil)
        }
    }

    func monitoredState(for peripheral: CBPeripheral) -> MonitoredDeviceState? {
        monitoredStates[peripheral.identifier]
    }
    /// Check if GATT connection for device-info is warranted:
    /// 1. Monitored device or rotation-matching device (always allowed, including background).
    /// 2. Connectable unmonitored device currently visible in the open device menu
    ///    that lacks a concrete name (or only shows a generic Apple name like "iPhone").
    func shouldGATTConnectForInfo(_ device: Device) -> Bool {
        if let record = gattInfoState[device.uuid] {
            if record.resolved { return false }
            if record.backoffUntil > Date().timeIntervalSince1970 { return false }
        }
        if gattInfoScopeMatch(device) {
            return device.normalizedName(device.model) == nil
                || (device.normalizedName(device.manufacture) == nil && !device.isAppleDevice)
        }
        guard menuScanning, !monitoringSuspended, centralMgr.state == .poweredOn else { return false }
        guard device.isVisible else { return false }
        // Never waste a GATT slot on non-connectable beacons.
        guard device.isConnectable != false else { return false }
        guard device.needsActiveNameProbe() else { return false }
        let attempts = gattInfoState[device.uuid]?.attempts ?? 0
        return attempts < gattInfoUnknownMaxAttempts
    }

    private func shouldDisconnectAfterGATTInfoProbe(_ uuid: UUID) -> Bool {
        !isMonitoring(uuid: uuid) || passiveMode
    }

    private func requiresModelForGATTInfoSuccess(_ device: Device?, probe: ActiveGATTInfoProbe) -> Bool {
        guard let device else { return false }
        return device.isAppleDevice || probe.isScopedMonitored
    }

    private func isGATTInfoProbeSatisfied(_ probe: ActiveGATTInfoProbe, device: Device?) -> Bool {
        if requiresModelForGATTInfoSuccess(device, probe: probe) {
            if probe.gotModelValue || device?.normalizedName(device?.model) != nil {
                return true
            }
            // Non-Apple monitored devices may expose only ManufacturerName without ModelName.
            if let device, !device.isAppleDevice, probe.gotDeviceInfoValue {
                return true
            }
            return false
        }
        return probe.gotDeviceInfoValue || probe.gotConcreteName
    }

    /// Scope filter: monitored itself, or real identifying name/MAC matches a monitored device.
    private func gattInfoScopeMatch(_ device: Device) -> Bool {
        if isMonitoring(uuid: device.uuid) { return true }
        if let name = device.resolvedIdentifyingName(), !name.isEmpty,
           devices.contains(where: { isMonitoring(uuid: $0.key) && $0.value.resolvedIdentifyingName() == name }) {
            return true
        }
        if let mac = device.macAddr {
            let norm = canonicalMAC(mac)
            if devices.contains(where: { isMonitoring(uuid: $0.key) && $0.value.macAddr.map(canonicalMAC) == norm }) {
                return true
            }
        }
        return false
    }

    /// Throttled GATT connect for device-info: concurrent pool while menu is open,
    /// serial in background; released by lifecycle events with a watchdog backstop.
    func tryGATTConnectForInfo(_ peripheral: CBPeripheral) {
        guard let device = devices[peripheral.identifier] else { return }
        guard shouldGATTConnectForInfo(device) else { return }
        // Already connected/connecting: info discovery piggybacks on that
        // connection (didConnect -> discoverServices), no extra connect needed.
        guard peripheral.state == .disconnected else { return }
        guard activeGATTInfoProbes[peripheral.identifier] == nil,
              !gattInfoConnectQueue.contains(peripheral.identifier) else { return }
        if gattInfoConnectQueue.count >= gattInfoConnectQueueMax {
            // Replace the weakest queued unmonitored entry if this device is closer.
            if let weakestIdx = gattInfoConnectQueue.indices
                .filter({ idx in
                    guard let queued = devices[gattInfoConnectQueue[idx]] else { return true }
                    return !gattInfoScopeMatch(queued)
                })
                .min(by: { (devices[gattInfoConnectQueue[$0]]?.rssi ?? -127) < (devices[gattInfoConnectQueue[$1]]?.rssi ?? -127) }) {
                let weakestRSSI = devices[gattInfoConnectQueue[weakestIdx]]?.rssi ?? -127
                if gattInfoScopeMatch(device) || device.rssi > weakestRSSI {
                    gattInfoConnectQueue.remove(at: weakestIdx)
                } else {
                    return
                }
            } else {
                return
            }
        }
        gattInfoConnectQueue.append(peripheral.identifier)
        popNextGATTInfoConnect()
    }

    private func startGATTInfoConnect(_ peripheral: CBPeripheral) {
        guard !monitoringSuspended, centralMgr.state == .poweredOn else {
            gattInfoConnectQueue.removeAll { $0 == peripheral.identifier }
            return
        }
        let isScopedMonitored = devices[peripheral.identifier].map(gattInfoScopeMatch) ?? false
        let probe = ActiveGATTInfoProbe(uuid: peripheral.identifier, isScopedMonitored: isScopedMonitored)
        activeGATTInfoProbes[peripheral.identifier] = probe

        var record = gattInfoState[peripheral.identifier] ?? GATTInfoRecord()
        record.attempts += 1
        gattInfoState[peripheral.identifier] = record

        let timeout = isScopedMonitored ? gattInfoConnectTimeout : gattInfoMenuProbeTimeout
        centralMgr.connect(peripheral, options: nil)

        probe.watchdogTimer = Timer.scheduledTimer(withTimeInterval: timeout, repeats: false, block: { [weak self] _ in
            guard let self = self else { return }
            guard self.activeGATTInfoProbes[peripheral.identifier] != nil else { return }
            self.finishGATTInfoConnect(peripheral, outcome: .timeout)
            if self.shouldDisconnectAfterGATTInfoProbe(peripheral.identifier) {
                self.centralMgr.cancelPeripheralConnection(peripheral)
            }
        })
        if let timer = probe.watchdogTimer {
            RunLoop.main.add(timer, forMode: .common)
        }
    }

    private func popNextGATTInfoConnect() {
        while activeGATTInfoProbes.count < currentGATTInfoConcurrencyLimit && !gattInfoConnectQueue.isEmpty {
            // Prioritize monitored/scope-matched devices, then strongest RSSI.
            let bestIndex = gattInfoConnectQueue.indices.max { a, b in
                let devA = devices[gattInfoConnectQueue[a]]
                let devB = devices[gattInfoConnectQueue[b]]
                let monA = devA.map(gattInfoScopeMatch) ?? false
                let monB = devB.map(gattInfoScopeMatch) ?? false
                if monA != monB { return !monA && monB }
                return (devA?.rssi ?? -127) < (devB?.rssi ?? -127)
            } ?? 0
            let uuid = gattInfoConnectQueue.remove(at: bestIndex)
            guard activeGATTInfoProbes[uuid] == nil,
                  let device = devices[uuid], device.isVisible,
                  shouldGATTConnectForInfo(device),
                  let peripheral = device.peripheral, peripheral.state == .disconnected else {
                continue  // stale, already active, resolved, or connected entry - skip
            }
            startGATTInfoConnect(peripheral)
        }
    }

    private enum GATTInfoOutcome {
        case success, noService, readError, failed, disconnected, timeout
    }

    private func finishGATTInfoConnect(_ peripheral: CBPeripheral, outcome: GATTInfoOutcome) {
        guard let probe = activeGATTInfoProbes.removeValue(forKey: peripheral.identifier) else { return }
        probe.invalidateTimers()

        let now = Date().timeIntervalSince1970
        let device = devices[peripheral.identifier]
        let missingModelRetry = (device?.isAppleDevice == true || probe.isScopedMonitored)
            && device?.normalizedName(device?.model) == nil
        var record = gattInfoState[peripheral.identifier] ?? GATTInfoRecord()
        switch outcome {
        case .success:
            record.resolved = true
        case .noService:
            record.backoffUntil = now + (missingModelRetry ? 60 : 900)
        case .readError:
            record.backoffUntil = now + (missingModelRetry ? 45 : 300)
        case .failed, .disconnected, .timeout:
            record.backoffUntil = now + 60
        }
        gattInfoState[peripheral.identifier] = record

        popNextGATTInfoConnect()
    }

    /// Cancel queued or active probes that only existed for menu scanning.
    private func cancelUnmonitoredGATTInfoProbes() {
        gattInfoConnectQueue.removeAll { uuid in
            guard let device = devices[uuid] else { return true }
            return !gattInfoScopeMatch(device)
        }
        let unmonitoredActive = activeGATTInfoProbes.values.filter { !$0.isScopedMonitored }
        for probe in unmonitoredActive {
            activeGATTInfoProbes.removeValue(forKey: probe.uuid)
            probe.invalidateTimers()
            if let peripheral = devices[probe.uuid]?.peripheral, !isMonitoring(uuid: probe.uuid) {
                centralMgr.cancelPeripheralConnection(peripheral)
            }
        }
        popNextGATTInfoConnect()
    }

    /// Clear queue/gate on shutdown paths (system sleep, scan teardown).
    func resetGATTInfoConnectState() {
        gattInfoConnectQueue.removeAll()
        let active = Array(activeGATTInfoProbes.values)
        activeGATTInfoProbes.removeAll()
        for probe in active {
            probe.invalidateTimers()
            if let peripheral = devices[probe.uuid]?.peripheral, shouldDisconnectAfterGATTInfoProbe(probe.uuid) {
                centralMgr.cancelPeripheralConnection(peripheral)
            }
        }
    }

    private func hasConflictingModel(_ a: Device, _ b: Device) -> Bool {
        guard let ma = a.normalizedName(a.model), let mb = b.normalizedName(b.model) else { return false }
        return ma != mb
    }

    /// Resolve a paired MAC by Bluetooth name only when elimination yields a single
    /// unambiguous MAC not already claimed by another visible, conflicting, or
    /// externally tracked device. Prevents two physical iPhones with the same name
    /// (e.g. "Mr.Kong Iphone") from stealing each other's MAC while allowing the
    /// second phone to claim the remaining paired address.
    func resolveUniquePairedMAC(for device: Device, candidates overrideCandidates: [String]? = nil) -> String? {
        let candidates: [String]
        if let overrideCandidates {
            candidates = overrideCandidates
        } else {
            guard let rawName = device.rawBluetoothName else { return nil }
            candidates = resolveAllMACsForDeviceName(rawName)
        }
        guard !candidates.isEmpty else { return nil }
        let available = candidates.filter { candidateMAC in
            let normalized = canonicalMAC(candidateMAC)
            for (otherUUID, other) in devices where otherUUID != device.uuid {
                guard let otherMAC = other.macAddr, canonicalMAC(otherMAC) == normalized else { continue }
                if hasConflictingModel(device, other) || other.isVisible {
                    return false
                }
            }
            if candidates.count > 1, externalMACConflictChecker?(normalized, device) == true {
                return false
            }
            return true
        }
        if candidates.count > 1 {
            return available.count == 1 ? available[0] : nil
        }
        return available.first
    }

    @discardableResult
    private func handlePeripheralNameUpdate(_ peripheral: CBPeripheral, context: String) -> Bool {
        guard let device = devices[peripheral.identifier] else { return false }
        guard let pName = device.normalizedName(peripheral.name) else { return false }
        let previous = device.currentResolvedName()
        device.updateNameIfNeeded(pName)
        if device.macAddr == nil {
            device.macAddr = resolveUniquePairedMAC(for: device)
        }
        let updated = device.currentResolvedName()
        if updated != previous {
            device.logNameResolutionIfNeeded(context: context)
            DispatchQueue.main.async { [weak self] in self?.delegate?.updateDevice(device: device) }
        }
        return !device.isGenericAppleName(pName) && !device.looksLikeTemporaryBroadcastName(pName)
    }


    func connectMonitoredPeripheral(_ state: MonitoredDeviceState) {
        guard let p = state.peripheral else { return }
        guard !monitoringSuspended else { return }
        guard centralMgr.state == .poweredOn else { return }

        if p.state == .connected {
            p.delegate = self
            p.readRSSI()
            return
        }

        guard p.state == .disconnected else { return }
        bleDebugLog("Connecting \(state.uuid)")
        centralMgr.connect(p, options: nil)
        state.connectionTimer?.invalidate()
        state.connectionTimer = Timer.scheduledTimer(withTimeInterval: 60, repeats: false, block: { [weak self, weak state, weak p] _ in
            guard let self = self, let state = state, let p = p else { return }
            if p.state == .connecting {
                bleDebugLog("Connection timeout \(state.uuid)")
                self.centralMgr.cancelPeripheralConnection(p)
            }
        })
        if let timer = state.connectionTimer {
            RunLoop.main.add(timer, forMode: .common)
        }
    }

    func resetScanTimer(device: Device) {
        device.scanTimer?.invalidate()
        device.scanTimer = Timer.scheduledTimer(withTimeInterval: signalTimeout, repeats: false, block: { [weak self, weak device] _ in
            guard let self = self, let device = device else { return }
            device.isVisible = false
            DispatchQueue.main.async { [weak self] in self?.delegate?.removeDevice(device: device) }
            if let p = device.peripheral, !self.isMonitoring(uuid: device.uuid) {
                self.centralMgr.cancelPeripheralConnection(p)
            }
            if !self.isMonitoring(uuid: device.uuid) {
                self.devices.removeValue(forKey: device.uuid)
                self.gattInfoState.removeValue(forKey: device.uuid)
            }
        })
        if let timer = device.scanTimer {
            RunLoop.main.add(timer, forMode: .common)
        }
    }

    //MARK:- CBCentralManagerDelegate start

    func centralManager(_ central: CBCentralManager,
                        didDiscover peripheral: CBPeripheral,
                        advertisementData: [String : Any],
                        rssi RSSI: NSNumber)
    {
        let rssi = RSSI.intValue
        guard (-126..<0).contains(rssi) else { return }
        if let state = monitoredStates[peripheral.identifier], !monitoringSuspended {
            state.peripheral = peripheral
            updateMonitoredState(state, rssi: rssi)
            if !state.active && !passiveMode {
                connectMonitoredPeripheral(state)
            }
        }

        if (scanMode) {
            if let uuids = advertisementData[CBAdvertisementDataServiceUUIDsKey] as? [CBUUID] {
                for uuid in uuids {
                    if uuid == ExposureNotification {
                        //print("Device \(peripheral.identifier) Exposure Notification")
                        return
                    }
                }
            }
            if !isMonitoring(uuid: peripheral.identifier),
               devices[peripheral.identifier] == nil,
               isNonConnectableAppleFindMyAdvertisement(advertisementData, peripheralName: peripheral.name) {
                return
            }
            let dev = devices[peripheral.identifier]
            var device: Device!
            let shouldTrackDiscoveredDevice = rssi >= thresholdRSSI || isMonitoring(uuid: peripheral.identifier)
            if (dev == nil) {
                // Build minimal device to resolve its name from all available sources
                let probe = Device(uuid: peripheral.identifier)
                probe.peripheral = peripheral
                probe.manufacture = nil  // will be populated on connect
                probe.model = nil
                // Resolve MAC: prefer exact per-UUID LE DB lookup over name-based lookup
                var resolvedMAC: String?
                var macFromNameLookup = false
                if let info = getLEDeviceInfoFromUUID(peripheral.identifier.uuidString),
                   let dbMAC = info.macAddr {
                    resolvedMAC = dbMAC
                }
                if resolvedMAC == nil,
                   let advName = advertisementData[CBAdvertisementDataLocalNameKey] as? String {
                    let candidates = resolveAllMACsForDeviceName(advName.trimmingCharacters(in: .whitespaces))
                    if candidates.count == 1 {
                        resolvedMAC = candidates[0]
                        macFromNameLookup = true
                    }
                }
                if resolvedMAC == nil,
                   let pn = peripheral.name?.trimmingCharacters(in: .whitespaces), !pn.isEmpty {
                    let candidates = resolveAllMACsForDeviceName(pn)
                    if candidates.count == 1 {
                        resolvedMAC = candidates[0]
                        macFromNameLookup = true
                    }
                }
                if resolvedMAC == nil {
                    macInheritLog(" BLE-discover: uuid=\(peripheral.identifier.uuidString) NO MAC resolved")
                } else {
                    macInheritLog(" BLE-discover: uuid=\(peripheral.identifier.uuidString) resolvedMAC=\(resolvedMAC!) fromName=\(macFromNameLookup) deviceCount=\(devices.count)")
                }
                var mergedViaMAC = false
                if let resolvedMAC = resolvedMAC, let matchedDevice = findKnownDeviceByMAC(newMAC: resolvedMAC, knownDevices: devices) {
                    // If old UUID is still visible and monitored:
                    // - When MAC came only from a Bluetooth name match (e.g. two physical iPhones
                    //   both named "Mr.Kong Iphone"), do NOT discard the new peripheral! Track it
                    //   without stealing matchedDevice's MAC so GATT 0x180A can identify its model.
                    // - When MAC came from an exact per-UUID DB entry, defer merge as before.
                    if isMonitoring(uuid: matchedDevice.uuid) && matchedDevice.isVisible {
                        if macFromNameLookup {
                            macInheritLog(" Name-MAC collision while monitored device is visible: keeping \(peripheral.identifier.uuidString) for model probe")
                        } else {
                            macInheritLog(" Merge-deferred(skip): old-uuid=\(matchedDevice.uuid.uuidString) still visible, new-uuid=\(peripheral.identifier.uuidString)")
                            bleDebugLog("MAC correlation deferred (old still visible): \(matchedDevice.uuid.uuidString) → \(peripheral.identifier.uuidString) — skipping")
                            mergedViaMAC = true
                        }
                    } else if matchedDevice.isVisible && macFromNameLookup {
                        // Another unmonitored visible device already owns this name-resolved MAC;
                        // keep both visible so distinct models with the same name don't overwrite each other.
                        macInheritLog(" Name-MAC collision with visible unmonitored device: keeping \(peripheral.identifier.uuidString)")
                    } else {
                        // Same physical device — merge: replace old entry with new UUID
                        device = Device(uuid: peripheral.identifier)
                        device.peripheral = peripheral
                        device.rssi = rssi
                        device.isVisible = true
                        device.macAddr = matchedDevice.macAddr ?? resolvedMAC
                        device.blName = matchedDevice.blName
                        device.ingestAdvertisementData(advertisementData)
                        bleDebugLog("MAC correlation: merged UUID \(matchedDevice.uuid.uuidString) → \(peripheral.identifier.uuidString)")
                        
                        // Remap monitoring if needed
                        let didRemap = remapMonitoredUUID(from: matchedDevice.uuid, to: peripheral.identifier, peripheral: peripheral)
                        
                        // Remove old UUID and add new via merge (preserves menu order)
                        devices.removeValue(forKey: matchedDevice.uuid)
                        devices[peripheral.identifier] = device
                        mergedViaMAC = true
                        if didRemap {
                            delegate?.replaceMonitoredDevice(oldUUID: matchedDevice.uuid, with: device)
                        } else {
                            let oldDevice = Device(uuid: matchedDevice.uuid)
                            oldDevice.blName = matchedDevice.blName
                            oldDevice.macAddr = matchedDevice.macAddr
                            DispatchQueue.main.async { [weak self] in
                                self?.delegate?.removeDevice(device: oldDevice)
                                self?.delegate?.newDevice(device: device)
                            }
                        }
                        
                        tryGATTConnectForInfo(peripheral)
                        device.logNameResolutionIfNeeded(context: "discover:merged")
                    }
                }
                if !mergedViaMAC, shouldTrackDiscoveredDevice {
                    device = Device(uuid: peripheral.identifier)
                    device.peripheral = peripheral
                    device.rssi = rssi
                    device.isVisible = true
                    device.ingestAdvertisementData(advertisementData)
                    
                    // IOBluetooth MAC resolution for paired devices (avoid stealing a visible device's MAC)
                    if device.macAddr == nil {
                        device.macAddr = resolveUniquePairedMAC(for: device)
                    }
                    
                    devices[peripheral.identifier] = device
                    tryGATTConnectForInfo(peripheral)
                    
                    // Post-hoc MAC correlation: check again now that device.macAddr is set
                    if let mac = device.macAddr,
                       let matched = findKnownDeviceByMAC(newMAC: mac, knownDevices: devices, excluding: peripheral.identifier),
                       !hasConflictingModel(device, matched) {
                        // Defer if old UUID still visible and monitored (same logic as discover:merged)
                        if isMonitoring(uuid: matched.uuid) && matched.isVisible {
                            macInheritLog(" Late-correlation(new)-deferred: old-uuid=\(matched.uuid.uuidString) still visible")
                            bleDebugLog("Late correlation (new) deferred (old still visible): \(matched.uuid.uuidString)")
                            // Device is already cached in devices with MAC; suppress from menu.
                        } else {
                            macInheritLog(" Late-correlation(new): merging \(peripheral.identifier.uuidString) -> \(matched.uuid.uuidString)")
                            bleDebugLog("Late correlation: merging \(peripheral.identifier.uuidString) into \(matched.uuid.uuidString)")
                            matched.scanTimer?.invalidate()
                            matched.scanTimer = nil
                            let dr = remapMonitoredUUID(from: matched.uuid, to: peripheral.identifier, peripheral: peripheral)
                            devices.removeValue(forKey: matched.uuid)
                            gattInfoState.removeValue(forKey: matched.uuid)
                            DispatchQueue.main.async { [weak self] in
                                if dr {
                                    self?.delegate?.replaceMonitoredDevice(oldUUID: matched.uuid, with: device)
                                } else {
                                    self?.delegate?.removeDevice(device: matched)
                                    self?.delegate?.newDevice(device: device)
                                }
                            }
                        }
                    } else {
                        DispatchQueue.main.async { [weak self] in self?.delegate?.newDevice(device: device) }
                    }
                    
                    device.logNameResolutionIfNeeded(context: "discover:new")
                }
            } else {
                device = dev!
                device.peripheral = peripheral
                device.rssi = rssi
                device.isVisible = true
                device.ingestAdvertisementData(advertisementData)
                // IOBluetooth MAC resolution for paired devices (avoid stealing a visible device's MAC)
                let hadMAC = device.macAddr != nil
                if device.macAddr == nil {
                    device.macAddr = resolveUniquePairedMAC(for: device)
                }
                // Check for remap opportunity on every RSSI update (not just first MAC resolution).
                // A monitored UUID may have become invisible since last update — remap to this
                // UUID if it broadcasts the same MAC and does not conflict on hardware model.
                var didLateCorrelate = false
                if let mac = device.macAddr,
                   let matched = findKnownDeviceByMAC(newMAC: mac, knownDevices: devices, excluding: peripheral.identifier),
                   !hasConflictingModel(device, matched) {
                    if !isMonitoring(uuid: matched.uuid) || !matched.isVisible {
                        // Old UUID is either unmonitored or invisible → safe to merge + remap
                        macInheritLog(" Late-correlation(update): merging \(peripheral.identifier.uuidString) -> \(matched.uuid.uuidString)")
                        bleDebugLog("Late correlation (update): merging \(peripheral.identifier.uuidString) into \(matched.uuid.uuidString)")
                        matched.scanTimer?.invalidate()
                        matched.scanTimer = nil
                        let dr = remapMonitoredUUID(from: matched.uuid, to: peripheral.identifier, peripheral: peripheral)
                        devices.removeValue(forKey: matched.uuid)
                        gattInfoState.removeValue(forKey: matched.uuid)
                        didLateCorrelate = true
                        DispatchQueue.main.async { [weak self] in
                            if dr {
                                self?.delegate?.replaceMonitoredDevice(oldUUID: matched.uuid, with: device)
                            } else {
                                self?.delegate?.removeDevice(device: matched)
                                self?.delegate?.updateDevice(device: device)
                            }
                        }
                    } else if !hadMAC {
                        macInheritLog(" Late-correlation(update)-deferred: old-uuid=\(matched.uuid.uuidString) still visible")
                        bleDebugLog("Late correlation (update) deferred (old still visible): \(matched.uuid.uuidString)")
                    }
                }
                if !didLateCorrelate {
                    device.logNameResolutionIfNeeded(context: "discover:update")
                    DispatchQueue.main.async { [weak self] in self?.delegate?.updateDevice(device: device) }
                }
            }
            if let device = device {
                tryGATTConnectForInfo(peripheral)
                resetScanTimer(device: device)
            }
        }
    }

    func centralManager(_ central: CBCentralManager,
                        didConnect peripheral: CBPeripheral)
    {
        peripheral.delegate = self
        if handlePeripheralNameUpdate(peripheral, context: "connect:name"),
           let probe = activeGATTInfoProbes[peripheral.identifier] {
            probe.gotConcreteName = true
        }
        let missingModel = devices[peripheral.identifier].map { $0.normalizedName($0.model) == nil } ?? false
        if scanMode || activeGATTInfoProbes[peripheral.identifier] != nil || missingModel {
            peripheral.discoverServices([DeviceInformation])
        }
        if monitoringSuspended {
            centralMgr.cancelPeripheralConnection(peripheral)
            return
        }
        if let state = monitoredState(for: peripheral), !passiveMode {
            bleDebugLog("Connected \(state.uuid)")
            state.connectionTimer?.invalidate()
            state.connectionTimer = nil
            peripheral.readRSSI()
        }
    }

    func centralManager(_ central: CBCentralManager,
                        didFailToConnect peripheral: CBPeripheral,
                        error: Error?)
    {
        guard activeGATTInfoProbes[peripheral.identifier] != nil else { return }
        finishGATTInfoConnect(peripheral, outcome: .failed)
    }

    func centralManager(_ central: CBCentralManager,
                        didDisconnectPeripheral peripheral: CBPeripheral,
                        error: Error?)
    {
        guard activeGATTInfoProbes[peripheral.identifier] != nil else { return }
        finishGATTInfoConnect(peripheral, outcome: .disconnected)
    }

    //MARK:CBCentralManagerDelegate end -
    
    //MARK:- CBPeripheralDelegate start

    func peripheral(_ peripheral: CBPeripheral, didReadRSSI RSSI: NSNumber, error: Error?) {
        guard !monitoringSuspended else { return }
        guard let state = monitoredState(for: peripheral) else { return }
        let rssi = RSSI.intValue
        guard error == nil, (-126..<0).contains(rssi) else { return }
        if let device = devices[peripheral.identifier] {
            device.rssi = rssi
            device.isVisible = true
            resetScanTimer(device: device)
        }
        updateMonitoredState(state, rssi: rssi)
        state.lastReadAt = Date().timeIntervalSince1970

        if state.activeModeTimer == nil && !passiveMode {
            bleDebugLog("Entering active mode for \(state.uuid)")
            state.activeModeTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true, block: { [weak self, weak state, weak peripheral] timer in
                guard let self = self, let state = state else {
                    timer.invalidate()
                    return
                }
                guard let peripheral = peripheral else {
                    timer.invalidate()
                    state.activeModeTimer = nil
                    self.scanForPeripherals()
                    return
                }
                if Date().timeIntervalSince1970 > state.lastReadAt + 10 {
                    bleDebugLog("Falling back to passive mode for \(state.uuid)")
                    self.centralMgr.cancelPeripheralConnection(peripheral)
                    timer.invalidate()
                    state.activeModeTimer = nil
                    self.scanForPeripherals()
                } else if peripheral.state == .connected {
                    peripheral.readRSSI()
                } else {
                    self.connectMonitoredPeripheral(state)
                }
            })
            if let timer = state.activeModeTimer {
                RunLoop.main.add(timer, forMode: .common)
            }
            // NOTE: A connected peripheral keeps its identifier, so UUID rotation only needs the scan again after the fallback above.
            if !needsScan {
                centralMgr.stopScan()
            }
        }
    }

    func peripheralDidUpdateName(_ peripheral: CBPeripheral) {
        let gotConcreteName = handlePeripheralNameUpdate(peripheral, context: "delegate:didUpdateName")
        guard let probe = activeGATTInfoProbes[peripheral.identifier] else { return }
        if gotConcreteName {
            probe.gotConcreteName = true
            if probe.nameGraceTimer != nil {
                let satisfied = isGATTInfoProbeSatisfied(probe, device: devices[peripheral.identifier])
                finishGATTInfoConnect(peripheral, outcome: satisfied ? .success : .noService)
                if shouldDisconnectAfterGATTInfoProbe(peripheral.identifier) {
                    centralMgr.cancelPeripheralConnection(peripheral)
                }
            }
        }
    }

    func peripheral(_ peripheral: CBPeripheral,
                    didDiscoverServices error: Error?) {
        let probe = activeGATTInfoProbes[peripheral.identifier]
        if error != nil {
            if probe != nil {
                finishGATTInfoConnect(peripheral, outcome: .readError)
                if shouldDisconnectAfterGATTInfoProbe(peripheral.identifier) {
                    centralMgr.cancelPeripheralConnection(peripheral)
                }
            }
            return
        }
        guard let services = peripheral.services else {
            if probe != nil {
                finishGATTInfoConnect(peripheral, outcome: .noService)
                if shouldDisconnectAfterGATTInfoProbe(peripheral.identifier) {
                    centralMgr.cancelPeripheralConnection(peripheral)
                }
            }
            return
        }
        var foundDeviceInformation = false
        for service in services where service.uuid == DeviceInformation {
            foundDeviceInformation = true
            peripheral.discoverCharacteristics([ManufacturerName, ModelName], for: service)
        }
        if !foundDeviceInformation, let probe = probe {
            if handlePeripheralNameUpdate(peripheral, context: "didDiscoverServices:name") {
                probe.gotConcreteName = true
            }
            let device = devices[peripheral.identifier]
            if isGATTInfoProbeSatisfied(probe, device: device) {
                finishGATTInfoConnect(peripheral, outcome: .success)
                if shouldDisconnectAfterGATTInfoProbe(peripheral.identifier) {
                    centralMgr.cancelPeripheralConnection(peripheral)
                }
                return
            }
            // CoreBluetooth reads GAP Device Name (0x2A00) internally and reports it
            // via peripheralDidUpdateName(_:). Give it a brief grace window before disconnecting.
            if menuScanning && !isMonitoring(uuid: peripheral.identifier) && !probe.gotConcreteName {
                probe.nameGraceTimer?.invalidate()
                probe.nameGraceTimer = Timer.scheduledTimer(withTimeInterval: gattInfoNameGraceInterval, repeats: false, block: { [weak self] _ in
                    guard let self = self else { return }
                    guard let activeProbe = self.activeGATTInfoProbes[peripheral.identifier] else { return }
                    if self.handlePeripheralNameUpdate(peripheral, context: "grace:name") {
                        activeProbe.gotConcreteName = true
                    }
                    let satisfied = self.isGATTInfoProbeSatisfied(activeProbe, device: self.devices[peripheral.identifier])
                    self.finishGATTInfoConnect(peripheral, outcome: satisfied ? .success : .noService)
                    if self.shouldDisconnectAfterGATTInfoProbe(peripheral.identifier) {
                        self.centralMgr.cancelPeripheralConnection(peripheral)
                    }
                })
                if let timer = probe.nameGraceTimer {
                    RunLoop.main.add(timer, forMode: .common)
                }
            } else {
                finishGATTInfoConnect(peripheral, outcome: .noService)
                if shouldDisconnectAfterGATTInfoProbe(peripheral.identifier) {
                    centralMgr.cancelPeripheralConnection(peripheral)
                }
            }
        }
    }

    func peripheral(_ peripheral: CBPeripheral,
                    didDiscoverCharacteristicsFor service: CBService,
                    error: Error?)
    {
        let probe = activeGATTInfoProbes[peripheral.identifier]
        if error != nil {
            if probe != nil {
                finishGATTInfoConnect(peripheral, outcome: .readError)
                if shouldDisconnectAfterGATTInfoProbe(peripheral.identifier) {
                    centralMgr.cancelPeripheralConnection(peripheral)
                }
            }
            return
        }
        guard let chars = service.characteristics else {
            if probe != nil {
                finishGATTInfoConnect(peripheral, outcome: .noService)
                if shouldDisconnectAfterGATTInfoProbe(peripheral.identifier) {
                    centralMgr.cancelPeripheralConnection(peripheral)
                }
            }
            return
        }
        var infoChars = 0
        for chara in chars {
            if chara.uuid == ManufacturerName || chara.uuid == ModelName {
                infoChars += 1
                peripheral.readValue(for: chara)
            }
        }
        if let probe = probe {
            if infoChars == 0 {
                if handlePeripheralNameUpdate(peripheral, context: "didDiscoverChars:name") {
                    probe.gotConcreteName = true
                }
                let satisfied = isGATTInfoProbeSatisfied(probe, device: devices[peripheral.identifier])
                finishGATTInfoConnect(peripheral, outcome: satisfied ? .success : .noService)
                if shouldDisconnectAfterGATTInfoProbe(peripheral.identifier) {
                    centralMgr.cancelPeripheralConnection(peripheral)
                }
            } else {
                probe.readsPending = infoChars
            }
        }
    }
    
    func peripheral(_ peripheral: CBPeripheral,
                    didUpdateValueFor characteristic: CBCharacteristic,
                    error: Error?)
    {
        let isInfoChar = characteristic.uuid == ManufacturerName || characteristic.uuid == ModelName
        let probe = activeGATTInfoProbes[peripheral.identifier]
        if isInfoChar, let value = characteristic.value, let raw = String(data: value, encoding: .utf8),
           let device = devices[peripheral.identifier],
           let cleaned = device.normalizedName(raw) {
            if let probe = probe {
                probe.gotDeviceInfoValue = true
            }
            if characteristic.uuid == ManufacturerName {
                device.manufacture = cleaned
                device.logNameResolutionIfNeeded(context: "characteristic:manufacturer")
                DispatchQueue.main.async { [weak self] in self?.delegate?.updateDevice(device: device) }
            }
            if characteristic.uuid == ModelName {
                device.model = cleaned
                if let probe = probe {
                    probe.gotModelValue = true
                }
                if device.macAddr == nil {
                    device.macAddr = resolveUniquePairedMAC(for: device)
                }
                device.logNameResolutionIfNeeded(context: "characteristic:model")
                DispatchQueue.main.async { [weak self] in self?.delegate?.updateDevice(device: device) }
            }
        }

        if isInfoChar, let probe = probe, probe.readsPending > 0 {
            if error != nil {
                probe.readError = true
            }
            probe.readsPending -= 1
            if probe.readsPending == 0 {
                let satisfied = isGATTInfoProbeSatisfied(probe, device: devices[peripheral.identifier])
                let outcome: GATTInfoOutcome = satisfied ? .success
                    : (probe.readError ? .readError : .noService)
                finishGATTInfoConnect(peripheral, outcome: outcome)
                if shouldDisconnectAfterGATTInfoProbe(peripheral.identifier) {
                    centralMgr.cancelPeripheralConnection(peripheral)
                }
            }
        } else if probe == nil, let device = devices[peripheral.identifier],
                  device.normalizedName(device.model) != nil,
                  shouldDisconnectAfterGATTInfoProbe(device.uuid) {
            // Info read through a non-gated connection - release it.
            centralMgr.cancelPeripheralConnection(peripheral)
        }
    }
    
    func peripheral(_ peripheral: CBPeripheral,
                    didModifyServices invalidatedServices: [CBService])
    {
        peripheral.discoverServices([DeviceInformation])
    }
    //MARK:CBPeripheralDelegate end -

    override init() {
        super.init()
        centralMgr = CBCentralManager(delegate: self, queue: nil)
    }
}
