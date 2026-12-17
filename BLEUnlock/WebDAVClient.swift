import Foundation

// MARK: - WebDAV Backup Configuration & Client

struct WebDAVConfig: Codable, Equatable {
    var serverURL: String
    var username: String
    var remoteFileName: String
    var allowInsecureSSL: Bool
    var autoBackupEnabled: Bool
    var keepVersionsCount: Int
    var encryptBackup: Bool
    var excludeSensitiveTokens: Bool
    var lastSyncAt: Date?
    var lastSyncSummary: String?

    init(
        serverURL: String,
        username: String,
        remoteFileName: String,
        allowInsecureSSL: Bool = false,
        autoBackupEnabled: Bool = false,
        keepVersionsCount: Int = 5,
        encryptBackup: Bool = false,
        excludeSensitiveTokens: Bool = false,
        lastSyncAt: Date? = nil,
        lastSyncSummary: String? = nil
    ) {
        self.serverURL = serverURL
        self.username = username
        self.remoteFileName = remoteFileName
        self.allowInsecureSSL = allowInsecureSSL
        self.autoBackupEnabled = autoBackupEnabled
        self.keepVersionsCount = keepVersionsCount
        self.encryptBackup = encryptBackup
        self.excludeSensitiveTokens = excludeSensitiveTokens
        self.lastSyncAt = lastSyncAt
        self.lastSyncSummary = lastSyncSummary
    }

    private enum CodingKeys: String, CodingKey {
        case serverURL, username, remoteFileName, allowInsecureSSL
        case autoBackupEnabled, keepVersionsCount, encryptBackup, excludeSensitiveTokens
        case lastSyncAt, lastSyncSummary
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.serverURL = try c.decodeIfPresent(String.self, forKey: .serverURL) ?? ""
        self.username = try c.decodeIfPresent(String.self, forKey: .username) ?? ""
        self.remoteFileName = try c.decodeIfPresent(String.self, forKey: .remoteFileName) ?? "BLEUnlock-config.json"
        self.allowInsecureSSL = try c.decodeIfPresent(Bool.self, forKey: .allowInsecureSSL) ?? false
        self.autoBackupEnabled = try c.decodeIfPresent(Bool.self, forKey: .autoBackupEnabled) ?? false
        self.keepVersionsCount = try c.decodeIfPresent(Int.self, forKey: .keepVersionsCount) ?? 5
        self.encryptBackup = try c.decodeIfPresent(Bool.self, forKey: .encryptBackup) ?? false
        self.excludeSensitiveTokens = try c.decodeIfPresent(Bool.self, forKey: .excludeSensitiveTokens) ?? false
        self.lastSyncAt = try c.decodeIfPresent(Date.self, forKey: .lastSyncAt)
        self.lastSyncSummary = try c.decodeIfPresent(String.self, forKey: .lastSyncSummary)
    }

    static let defaultConfig = WebDAVConfig(
        serverURL: "",
        username: "",
        remoteFileName: "BLEUnlock-config.json",
        allowInsecureSSL: false,
        autoBackupEnabled: false,
        keepVersionsCount: 5,
        encryptBackup: false,
        excludeSensitiveTokens: false,
        lastSyncAt: nil,
        lastSyncSummary: nil
    )

    var normalizedFileName: String {
        let trimmed = remoteFileName.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? "BLEUnlock-config.json" : trimmed
    }

    /// Resolves the final remote JSON file URL from either a directory URL or a full `.json` URL.
    func resolvedFileURL(fileNameOverride: String? = nil) -> URL? {
        let trimmed = serverURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              let base = URL(string: trimmed),
              let scheme = base.scheme?.lowercased(),
              scheme == "https" || scheme == "http",
              base.host != nil else {
            return nil
        }
        if let overrideName = fileNameOverride, !overrideName.isEmpty {
            let dir = base.pathExtension.lowercased() == "json" ? base.deletingLastPathComponent() : base
            return dir.appendingPathComponent(overrideName)
        }
        if base.pathExtension.lowercased() == "json" {
            return base
        }
        return base.appendingPathComponent(normalizedFileName)
    }

    func resolvedDirectoryURL() -> URL? {
        guard let fileURL = resolvedFileURL() else { return nil }
        return fileURL.deletingLastPathComponent()
    }
}

struct WebDAVVersionItem: Identifiable, Equatable {
    var id: String { fileName }
    let fileName: String
    let isLatest: Bool
    let displayLabel: String
}

enum WebDAVClientError: LocalizedError {
    case invalidURL
    case missingCredentials
    case unauthorized
    case notFound
    case serverStatus(Int, String? = nil)
    case emptyResponse
    case network(String)

    var errorDescription: String? {
        switch self {
        case .invalidURL:
            return "Invalid WebDAV server URL (must start with http:// or https://)."
        case .missingCredentials:
            return "WebDAV username or password is missing."
        case .unauthorized:
            return "Authentication failed (HTTP 401/403). Please verify username and app password."
        case .notFound:
            return "Remote backup file or directory not found (HTTP 404)."
        case .serverStatus(let code, let detail):
            var base = "WebDAV server returned HTTP \(code)."
            if let detail = detail, !detail.isEmpty {
                base += " (\(detail))"
            }
            if code == 500 {
                let hint = NSLocalizedString(
                    "ui_webdav_err_http_500_hint",
                    value: "If you use AList/OpenList with a cloud drive (e.g. Aliyun Drive) and manually deleted the file/folder, refresh that directory in AList/OpenList to clear its cache and retry.",
                    comment: "WebDAV HTTP 500 stale cache diagnostic hint"
                )
                base += "\n" + hint
            }
            return base
        case .emptyResponse:
            return "Remote backup file is empty."
        case .network(let msg):
            return msg
        }
    }
}

final class WebDAVSessionDelegate: NSObject, URLSessionDelegate, URLSessionTaskDelegate {
    let allowInsecureSSL: Bool

    init(allowInsecureSSL: Bool) {
        self.allowInsecureSSL = allowInsecureSSL
    }

    func urlSession(
        _ session: URLSession,
        didReceive challenge: URLAuthenticationChallenge,
        completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void
    ) {
        if allowInsecureSSL,
           challenge.protectionSpace.authenticationMethod == NSURLAuthenticationMethodServerTrust,
           let trust = challenge.protectionSpace.serverTrust {
            completionHandler(.useCredential, URLCredential(trust: trust))
            return
        }
        completionHandler(.performDefaultHandling, nil)
    }

    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping (URLRequest?) -> Void
    ) {
        var redirected = request
        if let orig = task.originalRequest,
           let origURL = orig.url,
           let newURL = request.url,
           origURL.host?.lowercased() == newURL.host?.lowercased(),
           origURL.scheme?.lowercased() == newURL.scheme?.lowercased() {
            if let auth = orig.value(forHTTPHeaderField: "Authorization"),
               redirected.value(forHTTPHeaderField: "Authorization") == nil {
                redirected.setValue(auth, forHTTPHeaderField: "Authorization")
            }
            if response.statusCode == 307 || response.statusCode == 308,
               let method = orig.httpMethod {
                redirected.httpMethod = method
                redirected.httpBody = orig.httpBody
            }
        }
        completionHandler(redirected)
    }
}

enum WebDAVClient {
    private static let strictDelegate = WebDAVSessionDelegate(allowInsecureSSL: false)
    private static let insecureDelegate = WebDAVSessionDelegate(allowInsecureSSL: true)

    private static let strictSession: URLSession = {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = 15
        cfg.timeoutIntervalForResource = 30
        return URLSession(configuration: cfg, delegate: strictDelegate, delegateQueue: nil)
    }()

    private static let insecureSession: URLSession = {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = 15
        cfg.timeoutIntervalForResource = 30
        return URLSession(configuration: cfg, delegate: insecureDelegate, delegateQueue: nil)
    }()

    private static func session(for config: WebDAVConfig) -> URLSession {
        config.allowInsecureSSL ? insecureSession : strictSession
    }

    static func describeNetworkError(_ error: Error, allowInsecureSSL: Bool) -> String {
        let ns = error as NSError
        let streamCode = (ns.userInfo["_kCFStreamErrorCodeKey"] as? Int)
            ?? ((ns.userInfo[NSUnderlyingErrorKey] as? NSError)?.userInfo["_kCFStreamErrorCodeKey"] as? Int)

        if ns.domain == NSURLErrorDomain {
            switch ns.code {
            case NSURLErrorSecureConnectionFailed:
                if streamCode == -9816 {
                    return NSLocalizedString(
                        "ui_webdav_err_ssl_reset",
                        value: "SSL handshake was reset by the server or network (-9816). If this domain works in a browser, it may be hitting SNI reset on a direct route — try routing this domain through your proxy or checking server TLS settings.",
                        comment: "WebDAV SSL handshake reset (-9816) diagnostic hint"
                    )
                }
            case NSURLErrorServerCertificateUntrusted,
                 NSURLErrorServerCertificateHasBadDate,
                 NSURLErrorServerCertificateNotYetValid,
                 NSURLErrorServerCertificateHasUnknownRoot:
                if !allowInsecureSSL {
                    return NSLocalizedString(
                        "ui_webdav_err_ssl_untrusted",
                        value: "Server SSL certificate is not trusted. If you use a self-signed certificate on your NAS/server, enable \"Allow self-signed SSL\" and try again.",
                        comment: "WebDAV untrusted certificate hint"
                    )
                }
            default:
                break
            }
        }
        return error.localizedDescription
    }

    private static func makeRequest(
        url: URL,
        method: String,
        username: String,
        password: String
    ) -> URLRequest {
        var req = URLRequest(url: url)
        req.httpMethod = method
        req.timeoutInterval = 15
        let user = username.trimmingCharacters(in: .whitespacesAndNewlines)
        if !user.isEmpty || !password.isEmpty {
            let token = Data("\(user):\(password)".utf8).base64EncodedString()
            req.setValue("Basic \(token)", forHTTPHeaderField: "Authorization")
        }
        req.setValue("BLEUnlock", forHTTPHeaderField: "User-Agent")
        return req
    }

    static func testConnection(
        config: WebDAVConfig,
        password: String,
        completion: @escaping (Result<Void, WebDAVClientError>) -> Void
    ) {
        guard let dirURL = config.resolvedDirectoryURL() else {
            DispatchQueue.main.async { completion(.failure(.invalidURL)) }
            return
        }
        let activeSession = session(for: config)
        var req = makeRequest(url: dirURL, method: "PROPFIND", username: config.username, password: password)
        req.setValue("0", forHTTPHeaderField: "Depth")

        activeSession.dataTask(with: req) { data, response, error in
            if let error = error {
                let msg = describeNetworkError(error, allowInsecureSSL: config.allowInsecureSSL)
                DispatchQueue.main.async { completion(.failure(.network(msg))) }
                return
            }
            guard let http = response as? HTTPURLResponse else {
                DispatchQueue.main.async { completion(.failure(.network("Invalid server response"))) }
                return
            }
            let code = http.statusCode
            if (200...299).contains(code) {
                DispatchQueue.main.async { completion(.success(())) }
            } else if code == 401 || code == 403 {
                DispatchQueue.main.async { completion(.failure(.unauthorized)) }
            } else if code == 404 {
                // Directory might not exist yet; attempt MKCOL test or report 404 clearly
                var mkcol = makeRequest(url: dirURL, method: "MKCOL", username: config.username, password: password)
                mkcol.timeoutInterval = 15
                activeSession.dataTask(with: mkcol) { _, mkResp, mkErr in
                    if let mkErr = mkErr {
                        let msg = describeNetworkError(mkErr, allowInsecureSSL: config.allowInsecureSSL)
                        DispatchQueue.main.async { completion(.failure(.network(msg))) }
                        return
                    }
                    let mkCode = (mkResp as? HTTPURLResponse)?.statusCode ?? 0
                    if (200...299).contains(mkCode) || mkCode == 405 {
                        DispatchQueue.main.async { completion(.success(())) }
                    } else if mkCode == 401 || mkCode == 403 {
                        DispatchQueue.main.async { completion(.failure(.unauthorized)) }
                    } else {
                        DispatchQueue.main.async { completion(.failure(.notFound)) }
                    }
                }.resume()
            } else if code == 405 {
                // Some WebDAV gateways disallow PROPFIND on root but allow OPTIONS
                let opt = makeRequest(url: dirURL, method: "OPTIONS", username: config.username, password: password)
                activeSession.dataTask(with: opt) { optData, optResp, optErr in
                    if let optErr = optErr {
                        let msg = describeNetworkError(optErr, allowInsecureSSL: config.allowInsecureSSL)
                        DispatchQueue.main.async { completion(.failure(.network(msg))) }
                        return
                    }
                    let optCode = (optResp as? HTTPURLResponse)?.statusCode ?? 0
                    if (200...299).contains(optCode) {
                        DispatchQueue.main.async { completion(.success(())) }
                    } else if optCode == 401 || optCode == 403 {
                        DispatchQueue.main.async { completion(.failure(.unauthorized)) }
                    } else {
                        DispatchQueue.main.async { completion(.failure(.serverStatus(optCode, extractErrorSnippet(from: optData)))) }
                    }
                }.resume()
            } else {
                DispatchQueue.main.async { completion(.failure(.serverStatus(code, extractErrorSnippet(from: data)))) }
            }
        }.resume()
    }

    private static let snapshotDateFormatter: DateFormatter = {
        let df = DateFormatter()
        df.locale = Locale(identifier: "en_US_POSIX")
        df.timeZone = TimeZone.current
        df.dateFormat = "yyyyMMdd-HHmmss"
        return df
    }()

    static func snapshotFileName(baseFileName: String, date: Date = Date()) -> String {
        let base = baseFileName.trimmingCharacters(in: .whitespacesAndNewlines)
        let effective = base.isEmpty ? "BLEUnlock-config.json" : base
        let stamp = snapshotDateFormatter.string(from: date)
        if effective.lowercased().hasSuffix(".json") {
            let stem = String(effective.dropLast(5))
            return "\(stem)-\(stamp).json"
        }
        return "\(effective)-\(stamp).json"
    }

    static func parsePropfindVersionFileNames(xml: String, baseFileName: String) -> [WebDAVVersionItem] {
        let effective = baseFileName.trimmingCharacters(in: .whitespacesAndNewlines)
        let targetBase = effective.isEmpty ? "BLEUnlock-config.json" : effective
        let stem = targetBase.lowercased().hasSuffix(".json") ? String(targetBase.dropLast(5)) : targetBase
        let pattern = #"<(?:[A-Za-z0-9_-]+:)?href[^>]*>([^<]+)</(?:[A-Za-z0-9_-]+:)?href>"#
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else {
            return []
        }
        let nsRange = NSRange(xml.startIndex..<xml.endIndex, in: xml)
        var seen = Set<String>()
        var snapshots: [WebDAVVersionItem] = []
        var latestItem: WebDAVVersionItem? = nil

        for match in regex.matches(in: xml, options: [], range: nsRange) {
            guard match.numberOfRanges >= 2, let r = Range(match.range(at: 1), in: xml) else { continue }
            let rawHref = String(xml[r]).trimmingCharacters(in: .whitespacesAndNewlines)
            let decoded = rawHref.removingPercentEncoding ?? rawHref
            let fileName = (decoded as NSString).lastPathComponent
            guard !fileName.isEmpty, fileName.lowercased().hasSuffix(".json"), seen.insert(fileName).inserted else {
                continue
            }
            if fileName == targetBase {
                latestItem = WebDAVVersionItem(fileName: fileName, isLatest: true, displayLabel: fileName)
            } else if fileName.hasPrefix("\(stem)-") {
                let suffix = String(fileName.dropFirst(stem.count + 1).dropLast(5))
                let label: String
                if suffix.count == 15, suffix.contains("-") {
                    // yyyyMMdd-HHmmss -> yyyy-MM-dd HH:mm:ss
                    let y = suffix.prefix(4)
                    let m = suffix.dropFirst(4).prefix(2)
                    let d = suffix.dropFirst(6).prefix(2)
                    let hh = suffix.dropFirst(9).prefix(2)
                    let mm = suffix.dropFirst(11).prefix(2)
                    let ss = suffix.dropFirst(13).prefix(2)
                    label = "\(y)-\(m)-\(d) \(hh):\(mm):\(ss)"
                } else {
                    label = fileName
                }
                snapshots.append(WebDAVVersionItem(fileName: fileName, isLatest: false, displayLabel: label))
            }
        }
        snapshots.sort { $0.fileName > $1.fileName }
        if let latest = latestItem {
            return [latest] + snapshots
        }
        return snapshots
    }

    static func listVersions(
        config: WebDAVConfig,
        password: String,
        completion: @escaping (Result<[WebDAVVersionItem], WebDAVClientError>) -> Void
    ) {
        guard let dirURL = config.resolvedDirectoryURL() else {
            DispatchQueue.main.async { completion(.failure(.invalidURL)) }
            return
        }
        let activeSession = session(for: config)
        var req = makeRequest(url: dirURL, method: "PROPFIND", username: config.username, password: password)
        req.setValue("1", forHTTPHeaderField: "Depth")

        activeSession.dataTask(with: req) { data, response, error in
            if let error = error {
                let msg = describeNetworkError(error, allowInsecureSSL: config.allowInsecureSSL)
                DispatchQueue.main.async { completion(.failure(.network(msg))) }
                return
            }
            guard let http = response as? HTTPURLResponse else {
                DispatchQueue.main.async { completion(.failure(.network("Invalid server response"))) }
                return
            }
            let code = http.statusCode
            if (200...299).contains(code) {
                let xml = data.flatMap { String(data: $0, encoding: .utf8) } ?? ""
                let baseName = config.resolvedFileURL()?.lastPathComponent ?? config.normalizedFileName
                let items = parsePropfindVersionFileNames(xml: xml, baseFileName: baseName)
                DispatchQueue.main.async { completion(.success(items)) }
            } else if code == 401 || code == 403 {
                DispatchQueue.main.async { completion(.failure(.unauthorized)) }
            } else if code == 404 {
                DispatchQueue.main.async { completion(.success([])) }
            } else {
                DispatchQueue.main.async { completion(.failure(.serverStatus(code, extractErrorSnippet(from: data)))) }
            }
        }.resume()
    }

    static func delete(
        fileName: String,
        config: WebDAVConfig,
        password: String,
        completion: @escaping (Result<Void, WebDAVClientError>) -> Void
    ) {
        guard let fileURL = config.resolvedFileURL(fileNameOverride: fileName) else {
            DispatchQueue.main.async { completion(.failure(.invalidURL)) }
            return
        }
        let activeSession = session(for: config)
        let req = makeRequest(url: fileURL, method: "DELETE", username: config.username, password: password)
        activeSession.dataTask(with: req) { data, response, error in
            if let error = error {
                let msg = describeNetworkError(error, allowInsecureSSL: config.allowInsecureSSL)
                DispatchQueue.main.async { completion(.failure(.network(msg))) }
                return
            }
            let code = (response as? HTTPURLResponse)?.statusCode ?? 0
            if (200...299).contains(code) || code == 404 {
                DispatchQueue.main.async { completion(.success(())) }
            } else {
                DispatchQueue.main.async { completion(.failure(.serverStatus(code, extractErrorSnippet(from: data)))) }
            }
        }.resume()
    }

    private static func extractErrorSnippet(from data: Data?) -> String? {
        guard let data = data, !data.isEmpty,
              let raw = String(data: data.prefix(512), encoding: .utf8) else {
            return nil
        }
        // Strip basic HTML/XML tags if the WebDAV server returned an error page
        let noTags = raw.replacingOccurrences(of: "<[^>]+>", with: " ", options: .regularExpression)
        let compact = noTags
            .components(separatedBy: .whitespacesAndNewlines)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
        guard !compact.isEmpty else { return nil }
        return compact.count > 160 ? String(compact.prefix(160)) + "…" : compact
    }

    static func upload(
        data: Data,
        fileNameOverride: String? = nil,
        config: WebDAVConfig,
        password: String,
        completion: @escaping (Result<Void, WebDAVClientError>) -> Void
    ) {
        guard let fileURL = config.resolvedFileURL(fileNameOverride: fileNameOverride),
              let dirURL = config.resolvedDirectoryURL() else {
            DispatchQueue.main.async { completion(.failure(.invalidURL)) }
            return
        }
        let activeSession = session(for: config)

        func performPut(allowRecoveryRetry: Bool) {
            var req = makeRequest(url: fileURL, method: "PUT", username: config.username, password: password)
            req.setValue("application/json; charset=utf-8", forHTTPHeaderField: "Content-Type")
            req.setValue("\(data.count)", forHTTPHeaderField: "Content-Length")
            req.httpBody = data

            activeSession.dataTask(with: req) { respData, response, error in
                if let error = error {
                    let msg = describeNetworkError(error, allowInsecureSSL: config.allowInsecureSSL)
                    DispatchQueue.main.async { completion(.failure(.network(msg))) }
                    return
                }
                guard let http = response as? HTTPURLResponse else {
                    DispatchQueue.main.async { completion(.failure(.network("Invalid server response"))) }
                    return
                }
                let code = http.statusCode
                if (200...299).contains(code) {
                    DispatchQueue.main.async { completion(.success(())) }
                } else if code == 401 || code == 403 {
                    DispatchQueue.main.async { completion(.failure(.unauthorized)) }
                } else if (code == 404 || code == 409) && allowRecoveryRetry {
                    let mkcol = makeRequest(url: dirURL, method: "MKCOL", username: config.username, password: password)
                    activeSession.dataTask(with: mkcol) { _, _, _ in
                        performPut(allowRecoveryRetry: false)
                    }.resume()
                } else if code == 500 && allowRecoveryRetry {
                    // AList/OpenList mounted on cloud drives (e.g. Aliyun Drive) can return HTTP 500 on PUT
                    // when a file or folder was manually deleted and the server's directory cache is stale.
                    // Attempt DELETE (evicts stale file entry) + MKCOL (ensures folder exists) then retry PUT once.
                    let del = makeRequest(url: fileURL, method: "DELETE", username: config.username, password: password)
                    activeSession.dataTask(with: del) { _, _, _ in
                        let mkcol = makeRequest(url: dirURL, method: "MKCOL", username: config.username, password: password)
                        activeSession.dataTask(with: mkcol) { _, _, _ in
                            performPut(allowRecoveryRetry: false)
                        }.resume()
                    }.resume()
                } else if code == 404 {
                    DispatchQueue.main.async { completion(.failure(.notFound)) }
                } else {
                    let snippet = extractErrorSnippet(from: respData)
                    DispatchQueue.main.async { completion(.failure(.serverStatus(code, snippet))) }
                }
            }.resume()
        }

        performPut(allowRecoveryRetry: true)
    }

    static func download(
        fileNameOverride: String? = nil,
        config: WebDAVConfig,
        password: String,
        completion: @escaping (Result<Data, WebDAVClientError>) -> Void
    ) {
        guard let fileURL = config.resolvedFileURL(fileNameOverride: fileNameOverride) else {
            DispatchQueue.main.async { completion(.failure(.invalidURL)) }
            return
        }
        let activeSession = session(for: config)
        let req = makeRequest(url: fileURL, method: "GET", username: config.username, password: password)
        activeSession.dataTask(with: req) { data, response, error in
            if let error = error {
                let msg = describeNetworkError(error, allowInsecureSSL: config.allowInsecureSSL)
                DispatchQueue.main.async { completion(.failure(.network(msg))) }
                return
            }
            guard let http = response as? HTTPURLResponse else {
                DispatchQueue.main.async { completion(.failure(.network("Invalid server response"))) }
                return
            }
            let code = http.statusCode
            if (200...299).contains(code) {
                guard let data = data, !data.isEmpty else {
                    DispatchQueue.main.async { completion(.failure(.emptyResponse)) }
                    return
                }
                DispatchQueue.main.async { completion(.success(data)) }
            } else if code == 401 || code == 403 {
                DispatchQueue.main.async { completion(.failure(.unauthorized)) }
            } else if code == 404 {
                DispatchQueue.main.async { completion(.failure(.notFound)) }
            } else {
                DispatchQueue.main.async { completion(.failure(.serverStatus(code, extractErrorSnippet(from: data)))) }
            }
        }.resume()
    }
}

