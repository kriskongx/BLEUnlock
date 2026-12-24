import Cocoa
import CommonCrypto

struct UpdatePackage: Equatable {
    let version: String
    let downloadURL: URL?
    let sha256URL: URL?
    let releaseURL: URL
    let releaseNotes: String?
}

struct ReleaseAsset: Equatable {
    let name: String
    let downloadURL: URL
}

struct ReleaseInfo: Equatable {
    let version: String
    let releaseURL: URL
    let releaseNotes: String?
    let assets: [ReleaseAsset]
}

enum UpdateReleaseParser {
    static func parseReleaseInfo(from data: Data) -> ReleaseInfo? {
        guard let json = try? JSONSerialization.jsonObject(with: data),
              let dict = json as? [String: Any],
              let version = dict["tag_name"] as? String,
              let htmlURLString = dict["html_url"] as? String,
              let releaseURL = URL(string: htmlURLString) else {
            return nil
        }

        let rawNotes = (dict["body"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let releaseNotes = (rawNotes?.isEmpty == false) ? rawNotes : nil

        let assets = (dict["assets"] as? [[String: Any]] ?? []).compactMap { assetDict -> ReleaseAsset? in
            guard let name = assetDict["name"] as? String,
                  let downloadURLString = assetDict["browser_download_url"] as? String,
                  let downloadURL = URL(string: downloadURLString) else {
                return nil
            }
            return ReleaseAsset(name: name, downloadURL: downloadURL)
        }

        return ReleaseInfo(version: version, releaseURL: releaseURL, releaseNotes: releaseNotes, assets: assets)
    }

    static func latestDMGAsset(from assets: [ReleaseAsset]) -> ReleaseAsset? {
        assets.first { $0.name.lowercased().hasSuffix(".dmg") }
    }

    static func matchingSHA256URL(for dmgAsset: ReleaseAsset?, in assets: [ReleaseAsset]) -> URL? {
        if let dmgName = dmgAsset?.name.lowercased() {
            if let exact = assets.first(where: {
                let lower = $0.name.lowercased()
                return lower == "\(dmgName).sha256" || lower == "\(dmgName).sha256sum"
            }) {
                return exact.downloadURL
            }
        }
        return assets.first(where: {
            let lower = $0.name.lowercased()
            return lower.hasSuffix(".sha256") || lower.hasSuffix(".sha256sum")
        })?.downloadURL
    }

    static func makePackage(from releaseInfo: ReleaseInfo) -> UpdatePackage {
        let dmgAsset = latestDMGAsset(from: releaseInfo.assets)
        let sha256URL = matchingSHA256URL(for: dmgAsset, in: releaseInfo.assets)
        return UpdatePackage(
            version: releaseInfo.version,
            downloadURL: dmgAsset?.downloadURL,
            sha256URL: sha256URL,
            releaseURL: releaseInfo.releaseURL,
            releaseNotes: releaseInfo.releaseNotes
        )
    }
}

enum CodeSignIdentityInfo: Equatable {
    case signed(teamID: String?, authority: String)
    case adhoc
    case unsigned

    var isSignedIdentity: Bool {
        if case .signed = self { return true }
        return false
    }

    var displayLabel: String {
        switch self {
        case .signed(let teamID, let authority):
            if let teamID, !teamID.isEmpty {
                return "\(authority) (\(teamID))"
            }
            return authority
        case .adhoc:
            return NSLocalizedString("ui_update_sign_adhoc", comment: "")
        case .unsigned:
            return NSLocalizedString("ui_update_sign_unsigned", comment: "")
        }
    }
}

enum AppUpdateInstallState: Equatable {
    case idle
    case downloading(receivedBytes: Int64, totalBytes: Int64)
    case verifyingChecksum
    case extracting
    case confirmingSignatureChange(detail: String)
    case installing
    case failed(String)
    case cancelled
}

enum AppUpdateError: LocalizedError, Equatable {
    case invalidDownloadURL
    case downloadFailed(String)
    case checksumFetchFailed(String)
    case checksumMismatch(expected: String, actual: String)
    case mountFailed(String)
    case appBundleNotFound
    case bundleValidationFailed(String)
    case copyFailed(String)
    case installFailed(String)
    case cancelled

    var errorDescription: String? {
        switch self {
        case .invalidDownloadURL:
            return NSLocalizedString("ui_update_err_invalid_url", comment: "")
        case .downloadFailed(let detail):
            return String(format: NSLocalizedString("ui_update_err_download", comment: ""), detail)
        case .checksumFetchFailed(let detail):
            return String(format: NSLocalizedString("ui_update_err_checksum_fetch", comment: ""), detail)
        case .checksumMismatch:
            return NSLocalizedString("ui_update_err_checksum_mismatch", comment: "")
        case .mountFailed(let detail):
            return String(format: NSLocalizedString("ui_update_err_mount", comment: ""), detail)
        case .appBundleNotFound:
            return NSLocalizedString("ui_update_err_app_not_found", comment: "")
        case .bundleValidationFailed(let detail):
            return String(format: NSLocalizedString("ui_update_err_invalid_bundle", comment: ""), detail)
        case .copyFailed(let detail):
            return String(format: NSLocalizedString("ui_update_err_copy", comment: ""), detail)
        case .installFailed(let detail):
            return String(format: NSLocalizedString("ui_update_err_install", comment: ""), detail)
        case .cancelled:
            return NSLocalizedString("ui_update_cancelled", comment: "")
        }
    }
}

final class AppUpdateInstaller: NSObject, URLSessionDownloadDelegate {
    private let workQueue = DispatchQueue(label: "com.bleunlock.update.installer", qos: .userInitiated)
    private let lock = NSLock()

    private var session: URLSession?
    private var downloadTask: URLSessionDownloadTask?
    private var sha256Task: URLSessionDataTask?
    private var isCancelledFlag = false
    private var stagingDir: URL?
    private var pendingSwapPayload: (stagedAppURL: URL, targetAppURL: URL, backupAppURL: URL, stagingDir: URL)?
    private var expectedSHA256URL: URL?
    private var expectedFilename: String?
    private var onStateChange: ((AppUpdateInstallState) -> Void)?
    private var onReadyToTerminate: (() -> Void)?

    deinit {
        cleanupStagingAndSession()
    }

    // MARK: - Pure Testable Helpers

    private static let allowedDownloadHosts: Set<String> = [
        "github.com",
        "objects.githubusercontent.com",
        "release-assets.githubusercontent.com",
        "github-releases.githubusercontent.com"
    ]

    static func isAllowedDownloadURL(_ url: URL) -> Bool {
        guard let scheme = url.scheme?.lowercased(), scheme == "https" else {
            return false
        }
        guard let host = url.host?.lowercased(), !host.isEmpty else {
            return false
        }
        return allowedDownloadHosts.contains(host)
    }

    static func parseSHA256Text(_ text: String, expectedFilename: String? = nil) -> String? {
        let lines = text
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty && !$0.hasPrefix("#") }

        var firstValidHash: String?
        let targetName = expectedFilename?.lowercased()

        for line in lines {
            let tokens = line.split(whereSeparator: { $0 == " " || $0 == "\t" })
            guard let rawHash = tokens.first else { continue }
            let hash = String(rawHash).lowercased()
            guard isValidSHA256Hex(hash) else { continue }
            if firstValidHash == nil {
                firstValidHash = hash
            }
            if let targetName, tokens.count >= 2 {
                let rawName = tokens.dropFirst().joined(separator: " ")
                    .trimmingCharacters(in: CharacterSet(charactersIn: "* \t"))
                let baseName = URL(fileURLWithPath: rawName).lastPathComponent.lowercased()
                if baseName == targetName {
                    return hash
                }
            }
        }
        return firstValidHash
    }

    static func isValidSHA256Hex(_ value: String) -> Bool {
        guard value.count == 64 else { return false }
        for scalar in value.unicodeScalars {
            let isDigit = scalar.value >= 48 && scalar.value <= 57
            let isLowerHex = scalar.value >= 97 && scalar.value <= 102
            let isUpperHex = scalar.value >= 65 && scalar.value <= 70
            if !(isDigit || isLowerHex || isUpperHex) {
                return false
            }
        }
        return true
    }

    static func sha256Hex(of fileURL: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: fileURL)
        defer { try? handle.close() }

        var context = CC_SHA256_CTX()
        CC_SHA256_Init(&context)

        let chunkSize = 64 * 1024
        while true {
            guard let chunk = try autoreleasepool(invoking: { try handle.read(upToCount: chunkSize) }),
                  !chunk.isEmpty else { break }
            chunk.withUnsafeBytes { rawBuffer in
                if let baseAddress = rawBuffer.baseAddress {
                    _ = CC_SHA256_Update(&context, baseAddress, CC_LONG(chunk.count))
                }
            }
        }

        var digest = [UInt8](repeating: 0, count: Int(CC_SHA256_DIGEST_LENGTH))
        CC_SHA256_Final(&digest, &context)
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    static func resolveInstallDestination(currentBundleURL: URL) -> URL {
        let path = currentBundleURL.path
        if path.hasPrefix("/Volumes/") || path.contains("/AppTranslocation/") {
            return URL(fileURLWithPath: "/Applications/BLEUnlock.app")
        }
        if currentBundleURL.pathExtension.lowercased() == "app" {
            return currentBundleURL
        }
        return URL(fileURLWithPath: "/Applications/BLEUnlock.app")
    }

    static func parseMountPoint(fromHdiutilPlistData data: Data) -> URL? {
        guard let plist = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil),
              let dict = plist as? [String: Any],
              let entities = dict["system-entities"] as? [[String: Any]] else {
            return nil
        }
        for entity in entities {
            if let mountPoint = entity["mount-point"] as? String, !mountPoint.isEmpty {
                return URL(fileURLWithPath: mountPoint, isDirectory: true)
            }
        }
        return nil
    }

    static func validateAppBundle(
        at appURL: URL,
        expectedBundleIdentifiers: Set<String>
    ) throws -> (bundleID: String, version: String) {
        let infoURL = appURL.appendingPathComponent("Contents/Info.plist")
        guard let data = try? Data(contentsOf: infoURL),
              let plist = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil),
              let dict = plist as? [String: Any] else {
            throw AppUpdateError.bundleValidationFailed("Missing or unreadable Info.plist")
        }

        guard let bundleID = dict["CFBundleIdentifier"] as? String, !bundleID.isEmpty else {
            throw AppUpdateError.bundleValidationFailed("Missing CFBundleIdentifier")
        }

        if !expectedBundleIdentifiers.isEmpty && !expectedBundleIdentifiers.contains(bundleID) {
            throw AppUpdateError.bundleValidationFailed("Unexpected bundle ID: \(bundleID)")
        }

        guard let executableName = dict["CFBundleExecutable"] as? String, !executableName.isEmpty else {
            throw AppUpdateError.bundleValidationFailed("Missing CFBundleExecutable")
        }

        let executableURL = appURL
            .appendingPathComponent("Contents/MacOS", isDirectory: true)
            .appendingPathComponent(executableName)
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: executableURL.path, isDirectory: &isDir),
              !isDir.boolValue else {
            throw AppUpdateError.bundleValidationFailed("Missing executable binary")
        }

        let version = (dict["CFBundleShortVersionString"] as? String ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !version.isEmpty else {
            throw AppUpdateError.bundleValidationFailed("Missing CFBundleShortVersionString")
        }

        return (bundleID: bundleID, version: version)
    }

    static func makeApplyScriptContents() -> String {
        return """
        #!/bin/sh
        set -eu

        OLD_PID="$1"
        STAGED_APP="$2"
        TARGET_APP="$3"
        BACKUP_APP="$4"
        STAGING_DIR="$5"

        cleanup() {
            if [ -n "$STAGING_DIR" ] && [ -d "$STAGING_DIR" ]; then
                /bin/rm -rf "$STAGING_DIR" >/dev/null 2>&1 || true
            fi
        }

        restore_backup() {
            if [ -d "$BACKUP_APP" ] && [ ! -e "$TARGET_APP" ]; then
                /bin/mv "$BACKUP_APP" "$TARGET_APP" >/dev/null 2>&1 || /usr/bin/ditto "$BACKUP_APP" "$TARGET_APP" >/dev/null 2>&1 || true
            fi
        }

        # Wait up to 20s for the running BLEUnlock process to exit cleanly.
        i=0
        while [ "$i" -lt 100 ]; do
            if ! /bin/kill -0 "$OLD_PID" >/dev/null 2>&1; then
                break
            fi
            /bin/sleep 0.2
            i=$((i + 1))
        done
        if /bin/kill -0 "$OLD_PID" >/dev/null 2>&1; then
            cleanup
            exit 1
        fi

        TARGET_DIR="$(/usr/bin/dirname "$TARGET_APP")"
        /bin/mkdir -p "$TARGET_DIR"

        if [ -e "$BACKUP_APP" ]; then
            /bin/rm -rf "$BACKUP_APP"
        fi

        if [ -e "$TARGET_APP" ]; then
            if ! /bin/mv "$TARGET_APP" "$BACKUP_APP" 2>/dev/null; then
                /usr/bin/ditto "$TARGET_APP" "$BACKUP_APP"
                /bin/rm -rf "$TARGET_APP"
            fi
        fi

        if ! /bin/mv "$STAGED_APP" "$TARGET_APP" 2>/dev/null; then
            if ! /usr/bin/ditto "$STAGED_APP" "$TARGET_APP"; then
                /bin/rm -rf "$TARGET_APP" >/dev/null 2>&1 || true
                restore_backup
                cleanup
                exit 1
            fi
        fi

        /usr/bin/xattr -dr com.apple.quarantine "$TARGET_APP" >/dev/null 2>&1 || true
        if [ "$(/usr/bin/id -u)" -eq 0 ]; then
            CONSOLE_USER="$(/usr/bin/stat -f %Su /dev/console 2>/dev/null || true)"
            if [ -n "$CONSOLE_USER" ] && [ "$CONSOLE_USER" != "root" ]; then
                CONSOLE_UID="$(/usr/bin/id -u "$CONSOLE_USER" 2>/dev/null || true)"
                if [ -n "$CONSOLE_UID" ]; then
                    /bin/launchctl asuser "$CONSOLE_UID" /usr/bin/open -n "$TARGET_APP" >/dev/null 2>&1 || true
                else
                    /usr/bin/su - "$CONSOLE_USER" -c "/usr/bin/open -n \"$TARGET_APP\"" >/dev/null 2>&1 || true
                fi
            else
                /usr/bin/open -n "$TARGET_APP" >/dev/null 2>&1 || /usr/bin/open "$TARGET_APP" >/dev/null 2>&1 || true
            fi
        else
            /usr/bin/open -n "$TARGET_APP" >/dev/null 2>&1 || /usr/bin/open "$TARGET_APP" >/dev/null 2>&1 || true
        fi
        cleanup
        exit 0
        """
    }

    static func shellSingleQuoted(_ value: String) -> String {
        "'" + value.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    static func parseCodeSignIdentity(from output: String) -> CodeSignIdentityInfo {
        let lower = output.lowercased()
        if lower.contains("code object is not signed at all") {
            return .unsigned
        }
        var teamID: String?
        var authority: String?
        var isAdhoc = false
        for rawLine in output.components(separatedBy: .newlines) {
            let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            if line.hasPrefix("TeamIdentifier=") {
                let value = String(line.dropFirst("TeamIdentifier=".count)).trimmingCharacters(in: .whitespaces)
                if !value.isEmpty && value.lowercased() != "not set" {
                    teamID = value
                }
            } else if authority == nil && line.hasPrefix("Authority=") {
                let value = String(line.dropFirst("Authority=".count)).trimmingCharacters(in: .whitespaces)
                if !value.isEmpty {
                    authority = value
                }
            } else if line.hasPrefix("Signature=adhoc") {
                isAdhoc = true
            }
        }
        if let authority {
            return .signed(teamID: teamID, authority: authority)
        }
        if isAdhoc {
            return .adhoc
        }
        return .unsigned
    }

    /// Returns `true` when replacing `current` with `candidate` is likely to
    /// invalidate macOS TCC (Accessibility) or Keychain ACL approvals.
    static func signatureChangesRequirePermissionReapproval(
        current: CodeSignIdentityInfo,
        candidate: CodeSignIdentityInfo
    ) -> Bool {
        switch (current, candidate) {
        case (.signed(let curTeam, let curAuth), .signed(let newTeam, let newAuth)):
            if let curTeam, let newTeam, !curTeam.isEmpty, !newTeam.isEmpty {
                return curTeam != newTeam
            }
            return curAuth != newAuth
        default:
            return true
        }
    }

    // MARK: - Execution Flow

    func startInstall(
        downloadURL: URL,
        sha256URL: URL?,
        onStateChange: @escaping (AppUpdateInstallState) -> Void,
        onReadyToTerminate: @escaping () -> Void
    ) {
        guard Self.isAllowedDownloadURL(downloadURL) else {
            onStateChange(.failed(AppUpdateError.invalidDownloadURL.localizedDescription))
            return
        }
        if let sha256URL, !Self.isAllowedDownloadURL(sha256URL) {
            onStateChange(.failed(AppUpdateError.invalidDownloadURL.localizedDescription))
            return
        }

        cleanupStagingAndSession()

        lock.lock()
        isCancelledFlag = false
        self.expectedSHA256URL = sha256URL
        self.expectedFilename = downloadURL.lastPathComponent
        self.onStateChange = onStateChange
        self.onReadyToTerminate = onReadyToTerminate
        let staging = FileManager.default.temporaryDirectory
            .appendingPathComponent("BLEUnlock-Update-\(UUID().uuidString)", isDirectory: true)
        self.stagingDir = staging
        lock.unlock()

        do {
            try FileManager.default.createDirectory(at: staging, withIntermediateDirectories: true)
        } catch {
            fail(AppUpdateError.downloadFailed(error.localizedDescription))
            return
        }

        emitState(.downloading(receivedBytes: 0, totalBytes: -1))

        let config = URLSessionConfiguration.ephemeral
        config.requestCachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        config.timeoutIntervalForRequest = 30
        config.timeoutIntervalForResource = 600
        let urlSession = URLSession(configuration: config, delegate: self, delegateQueue: nil)
        let task = urlSession.downloadTask(with: downloadURL)

        lock.lock()
        self.session = urlSession
        self.downloadTask = task
        lock.unlock()

        task.resume()
    }

    func cancel() {
        lock.lock()
        isCancelledFlag = true
        let task = downloadTask
        let shaTask = sha256Task
        let activeSession = session
        let staging = stagingDir
        downloadTask = nil
        sha256Task = nil
        session = nil
        stagingDir = nil
        pendingSwapPayload = nil
        lock.unlock()

        task?.cancel()
        shaTask?.cancel()
        activeSession?.invalidateAndCancel()
        if let staging {
            workQueue.async {
                try? FileManager.default.removeItem(at: staging)
            }
        }
        emitState(.cancelled)
    }

    private func isCancelled() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return isCancelledFlag
    }

    private func emitState(_ state: AppUpdateInstallState) {
        lock.lock()
        let callback = onStateChange
        lock.unlock()
        DispatchQueue.main.async {
            callback?(state)
        }
    }

    private func fail(_ error: Error) {
        if isCancelled() {
            return
        }
        cleanupStagingAndSession()
        let message = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        emitState(.failed(message))
    }

    private func cleanupStagingAndSession() {
        lock.lock()
        let activeSession = session
        let shaTask = sha256Task
        let staging = stagingDir
        downloadTask = nil
        sha256Task = nil
        session = nil
        stagingDir = nil
        pendingSwapPayload = nil
        lock.unlock()

        shaTask?.cancel()
        activeSession?.invalidateAndCancel()
        if let staging {
            workQueue.async {
                try? FileManager.default.removeItem(at: staging)
            }
        }
    }

    // MARK: - URLSessionDownloadDelegate

    func urlSession(
        _ session: URLSession,
        downloadTask: URLSessionDownloadTask,
        didWriteData bytesWritten: Int64,
        totalBytesWritten: Int64,
        totalBytesExpectedToWrite: Int64
    ) {
        guard !isCancelled() else { return }
        emitState(.downloading(receivedBytes: totalBytesWritten, totalBytes: totalBytesExpectedToWrite))
    }

    func urlSession(
        _ session: URLSession,
        downloadTask: URLSessionDownloadTask,
        didFinishDownloadingTo location: URL
    ) {
        guard !isCancelled() else { return }

        if let httpResponse = downloadTask.response as? HTTPURLResponse,
           !(200...299).contains(httpResponse.statusCode) {
            fail(AppUpdateError.downloadFailed("HTTP \(httpResponse.statusCode)"))
            return
        }

        lock.lock()
        let staging = stagingDir
        let shaURL = expectedSHA256URL
        let remoteFileName = expectedFilename ?? "BLEUnlock-update.dmg"
        lock.unlock()

        guard let staging else {
            fail(AppUpdateError.downloadFailed("Missing staging directory"))
            return
        }

        // Always use a fixed local filename inside stagingDir so remote URL path components
        // can never escape stagingDir; retain remoteFileName solely for SHA-256 line matching.
        let dmgURL = staging.appendingPathComponent("BLEUnlock-update.dmg")
        do {
            if FileManager.default.fileExists(atPath: dmgURL.path) {
                try FileManager.default.removeItem(at: dmgURL)
            }
            try FileManager.default.moveItem(at: location, to: dmgURL)
        } catch {
            fail(AppUpdateError.downloadFailed(error.localizedDescription))
            return
        }

        session.finishTasksAndInvalidate()
        lock.lock()
        self.downloadTask = nil
        self.session = nil
        lock.unlock()

        workQueue.async { [weak self] in
            self?.verifyExtractAndInstall(dmgURL: dmgURL, expectedRemoteFilename: remoteFileName, sha256URL: shaURL, stagingDir: staging)
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        guard let error else { return }
        let nsError = error as NSError
        if nsError.domain == NSURLErrorDomain && nsError.code == NSURLErrorCancelled {
            return
        }
        fail(AppUpdateError.downloadFailed(error.localizedDescription))
    }

    // MARK: - Verify, Mount, Extract, Swap & Relaunch

    private func verifyExtractAndInstall(dmgURL: URL, expectedRemoteFilename: String, sha256URL: URL?, stagingDir: URL) {
        do {
            if isCancelled() { throw AppUpdateError.cancelled }

            if let sha256URL {
                emitState(.verifyingChecksum)
                let expectedHash = try fetchExpectedSHA256(from: sha256URL, expectedFilename: expectedRemoteFilename)
                if isCancelled() { throw AppUpdateError.cancelled }
                let actualHash = try Self.sha256Hex(of: dmgURL)
                guard actualHash.caseInsensitiveCompare(expectedHash) == .orderedSame else {
                    throw AppUpdateError.checksumMismatch(expected: expectedHash, actual: actualHash)
                }
            }

            if isCancelled() { throw AppUpdateError.cancelled }
            emitState(.extracting)

            let mountPoint = try attachDMG(at: dmgURL)
            defer {
                detachDMG(at: mountPoint)
                try? FileManager.default.removeItem(at: dmgURL)
            }

            if isCancelled() { throw AppUpdateError.cancelled }

            let mountedAppURL = try locateAppBundle(in: mountPoint)
            var expectedIDs = Set<String>()
            if let currentID = Bundle.main.bundleIdentifier, !currentID.isEmpty {
                expectedIDs.insert(currentID)
            }
            _ = try Self.validateAppBundle(at: mountedAppURL, expectedBundleIdentifiers: expectedIDs)

            if isCancelled() { throw AppUpdateError.cancelled }

            let stagedAppURL = stagingDir.appendingPathComponent("BLEUnlock.app", isDirectory: true)
            if FileManager.default.fileExists(atPath: stagedAppURL.path) {
                try FileManager.default.removeItem(at: stagedAppURL)
            }
            try runDitto(from: mountedAppURL, to: stagedAppURL)
            // Verify cryptographic integrity of the staged app bundle before stripping quarantine.
            try verifyCodeSignature(at: stagedAppURL)
            stripQuarantineBestEffort(at: stagedAppURL)

            if isCancelled() { throw AppUpdateError.cancelled }

            let targetAppURL = Self.resolveInstallDestination(currentBundleURL: Bundle.main.bundleURL)
            let backupAppURL = stagingDir.appendingPathComponent("BLEUnlock-backup.app", isDirectory: true)

            let currentIdentity = inspectCodeSignIdentity(at: Bundle.main.bundleURL)
            let candidateIdentity = inspectCodeSignIdentity(at: stagedAppURL)
            if sha256URL == nil && !candidateIdentity.isSignedIdentity {
                throw AppUpdateError.checksumFetchFailed("Missing SHA-256 checksum for unverified release build")
            }
            if Self.signatureChangesRequirePermissionReapproval(current: currentIdentity, candidate: candidateIdentity) {
                let detail = String(
                    format: NSLocalizedString("ui_update_sign_change_warning", comment: ""),
                    currentIdentity.displayLabel,
                    candidateIdentity.displayLabel
                )
                lock.lock()
                self.pendingSwapPayload = (stagedAppURL, targetAppURL, backupAppURL, stagingDir)
                lock.unlock()
                emitState(.confirmingSignatureChange(detail: detail))
                return
            }

            try finishSwapAndRelaunch(
                stagedAppURL: stagedAppURL,
                targetAppURL: targetAppURL,
                backupAppURL: backupAppURL,
                stagingDir: stagingDir
            )
        } catch AppUpdateError.cancelled {
            cleanupStagingAndSession()
        } catch {
            fail(error)
        }
    }

    func confirmInstallAfterSignatureWarning() {
        lock.lock()
        let payload = pendingSwapPayload
        pendingSwapPayload = nil
        lock.unlock()
        guard let payload else { return }

        workQueue.async { [weak self] in
            guard let self else { return }
            do {
                if self.isCancelled() { throw AppUpdateError.cancelled }
                try self.finishSwapAndRelaunch(
                    stagedAppURL: payload.stagedAppURL,
                    targetAppURL: payload.targetAppURL,
                    backupAppURL: payload.backupAppURL,
                    stagingDir: payload.stagingDir
                )
            } catch AppUpdateError.cancelled {
                self.cleanupStagingAndSession()
            } catch {
                self.fail(error)
            }
        }
    }

    private func finishSwapAndRelaunch(
        stagedAppURL: URL,
        targetAppURL: URL,
        backupAppURL: URL,
        stagingDir: URL
    ) throws {
        emitState(.installing)
        let scriptURL = stagingDir.appendingPathComponent("apply_update.sh")
        try Self.makeApplyScriptContents().write(to: scriptURL, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: scriptURL.path)

        try launchApplyScript(
            scriptURL: scriptURL,
            stagedAppURL: stagedAppURL,
            targetAppURL: targetAppURL,
            backupAppURL: backupAppURL,
            stagingDir: stagingDir
        )

        lock.lock()
        self.stagingDir = nil
        let terminateCallback = onReadyToTerminate
        lock.unlock()

        DispatchQueue.main.async {
            terminateCallback?()
        }
    }

    private func verifyCodeSignature(at appURL: URL) throws {
        let res = try runProcess(
            executable: "/usr/bin/codesign",
            arguments: ["--verify", "--deep", "--strict", appURL.path]
        )
        guard res.status == 0 else {
            let detail = res.stderr.isEmpty ? "codesign verify exit \(res.status)" : res.stderr
            throw AppUpdateError.bundleValidationFailed("Code signature verification failed: \(detail)")
        }
    }

    private func inspectCodeSignIdentity(at appURL: URL) -> CodeSignIdentityInfo {
        guard let res = try? runProcess(
            executable: "/usr/bin/codesign",
            arguments: ["-dv", "--verbose=4", appURL.path]
        ) else {
            return .unsigned
        }
        return Self.parseCodeSignIdentity(from: res.stderr)
    }

    private func fetchExpectedSHA256(from url: URL, expectedFilename: String) throws -> String {
        let semaphore = DispatchSemaphore(value: 0)
        var fetchedData: Data?
        var fetchedResponse: URLResponse?
        var fetchError: Error?

        var request = URLRequest(url: url)
        request.cachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        request.timeoutInterval = 20

        let task = URLSession.shared.dataTask(with: request) { data, response, error in
            fetchedData = data
            fetchedResponse = response
            fetchError = error
            semaphore.signal()
        }
        lock.lock()
        self.sha256Task = task
        lock.unlock()
        defer {
            lock.lock()
            if self.sha256Task === task { self.sha256Task = nil }
            lock.unlock()
        }
        task.resume()
        if semaphore.wait(timeout: .now() + 25) == .timedOut {
            task.cancel()
            throw AppUpdateError.checksumFetchFailed("Timed out")
        }
        if isCancelled() {
            throw AppUpdateError.cancelled
        }
        if let fetchError {
            throw AppUpdateError.checksumFetchFailed(fetchError.localizedDescription)
        }
        if let httpResponse = fetchedResponse as? HTTPURLResponse,
           !(200...299).contains(httpResponse.statusCode) {
            throw AppUpdateError.checksumFetchFailed("HTTP \(httpResponse.statusCode)")
        }
        guard let fetchedData,
              let text = String(data: fetchedData, encoding: .utf8),
              let parsed = Self.parseSHA256Text(text, expectedFilename: expectedFilename) else {
            throw AppUpdateError.checksumFetchFailed("Invalid SHA-256 checksum format")
        }
        return parsed
    }

    private func attachDMG(at dmgURL: URL) throws -> URL {
        let result = try runProcess(
            executable: "/usr/bin/hdiutil",
            arguments: ["attach", dmgURL.path, "-nobrowse", "-readonly", "-plist"]
        )
        guard result.status == 0 else {
            let detail = result.stderr.isEmpty ? "exit \(result.status)" : result.stderr
            throw AppUpdateError.mountFailed(detail)
        }
        guard let mountPoint = Self.parseMountPoint(fromHdiutilPlistData: result.stdoutData) else {
            throw AppUpdateError.mountFailed("Unable to locate mounted volume")
        }
        return mountPoint
    }

    private func detachDMG(at mountPoint: URL) {
        let first = try? runProcess(
            executable: "/usr/bin/hdiutil",
            arguments: ["detach", mountPoint.path, "-quiet"]
        )
        if first?.status != 0 {
            _ = try? runProcess(
                executable: "/usr/bin/hdiutil",
                arguments: ["detach", mountPoint.path, "-force", "-quiet"]
            )
        }
    }

    private func locateAppBundle(in mountPoint: URL) throws -> URL {
        let preferred = mountPoint.appendingPathComponent("BLEUnlock.app", isDirectory: true)
        var isDir: ObjCBool = false
        if FileManager.default.fileExists(atPath: preferred.path, isDirectory: &isDir), isDir.boolValue {
            return preferred
        }

        let items = (try? FileManager.default.contentsOfDirectory(
            at: mountPoint,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        )) ?? []

        if let app = items.first(where: { $0.pathExtension.lowercased() == "app" }) {
            return app
        }
        throw AppUpdateError.appBundleNotFound
    }

    private func runDitto(from source: URL, to destination: URL) throws {
        let result = try runProcess(
            executable: "/usr/bin/ditto",
            arguments: [source.path, destination.path]
        )
        guard result.status == 0 else {
            let detail = result.stderr.isEmpty ? "exit \(result.status)" : result.stderr
            throw AppUpdateError.copyFailed(detail)
        }
    }

    private func stripQuarantineBestEffort(at appURL: URL) {
        _ = try? runProcess(
            executable: "/usr/bin/xattr",
            arguments: ["-dr", "com.apple.quarantine", appURL.path]
        )
    }

    private func launchApplyScript(
        scriptURL: URL,
        stagedAppURL: URL,
        targetAppURL: URL,
        backupAppURL: URL,
        stagingDir: URL
    ) throws {
        let fm = FileManager.default
        let targetParent = targetAppURL.deletingLastPathComponent()
        let parentWritable = fm.isWritableFile(atPath: targetParent.path)
        let targetWritable = !fm.fileExists(atPath: targetAppURL.path) || fm.isWritableFile(atPath: targetAppURL.path)
        let pidString = String(ProcessInfo.processInfo.processIdentifier)

        if parentWritable && targetWritable {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/bin/sh")
            process.arguments = [
                scriptURL.path,
                pidString,
                stagedAppURL.path,
                targetAppURL.path,
                backupAppURL.path,
                stagingDir.path
            ]
            process.standardInput = FileHandle.nullDevice
            process.standardOutput = FileHandle.nullDevice
            process.standardError = FileHandle.nullDevice
            do {
                try process.run()
            } catch {
                throw AppUpdateError.installFailed(error.localizedDescription)
            }
            return
        }

        // Standard user without write permission to /Applications: elevate via macOS admin prompt.
        let pathsToCheck = [scriptURL.path, stagedAppURL.path, targetAppURL.path, backupAppURL.path, stagingDir.path]
        for p in pathsToCheck {
            if p.contains("\n") || p.contains("\r") || p.contains("\0") {
                throw AppUpdateError.installFailed("Unsafe control characters in update path")
            }
        }
        let command = [
            "/bin/sh",
            Self.shellSingleQuoted(scriptURL.path),
            Self.shellSingleQuoted(pidString),
            Self.shellSingleQuoted(stagedAppURL.path),
            Self.shellSingleQuoted(targetAppURL.path),
            Self.shellSingleQuoted(backupAppURL.path),
            Self.shellSingleQuoted(stagingDir.path),
            ">/dev/null 2>&1 &"
        ].joined(separator: " ")

        let escapedForAppleScript = command
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
            .replacingOccurrences(of: "\r", with: "")
            .replacingOccurrences(of: "\n", with: "")
        let appleScript = "do shell script \"\(escapedForAppleScript)\" with administrator privileges"

        let result = try runProcess(
            executable: "/usr/bin/osascript",
            arguments: ["-e", appleScript]
        )
        guard result.status == 0 else {
            let detail = result.stderr.isEmpty ? "exit \(result.status)" : result.stderr
            throw AppUpdateError.installFailed(detail)
        }
    }

    private func runProcess(
        executable: String,
        arguments: [String]
    ) throws -> (status: Int32, stdoutData: Data, stderr: String) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments

        let stdoutPipe = Pipe()
        let stderrPipe = Pipe()
        process.standardOutput = stdoutPipe
        process.standardError = stderrPipe

        try process.run()
        // Drain stdout and stderr concurrently so >64 KB on stderr cannot deadlock waitUntilExit.
        var stdoutData = Data()
        var stderrData = Data()
        let group = DispatchGroup()
        let readQueue = DispatchQueue.global(qos: .utility)
        group.enter()
        readQueue.async {
            stdoutData = (try? stdoutPipe.fileHandleForReading.readToEnd()) ?? Data()
            try? stdoutPipe.fileHandleForReading.close()
            group.leave()
        }
        group.enter()
        readQueue.async {
            stderrData = (try? stderrPipe.fileHandleForReading.readToEnd()) ?? Data()
            try? stderrPipe.fileHandleForReading.close()
            group.leave()
        }
        group.wait()
        process.waitUntilExit()

        let stderr = String(data: stderrData, encoding: .utf8)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return (process.terminationStatus, stdoutData, stderr)
    }
}
