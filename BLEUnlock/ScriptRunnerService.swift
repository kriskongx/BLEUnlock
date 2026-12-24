import Cocoa

extension AppDelegate {
    // MARK: - Script Execution History

    private func scriptHistoryFileURL() -> URL? {
        guard let dir = appSupportDirectoryURL() else { return nil }
        return dir.appendingPathComponent("script_history.json")
    }

    func loadPersistedScriptHistory() {
        guard let url = scriptHistoryFileURL(),
              let data = try? Data(contentsOf: url),
              var decoded = try? JSONDecoder().decode([ScriptExecutionRecord].self, from: data) else {
            return
        }
        // Any record still marked running from a previous app session was interrupted.
        for i in decoded.indices where decoded[i].finishedAt == nil {
            decoded[i].finishedAt = decoded[i].startedAt
            decoded[i].exitCode = -1
        }
        scriptExecutionHistory = Array(decoded.prefix(maxScriptHistoryCount))
    }

    private func persistScriptHistory() {
        let snapshot = scriptExecutionHistory
        guard let url = scriptHistoryFileURL() else { return }
        historyIOQueue.async {
            if let data = try? JSONEncoder().encode(snapshot) {
                try? data.write(to: url, options: .atomic)
            }
        }
    }

    func clearScriptExecutionHistory() {
        scriptExecutionHistory.removeAll()
        persistScriptHistory()
        notifyModernUI()
    }

    private func insertScriptExecutionRecord(_ record: ScriptExecutionRecord) {
        scriptExecutionHistory.insert(record, at: 0)
        if scriptExecutionHistory.count > maxScriptHistoryCount {
            scriptExecutionHistory.removeLast(scriptExecutionHistory.count - maxScriptHistoryCount)
        }
        persistScriptHistory()
        notifyModernUI()
    }

    private func updateScriptExecutionRecord(id: UUID, output: String, exitCode: Int32? = nil, finishedAt: Date? = nil) {
        guard let idx = scriptExecutionHistory.firstIndex(where: { $0.id == id }) else { return }
        // Never allow an in-flight live output flush to overwrite a completed record.
        if finishedAt == nil && scriptExecutionHistory[idx].finishedAt != nil { return }
        scriptExecutionHistory[idx].output = output
        if let code = exitCode {
            scriptExecutionHistory[idx].exitCode = code
        }
        if let end = finishedAt {
            scriptExecutionHistory[idx].finishedAt = end
        }
        if finishedAt != nil {
            persistScriptHistory()
        }
        notifyModernUI()
    }

    // MARK: - Custom Scripts Engine

    func defaultLegacyScriptURL() -> URL? {
        guard let directory = try? FileManager.default.url(for: .applicationScriptsDirectory, in: .userDomainMask, appropriateFor: nil, create: false) else {
            return nil
        }
        return directory.appendingPathComponent("event")
    }

    func customScripts() -> [CustomScriptItem] {
        if let cached = customScriptsCache { return cached }
        if let data = prefs.data(forKey: customScriptsKey),
           let decoded = try? JSONDecoder().decode([CustomScriptItem].self, from: data) {
            customScriptsCache = decoded
            return decoded
        }
        // Migrate legacy single customScriptPath if set.
        let legacyPath = (prefs.string(forKey: customScriptPathKey) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        var initial: [CustomScriptItem] = []
        if !legacyPath.isEmpty {
            initial.append(CustomScriptItem(path: legacyPath, enabled: true))
            saveCustomScripts(initial)
        } else {
            customScriptsCache = initial
        }
        return initial
    }

    func saveCustomScripts(_ items: [CustomScriptItem]) {
        customScriptsCache = items
        if let encoded = try? JSONEncoder().encode(items) {
            prefs.set(encoded, forKey: customScriptsKey)
        }
        scheduleWebDAVAutoBackupIfNeeded()
        notifyModernUI()
    }

    func addCustomScripts(paths: [String]) {
        var list = customScripts()
        var changed = false
        for rawPath in paths {
            let trimmed = rawPath.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }
            list.append(CustomScriptItem(path: trimmed, enabled: true))
            changed = true
        }
        if changed {
            saveCustomScripts(list)
        }
    }

    func duplicateCustomScriptItem(id: UUID) {
        var list = customScripts()
        guard let idx = list.firstIndex(where: { $0.id == id }) else { return }
        let source = list[idx]
        let copy = CustomScriptItem(
            id: UUID(),
            path: source.path,
            enabled: source.enabled,
            triggers: source.triggers,
            arguments: source.arguments,
            useLoginShell: source.useLoginShell,
            timeoutSeconds: source.timeoutSeconds,
            cooldownSeconds: source.cooldownSeconds,
            customEnv: source.customEnv
        )
        list.insert(copy, at: idx + 1)
        saveCustomScripts(list)
    }

    func setCustomScriptItemEnabled(id: UUID, enabled: Bool) {
        var list = customScripts()
        guard let idx = list.firstIndex(where: { $0.id == id }) else { return }
        list[idx].enabled = enabled
        saveCustomScripts(list)
    }

    func setCustomScriptItemTriggers(id: UUID, triggers: Set<ScriptTriggerEvent>) {
        var list = customScripts()
        guard let idx = list.firstIndex(where: { $0.id == id }) else { return }
        list[idx].triggers = triggers
        saveCustomScripts(list)
    }

    func setCustomScriptItemArguments(id: UUID, arguments: String) {
        var list = customScripts()
        guard let idx = list.firstIndex(where: { $0.id == id }) else { return }
        guard list[idx].arguments != arguments else { return }
        list[idx].arguments = arguments
        saveCustomScripts(list)
    }

    func setCustomScriptItemUseLoginShell(id: UUID, useLoginShell: Bool) {
        var list = customScripts()
        guard let idx = list.firstIndex(where: { $0.id == id }) else { return }
        guard list[idx].useLoginShell != useLoginShell else { return }
        list[idx].useLoginShell = useLoginShell
        saveCustomScripts(list)
    }

    func setCustomScriptItemTimeout(id: UUID, timeoutSeconds: Int) {
        var list = customScripts()
        guard let idx = list.firstIndex(where: { $0.id == id }) else { return }
        let clamped = max(0, min(3600, timeoutSeconds))
        guard list[idx].timeoutSeconds != clamped else { return }
        list[idx].timeoutSeconds = clamped
        saveCustomScripts(list)
    }

    func setCustomScriptItemCooldown(id: UUID, cooldownSeconds: Int) {
        var list = customScripts()
        guard let idx = list.firstIndex(where: { $0.id == id }) else { return }
        let clamped = max(0, min(86400, cooldownSeconds))
        guard list[idx].cooldownSeconds != clamped else { return }
        list[idx].cooldownSeconds = clamped
        saveCustomScripts(list)
    }

    func setCustomScriptItemCustomEnv(id: UUID, customEnv: String) {
        var list = customScripts()
        guard let idx = list.firstIndex(where: { $0.id == id }) else { return }
        guard list[idx].customEnv != customEnv else { return }
        list[idx].customEnv = customEnv
        saveCustomScripts(list)
    }

    func removeCustomScriptItem(id: UUID) {
        var list = customScripts()
        list.removeAll { $0.id == id }
        scriptLastTriggerUptime.removeValue(forKey: id)
        saveCustomScripts(list)
    }

    func moveCustomScript(from sourceIndex: Int, to destinationIndex: Int) {
        var list = customScripts()
        guard sourceIndex >= 0, sourceIndex < list.count,
              destinationIndex >= 0, destinationIndex < list.count,
              sourceIndex != destinationIndex else {
            return
        }
        let moved = list.remove(at: sourceIndex)
        list.insert(moved, at: destinationIndex)
        saveCustomScripts(list)
    }

    func isNotifyOnScriptFailureEnabled() -> Bool {
        prefs.bool(forKey: notifyOnScriptFailureKey)
    }

    func setNotifyOnScriptFailureEnabled(_ enabled: Bool) {
        prefs.set(enabled, forKey: notifyOnScriptFailureKey)
        scheduleWebDAVAutoBackupIfNeeded()
        notifyModernUI()
    }

    func isNotifyOnScriptSuccessEnabled() -> Bool {
        prefs.bool(forKey: notifyOnScriptSuccessKey)
    }

    func setNotifyOnScriptSuccessEnabled(_ enabled: Bool) {
        prefs.set(enabled, forKey: notifyOnScriptSuccessKey)
        scheduleWebDAVAutoBackupIfNeeded()
        notifyModernUI()
    }

    func stopRunningScript(recordId: UUID) {
        guard let proc = runningScriptProcesses[recordId] else { return }
        scriptManuallyStoppedIDs.insert(recordId)
        runningScriptTimeouts.removeValue(forKey: recordId)?.cancel()
        if proc.isRunning {
            proc.terminate()
            let pid = proc.processIdentifier
            DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 2.0) {
                if proc.isRunning && pid > 0 {
                    kill(pid, SIGKILL)
                }
            }
        }
        AppLogger.shared.log(.system, "已手动中止正在运行的脚本（record=\(recordId.uuidString.prefix(8))）")
    }

    func stopAllRunningScripts() {
        for recordId in Array(runningScriptProcesses.keys) {
            stopRunningScript(recordId: recordId)
        }
    }

    @discardableResult
    func rerunScriptRecord(recordId: UUID) -> Bool {
        guard let rec = scriptExecutionHistory.first(where: { $0.id == recordId }) else { return false }
        let item = rec.scriptId.flatMap { sid in customScripts().first(where: { $0.id == sid }) }
        let url = URL(fileURLWithPath: (rec.scriptPath as NSString).expandingTildeInPath)
        let rssiStr = lastRSSI.map(String.init) ?? ""
        var env: [String: String] = [
            "BLEUNLOCK_EVENT": rec.eventLabel,
            "BLEUNLOCK_RSSI": rssiStr
        ]
        if let customEnv = item?.customEnv, !customEnv.isEmpty {
            for (k, v) in ScriptEnvParser.parse(customEnv) {
                env[k] = v
            }
        }
        return launchTrackedScript(
            url: url,
            scriptId: rec.scriptId,
            eventLabel: rec.eventLabel,
            arguments: rec.arguments,
            extraEnvironment: env,
            useLoginShell: item?.useLoginShell ?? false,
            timeoutSeconds: item?.timeoutSeconds ?? 120
        )
    }

    func isCustomScriptEnabled() -> Bool {
        if prefs.object(forKey: customScriptEnabledKey) == nil {
            if !customScripts().isEmpty { return true }
            return FileManager.default.isExecutableFile(atPath: defaultLegacyScriptURL()?.path ?? "")
        }
        return prefs.bool(forKey: customScriptEnabledKey)
    }

    func setCustomScriptEnabled(_ enabled: Bool) {
        prefs.set(enabled, forKey: customScriptEnabledKey)
        scheduleWebDAVAutoBackupIfNeeded()
        notifyModernUI()
    }

    func launchTrackedScript(
        url: URL,
        scriptId: UUID?,
        eventLabel: String,
        arguments: [String],
        extraEnvironment: [String: String] = [:],
        useLoginShell: Bool = false,
        timeoutSeconds: Int = 120
    ) -> Bool {
        let scriptName = url.lastPathComponent
        guard FileManager.default.isExecutableFile(atPath: url.path) else {
            let errText = t("ui_test_script_fail")
            AppLogger.shared.log(.system, "跳过脚本（不存在或无执行权限）：\(scriptName)")
            let now = Date()
            insertScriptExecutionRecord(ScriptExecutionRecord(
                scriptId: scriptId,
                scriptName: scriptName,
                scriptPath: url.path,
                eventLabel: eventLabel,
                arguments: arguments,
                startedAt: now,
                finishedAt: now,
                exitCode: -1,
                output: errText
            ))
            recordActivity(.scriptFailed, detail: "\(scriptName) · \(eventLabel)")
            return false
        }

        let recordId = UUID()
        let startedAt = Date()
        let maxCaptureBytes = 65536
        let process = Process()
        if useLoginShell {
            let shellPath = FileManager.default.isExecutableFile(atPath: "/bin/zsh") ? "/bin/zsh" : "/bin/sh"
            process.executableURL = URL(fileURLWithPath: shellPath)
            // Safely exec script with exact argv without shell interpolation
            process.arguments = ["-l", "-c", #"exec "$0" "$@""#, url.path] + arguments
        } else {
            process.executableURL = url
            process.arguments = arguments
        }
        process.currentDirectoryURL = url.deletingLastPathComponent()
        var env = ProcessInfo.processInfo.environment
        let defaultExtraPaths = [
            "/opt/homebrew/bin",
            "/opt/homebrew/sbin",
            "/usr/local/bin",
            (NSHomeDirectory() as NSString).appendingPathComponent(".local/bin")
        ]
        var pathParts = (env["PATH"] ?? "/usr/bin:/bin:/usr/sbin:/sbin")
            .split(separator: ":")
            .map(String.init)
        for extra in defaultExtraPaths where !pathParts.contains(extra) {
            pathParts.append(extra)
        }
        env["PATH"] = pathParts.joined(separator: ":")
        if env["LANG"] == nil {
            env["LANG"] = "en_US.UTF-8"
        }
        for (k, v) in extraEnvironment {
            env[k] = v
        }
        process.environment = env
        let outPipe = Pipe()
        process.standardOutput = outPipe
        process.standardError = outPipe

        let readHandle = outPipe.fileHandleForReading
        let writeHandle = outPipe.fileHandleForWriting
        let readFD = readHandle.fileDescriptor
        let currentFlags = fcntl(readFD, F_GETFL)
        if currentFlags != -1 {
            _ = fcntl(readFD, F_SETFL, currentFlags | O_NONBLOCK)
        }

        let pipeQueue = DispatchQueue(label: "com.github.Skyearn.BLEUnlock.script-pipe.\(recordId.uuidString)", qos: .utility)
        var collectedData = Data()
        var truncated = false
        var lastLiveFlushUptime: TimeInterval = 0
        var sourceCancelled = false
        let readSource = DispatchSource.makeReadSource(fileDescriptor: readFD, queue: pipeQueue)

        func drainNonBlocking(flushLive: Bool) -> Bool {
            var eof = false
            var temp = [UInt8](repeating: 0, count: 4096)
            while true {
                let n = Darwin.read(readFD, &temp, temp.count)
                if n > 0 {
                    if collectedData.count < maxCaptureBytes {
                        let remaining = maxCaptureBytes - collectedData.count
                        let take = min(n, remaining)
                        collectedData.append(contentsOf: temp[0..<take])
                        if n > remaining { truncated = true }
                    } else {
                        truncated = true
                    }
                } else if n == 0 {
                    eof = true
                    break
                } else {
                    if errno == EINTR { continue }
                    // EAGAIN/EWOULDBLOCK means no more currently-buffered bytes.
                    break
                }
            }
            if flushLive {
                let nowUp = ProcessInfo.processInfo.systemUptime
                if nowUp - lastLiveFlushUptime >= 0.4 {
                    lastLiveFlushUptime = nowUp
                    let raw = String(data: collectedData, encoding: .utf8) ?? String(decoding: collectedData, as: UTF8.self)
                    let cleaned = ANSITextCleaner.strip(raw)
                    DispatchQueue.main.async { [weak self] in
                        self?.updateScriptExecutionRecord(id: recordId, output: cleaned)
                    }
                }
            }
            return eof
        }

        readSource.setEventHandler {
            let eof = drainNonBlocking(flushLive: true)
            if eof && !sourceCancelled {
                sourceCancelled = true
                readSource.cancel()
            }
        }
        readSource.setCancelHandler {
            try? readHandle.close()
        }

        process.terminationHandler = { [weak self] proc in
            let code = proc.terminationStatus
            let finishedAt = Date()
            pipeQueue.async {
                // Non-blocking drain avoids hanging if a detached child inherited stdout/stderr.
                if !sourceCancelled {
                    _ = drainNonBlocking(flushLive: false)
                    sourceCancelled = true
                    readSource.cancel()
                }
                let rawText = String(data: collectedData, encoding: .utf8) ?? String(decoding: collectedData, as: UTF8.self)
                let wasTruncated = truncated

                var cleanedOutput = ANSITextCleaner.strip(rawText)
                if wasTruncated {
                    cleanedOutput += "\n… (output truncated at 64 KB)"
                }

                DispatchQueue.main.async {
                    guard let self = self else { return }
                    self.runningScriptProcesses.removeValue(forKey: recordId)
                    self.runningScriptTimeouts.removeValue(forKey: recordId)?.cancel()
                    let wasTimedOut = self.scriptTimedOutIDs.remove(recordId) != nil
                    let wasStopped = self.scriptManuallyStoppedIDs.remove(recordId) != nil

                    if wasTimedOut {
                        cleanedOutput += (cleanedOutput.isEmpty ? "" : "\n") + "⏱ Script timed out after \(timeoutSeconds)s and was terminated."
                    } else if wasStopped {
                        cleanedOutput += (cleanedOutput.isEmpty ? "" : "\n") + "⏹ Script stopped by user."
                    }

                    let cleanedLines = cleanedOutput
                        .components(separatedBy: .newlines)
                        .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                        .filter { !$0.isEmpty }
                    let snippet = cleanedLines.suffix(2).joined(separator: " | ")
                    let clippedSnippet = snippet.count > 160 ? String(snippet.prefix(160)) + "…" : snippet
                    let outputSuffix = clippedSnippet.isEmpty ? "" : " · \(clippedSnippet)"
                    let effectiveCode: Int32 = wasTimedOut ? -15 : (wasStopped ? -2 : code)

                    if effectiveCode == 0 {
                        AppLogger.shared.log(.system, "脚本执行完成：\(scriptName)（事件=\(eventLabel), exit=0\(outputSuffix)）")
                        self.recordActivity(.scriptExecuted, detail: "\(scriptName) · \(eventLabel)")
                        if eventLabel != "test" && self.isNotifyOnScriptSuccessEnabled() {
                            self.dispatchScriptSuccessNotification(
                                scriptName: scriptName,
                                eventLabel: eventLabel,
                                durationSeconds: max(0, finishedAt.timeIntervalSince(startedAt)),
                                summary: clippedSnippet
                            )
                        }
                    } else {
                        AppLogger.shared.log(.system, "脚本退出异常：\(scriptName)（事件=\(eventLabel), exit=\(effectiveCode)\(outputSuffix)）")
                        self.recordActivity(.scriptFailed, detail: "\(scriptName) · exit \(effectiveCode)")
                        if !wasStopped && eventLabel != "test" && self.isNotifyOnScriptFailureEnabled() {
                            self.dispatchScriptFailureNotification(
                                scriptName: scriptName,
                                eventLabel: eventLabel,
                                exitCode: effectiveCode,
                                summary: clippedSnippet
                            )
                        }
                    }
                    self.updateScriptExecutionRecord(id: recordId, output: cleanedOutput, exitCode: effectiveCode, finishedAt: finishedAt)
                }
            }
        }

        do {
            insertScriptExecutionRecord(ScriptExecutionRecord(
                id: recordId,
                scriptId: scriptId,
                scriptName: scriptName,
                scriptPath: url.path,
                eventLabel: eventLabel,
                arguments: arguments,
                startedAt: startedAt,
                finishedAt: nil,
                exitCode: nil,
                output: ""
            ))
            readSource.resume()
            try process.run()
            // Close parent-side write end so EOF arrives promptly when child exits
            try? writeHandle.close()
            runningScriptProcesses[recordId] = process

            if timeoutSeconds > 0 {
                let work = DispatchWorkItem { [weak self, weak process] in
                    guard let self = self, let proc = process, proc.isRunning else { return }
                    self.scriptTimedOutIDs.insert(recordId)
                    AppLogger.shared.log(.system, "脚本执行超时（\(timeoutSeconds)s），正在终止：\(scriptName)")
                    proc.terminate()
                    let pid = proc.processIdentifier
                    DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 2.0) {
                        if proc.isRunning && pid > 0 {
                            kill(pid, SIGKILL)
                        }
                    }
                }
                runningScriptTimeouts[recordId] = work
                DispatchQueue.main.asyncAfter(deadline: .now() + .seconds(timeoutSeconds), execute: work)
            }

            let argDesc = arguments.isEmpty ? "" : ", 参数=\(arguments.joined(separator: " "))"
            AppLogger.shared.log(.system, "已执行自定义脚本：\(scriptName)（事件=\(eventLabel)\(useLoginShell ? ", loginShell=true" : "")\(argDesc)）")
            return true
        } catch {
            try? writeHandle.close()
            pipeQueue.async {
                if !sourceCancelled {
                    sourceCancelled = true
                    readSource.cancel()
                }
            }
            AppLogger.shared.log(.system, "自定义脚本启动失败（\(scriptName)）：\(error.localizedDescription)")
            updateScriptExecutionRecord(
                id: recordId,
                output: error.localizedDescription,
                exitCode: -1,
                finishedAt: Date()
            )
            recordActivity(.scriptFailed, detail: "\(scriptName) · \(eventLabel)")
            notifyModernUI()
            return false
        }
    }

    @discardableResult
    func runCustomScript(
        item: CustomScriptItem,
        eventLabel: String,
        extraEnvironment: [String: String] = [:]
    ) -> Bool {
        let url = URL(fileURLWithPath: (item.path as NSString).expandingTildeInPath)
        let rssiStr = lastRSSI.map(String.init) ?? ""
        let sampleUUID = ble.monitoredUUIDs.first
        let devName = sampleUUID.map { effectiveDisplayTitle(for: $0) } ?? ""
        let devID = sampleUUID.map { monitoredDeviceIdentifier(uuid: $0) } ?? ""
        let finalArgs = ScriptArgumentParser.parse(
            item.arguments,
            event: eventLabel,
            rssi: rssiStr,
            device: devName,
            deviceID: devID
        )
        var env: [String: String] = [
            "BLEUNLOCK_EVENT": eventLabel,
            "BLEUNLOCK_RSSI": rssiStr,
            "BLEUNLOCK_DEVICE": devName,
            "BLEUNLOCK_DEVICE_ID": devID
        ]
        for (k, v) in extraEnvironment {
            env[k] = v
        }
        if !item.customEnv.isEmpty {
            for (k, v) in ScriptEnvParser.parse(item.customEnv) {
                env[k] = v
            }
        }
        return launchTrackedScript(
            url: url,
            scriptId: item.id,
            eventLabel: eventLabel,
            arguments: finalArgs,
            extraEnvironment: env,
            useLoginShell: item.useLoginShell,
            timeoutSeconds: item.timeoutSeconds
        )
    }

    @discardableResult
    func testCustomScript(at path: String, id: UUID? = nil) -> Bool {
        let url = URL(fileURLWithPath: (path as NSString).expandingTildeInPath)
        let rssiStr = lastRSSI.map(String.init) ?? ""
        let sampleUUID = ble.monitoredUUIDs.first
        let devName = sampleUUID.map { effectiveDisplayTitle(for: $0) } ?? ""
        let devID = sampleUUID.map { monitoredDeviceIdentifier(uuid: $0) } ?? ""
        let item = id.flatMap { targetId in customScripts().first(where: { $0.id == targetId }) }
        let parsedCustomArgs = item.map {
            ScriptArgumentParser.parse($0.arguments, event: "test", rssi: rssiStr, device: devName, deviceID: devID)
        } ?? []
        let finalArgs = parsedCustomArgs
        var env: [String: String] = [
            "BLEUNLOCK_EVENT": "test",
            "BLEUNLOCK_RSSI": rssiStr,
            "BLEUNLOCK_DEVICE": devName,
            "BLEUNLOCK_DEVICE_ID": devID
        ]
        if let customEnv = item?.customEnv, !customEnv.isEmpty {
            for (k, v) in ScriptEnvParser.parse(customEnv) {
                env[k] = v
            }
        }
        return launchTrackedScript(
            url: url,
            scriptId: id,
            eventLabel: "test",
            arguments: finalArgs,
            extraEnvironment: env,
            useLoginShell: item?.useLoginShell ?? false,
            timeoutSeconds: item?.timeoutSeconds ?? 120
        )
    }
}
