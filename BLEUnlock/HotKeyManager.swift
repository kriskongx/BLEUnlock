import Cocoa
import Carbon.HIToolbox

enum HotKeyAction: String, CaseIterable, Identifiable {
    case lockNow = "hotkey_lock_now"
    case togglePopover = "hotkey_toggle_popover"
    case openSettings = "hotkey_open_settings"
    case togglePauseAutoLock = "hotkey_toggle_pause"
    case togglePassiveMode = "hotkey_toggle_passive_mode"
    case rescanDevices = "hotkey_rescan_devices"
    case openLogs = "hotkey_open_logs"
    case openActivityHistory = "hotkey_open_activity_history"
    case openReturnBriefs = "hotkey_open_return_briefs"
    case openWeeklyReport = "hotkey_open_weekly_report"
    case openSignalChart = "hotkey_open_signal_chart"
    case openCalibrationWizard = "hotkey_open_calibration"
    case openProfilesManager = "hotkey_open_profiles"
    case openBackupCenter = "hotkey_open_backup"
    case openScriptsManager = "hotkey_open_scripts"
    case openNotificationsManager = "hotkey_open_notifications"

    var id: String { rawValue }

    var eventID: UInt32 {
        switch self {
        case .lockNow: return 1
        case .togglePopover: return 2
        case .openSettings: return 3
        case .togglePauseAutoLock: return 4
        case .openLogs: return 5
        case .openActivityHistory: return 6
        case .openScriptsManager: return 7
        case .openNotificationsManager: return 8
        case .togglePassiveMode: return 12
        case .rescanDevices: return 13
        case .openReturnBriefs: return 14
        case .openWeeklyReport: return 15
        case .openSignalChart: return 16
        case .openCalibrationWizard: return 17
        case .openProfilesManager: return 18
        case .openBackupCenter: return 19
        }
    }

    static func from(eventID: UInt32) -> HotKeyAction? {
        allCases.first { $0.eventID == eventID }
    }
}

struct KeyCombo: Codable, Equatable {
    let keyCode: UInt32
    let modifiers: UInt32 // Carbon modifier flags (cmdKey, optionKey, controlKey, shiftKey)

    static func carbonModifiers(from flags: NSEvent.ModifierFlags) -> UInt32 {
        var result: UInt32 = 0
        if flags.contains(.control) { result |= UInt32(controlKey) }
        if flags.contains(.option) { result |= UInt32(optionKey) }
        if flags.contains(.shift) { result |= UInt32(shiftKey) }
        if flags.contains(.command) { result |= UInt32(cmdKey) }
        return result
    }

    var displayString: String {
        var s = ""
        if (modifiers & UInt32(controlKey)) != 0 { s += "⌃" }
        if (modifiers & UInt32(optionKey)) != 0 { s += "⌥" }
        if (modifiers & UInt32(shiftKey)) != 0 { s += "⇧" }
        if (modifiers & UInt32(cmdKey)) != 0 { s += "⌘" }
        s += Self.keyLabel(for: keyCode)
        return s
    }

    static func isFunctionKey(_ keyCode: UInt32) -> Bool {
        switch Int(keyCode) {
        case kVK_F1, kVK_F2, kVK_F3, kVK_F4, kVK_F5, kVK_F6,
             kVK_F7, kVK_F8, kVK_F9, kVK_F10, kVK_F11, kVK_F12,
             kVK_F13, kVK_F14, kVK_F15, kVK_F16, kVK_F17, kVK_F18, kVK_F19, kVK_F20:
            return true
        default:
            return false
        }
    }

    static func isModifierOnlyKey(_ keyCode: UInt32) -> Bool {
        switch Int(keyCode) {
        case kVK_Command, kVK_RightCommand, kVK_Shift, kVK_RightShift,
             kVK_CapsLock, kVK_Option, kVK_RightOption, kVK_Control, kVK_RightControl, kVK_Function:
            return true
        default:
            return false
        }
    }

    /// Detects common macOS system shortcuts that frequently conflict with global hotkeys.
    var isLikelySystemReserved: Bool {
        let cmd = UInt32(cmdKey)
        let ctrl = UInt32(controlKey)
        let shift = UInt32(shiftKey)
        let code = Int(keyCode)

        // Spotlight / Input Source / App Switcher / Standard App Commands
        if modifiers == cmd && [kVK_Space, kVK_Tab, kVK_ANSI_Q, kVK_ANSI_H, kVK_ANSI_M, kVK_ANSI_W, kVK_ANSI_C, kVK_ANSI_V, kVK_ANSI_X, kVK_ANSI_Z].contains(code) {
            return true
        }
        if modifiers == ctrl && [kVK_Space, kVK_UpArrow, kVK_DownArrow, kVK_LeftArrow, kVK_RightArrow].contains(code) {
            return true
        }
        // macOS Screenshots
        if modifiers == (cmd | shift) && [kVK_ANSI_3, kVK_ANSI_4, kVK_ANSI_5].contains(code) {
            return true
        }
        return false
    }

    static func keyLabel(for keyCode: UInt32) -> String {
        switch Int(keyCode) {
        case kVK_ANSI_A: return "A"
        case kVK_ANSI_B: return "B"
        case kVK_ANSI_C: return "C"
        case kVK_ANSI_D: return "D"
        case kVK_ANSI_E: return "E"
        case kVK_ANSI_F: return "F"
        case kVK_ANSI_G: return "G"
        case kVK_ANSI_H: return "H"
        case kVK_ANSI_I: return "I"
        case kVK_ANSI_J: return "J"
        case kVK_ANSI_K: return "K"
        case kVK_ANSI_L: return "L"
        case kVK_ANSI_M: return "M"
        case kVK_ANSI_N: return "N"
        case kVK_ANSI_O: return "O"
        case kVK_ANSI_P: return "P"
        case kVK_ANSI_Q: return "Q"
        case kVK_ANSI_R: return "R"
        case kVK_ANSI_S: return "S"
        case kVK_ANSI_T: return "T"
        case kVK_ANSI_U: return "U"
        case kVK_ANSI_V: return "V"
        case kVK_ANSI_W: return "W"
        case kVK_ANSI_X: return "X"
        case kVK_ANSI_Y: return "Y"
        case kVK_ANSI_Z: return "Z"
        case kVK_ANSI_0: return "0"
        case kVK_ANSI_1: return "1"
        case kVK_ANSI_2: return "2"
        case kVK_ANSI_3: return "3"
        case kVK_ANSI_4: return "4"
        case kVK_ANSI_5: return "5"
        case kVK_ANSI_6: return "6"
        case kVK_ANSI_7: return "7"
        case kVK_ANSI_8: return "8"
        case kVK_ANSI_9: return "9"
        case kVK_ANSI_Minus: return "-"
        case kVK_ANSI_Equal: return "="
        case kVK_ANSI_LeftBracket: return "["
        case kVK_ANSI_RightBracket: return "]"
        case kVK_ANSI_Backslash: return "\\"
        case kVK_ANSI_Semicolon: return ";"
        case kVK_ANSI_Quote: return "'"
        case kVK_ANSI_Comma: return ","
        case kVK_ANSI_Period: return "."
        case kVK_ANSI_Slash: return "/"
        case kVK_ANSI_Grave: return "`"
        case kVK_Space: return "Space"
        case kVK_Return: return "↩"
        case kVK_Tab: return "⇥"
        case kVK_Delete: return "⌫"
        case kVK_ForwardDelete: return "⌦"
        case kVK_Escape: return "⎋"
        case kVK_LeftArrow: return "←"
        case kVK_RightArrow: return "→"
        case kVK_UpArrow: return "↑"
        case kVK_DownArrow: return "↓"
        case kVK_Home: return "↖"
        case kVK_End: return "↘"
        case kVK_PageUp: return "⇞"
        case kVK_PageDown: return "⇟"
        case kVK_F1: return "F1"
        case kVK_F2: return "F2"
        case kVK_F3: return "F3"
        case kVK_F4: return "F4"
        case kVK_F5: return "F5"
        case kVK_F6: return "F6"
        case kVK_F7: return "F7"
        case kVK_F8: return "F8"
        case kVK_F9: return "F9"
        case kVK_F10: return "F10"
        case kVK_F11: return "F11"
        case kVK_F12: return "F12"
        case kVK_F13: return "F13"
        case kVK_F14: return "F14"
        case kVK_F15: return "F15"
        case kVK_F16: return "F16"
        case kVK_F17: return "F17"
        case kVK_F18: return "F18"
        case kVK_F19: return "F19"
        case kVK_F20: return "F20"
        default: return String(format: "#%d", keyCode)
        }
    }
}

final class HotKeyManager {
    private static let signature: OSType = 0x424C4555 // 'BLEU'
    private var eventHandlerRef: EventHandlerRef?
    private var registeredRefs: [HotKeyAction: EventHotKeyRef] = [:]
    private var combos: [HotKeyAction: KeyCombo] = [:]
    private var registrationErrors: [HotKeyAction: OSStatus] = [:]
    private var localKeyMonitor: Any?
    private var globalKeyMonitor: Any?
    private var lastTriggerUptime: [HotKeyAction: TimeInterval] = [:]
    private var started = false
    private var suspended = false
    private let prefs = UserDefaults.standard

    var onTrigger: ((HotKeyAction) -> Void)?

    init() {
        loadSavedCombos()
    }

    deinit {
        unregisterAll()
        removeFallbackMonitors()
        if let ref = eventHandlerRef {
            RemoveEventHandler(ref)
        }
    }

    /// Must be called from applicationDidFinishLaunching once AppKit's event dispatcher is active.
    func start() {
        guard !started else { return }
        started = true
        installEventHandler()
        if !suspended {
            for (action, combo) in combos {
                register(action, combo: combo)
            }
            updateFallbackMonitors()
        }
        NSLog("[BLEUnlock][HotKey] Started with %d configured shortcut(s)", combos.count)
    }

    func refreshFallbackMonitors() {
        guard started else { return }
        updateFallbackMonitors()
    }

    private func installEventHandler() {
        guard eventHandlerRef == nil else { return }
        var eventType = EventTypeSpec(
            eventClass: OSType(kEventClassKeyboard),
            eventKind: UInt32(kEventHotKeyPressed)
        )
        let selfPtr = Unmanaged.passUnretained(self).toOpaque()
        let callback: EventHandlerUPP = { _, eventRef, userData in
            guard let eventRef = eventRef, let userData = userData else { return OSStatus(eventNotHandledErr) }
            var hotKeyID = EventHotKeyID()
            let status = GetEventParameter(
                eventRef,
                EventParamName(kEventParamDirectObject),
                EventParamType(typeEventHotKeyID),
                nil,
                MemoryLayout<EventHotKeyID>.size,
                nil,
                &hotKeyID
            )
            guard status == noErr, hotKeyID.signature == HotKeyManager.signature,
                  let action = HotKeyAction.from(eventID: hotKeyID.id) else {
                return OSStatus(eventNotHandledErr)
            }
            let manager = Unmanaged<HotKeyManager>.fromOpaque(userData).takeUnretainedValue()
            manager.handleTrigger(action, source: "carbon")
            return noErr
        }
        let status = InstallEventHandler(GetEventDispatcherTarget(), callback, 1, &eventType, selfPtr, &eventHandlerRef)
        if status != noErr {
            NSLog("[BLEUnlock][HotKey] InstallEventHandler failed: %d", status)
        }
    }

    private func handleTrigger(_ action: HotKeyAction, source: String) {
        let now = ProcessInfo.processInfo.systemUptime
        if let last = lastTriggerUptime[action], now - last < 0.25 {
            return
        }
        lastTriggerUptime[action] = now
        NSLog("[BLEUnlock][HotKey] Triggered %@ via %@", action.rawValue, source)
        DispatchQueue.main.async { [weak self] in
            self?.onTrigger?(action)
        }
    }

    private func matchingAction(for event: NSEvent) -> HotKeyAction? {
        guard !suspended, !event.isARepeat else { return nil }
        let keyCode = UInt32(event.keyCode)
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        let carbonMods = KeyCombo.carbonModifiers(from: flags)
        for (action, combo) in combos {
            if combo.keyCode == keyCode && combo.modifiers == carbonMods {
                return action
            }
        }
        return nil
    }

    private func updateFallbackMonitors() {
        removeFallbackMonitors()
        guard started, !suspended, !combos.isEmpty else { return }

        // Local monitor catches shortcuts when BLEUnlock's own window/popover is key.
        localKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self = self, let action = self.matchingAction(for: event) else { return event }
            self.handleTrigger(action, source: "local")
            return nil
        }

        // Global monitor acts as a resilient backup if Carbon hotkey delivery is blocked by an
        // exclusive conflict or OS quirk. Only installed when permission is already granted so
        // it never triggers an unexpected Input Monitoring prompt.
        let canMonitorGlobally = AXIsProcessTrusted() || CGPreflightListenEventAccess()
        if canMonitorGlobally {
            globalKeyMonitor = NSEvent.addGlobalMonitorForEvents(matching: .keyDown) { [weak self] event in
                guard let self = self, let action = self.matchingAction(for: event) else { return }
                self.handleTrigger(action, source: "global")
            }
        }
    }

    private func removeFallbackMonitors() {
        if let monitor = localKeyMonitor {
            NSEvent.removeMonitor(monitor)
            localKeyMonitor = nil
        }
        if let monitor = globalKeyMonitor {
            NSEvent.removeMonitor(monitor)
            globalKeyMonitor = nil
        }
    }

    func combo(for action: HotKeyAction) -> KeyCombo? {
        combos[action]
    }

    func hasRegistrationError(for action: HotKeyAction) -> Bool {
        registrationErrors[action] != nil
    }

    func setCombo(_ combo: KeyCombo?, for action: HotKeyAction) {
        // Prevent duplicate shortcut assignments across BLEUnlock actions.
        if let combo = combo {
            for other in HotKeyAction.allCases where other != action && combos[other] == combo {
                combos.removeValue(forKey: other)
                registrationErrors.removeValue(forKey: other)
                prefs.removeObject(forKey: other.rawValue)
                unregister(other)
            }
        }

        if let combo = combo {
            combos[action] = combo
            if let encoded = try? JSONEncoder().encode(combo) {
                prefs.set(encoded, forKey: action.rawValue)
            }
            if started && !suspended {
                register(action, combo: combo)
            }
        } else {
            combos.removeValue(forKey: action)
            registrationErrors.removeValue(forKey: action)
            prefs.removeObject(forKey: action.rawValue)
            unregister(action)
        }
        updateFallbackMonitors()
    }

    func setSuspended(_ isSuspended: Bool) {
        guard suspended != isSuspended else { return }
        suspended = isSuspended
        if suspended {
            unregisterAll()
            removeFallbackMonitors()
        } else if started {
            for (action, combo) in combos {
                register(action, combo: combo)
            }
            updateFallbackMonitors()
        }
    }

    private func loadSavedCombos() {
        for action in HotKeyAction.allCases {
            guard let data = prefs.data(forKey: action.rawValue),
                  let combo = try? JSONDecoder().decode(KeyCombo.self, from: data) else {
                continue
            }
            combos[action] = combo
        }
    }

    private func register(_ action: HotKeyAction, combo: KeyCombo) {
        unregister(action)
        var ref: EventHotKeyRef?
        let hotKeyID = EventHotKeyID(signature: Self.signature, id: action.eventID)
        let status = RegisterEventHotKey(
            combo.keyCode,
            combo.modifiers,
            hotKeyID,
            GetEventDispatcherTarget(),
            0,
            &ref
        )
        if status == noErr, let ref = ref {
            registeredRefs[action] = ref
            registrationErrors.removeValue(forKey: action)
            NSLog("[BLEUnlock][HotKey] Registered %@ -> %@", action.rawValue, combo.displayString)
        } else {
            registrationErrors[action] = status
            NSLog("[BLEUnlock][HotKey] RegisterEventHotKey failed for %@ (%@): %d", action.rawValue, combo.displayString, status)
        }
    }

    private func unregister(_ action: HotKeyAction) {
        if let ref = registeredRefs.removeValue(forKey: action) {
            UnregisterEventHotKey(ref)
        }
    }

    func unregisterAll() {
        for ref in registeredRefs.values {
            UnregisterEventHotKey(ref)
        }
        registeredRefs.removeAll()
        removeFallbackMonitors()
    }
}
