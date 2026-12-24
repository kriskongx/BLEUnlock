import Foundation
import CommonCrypto

// MARK: - Event Push Notifications (Bark, Telegram, Feishu, DingTalk, WeCom, PushDeer, ntfy, Webhook)

enum NotificationProviderKind: String, Codable, CaseIterable, Identifiable {
    case bark
    case telegram
    case feishu
    case dingtalk
    case wecom
    case pushdeer
    case ntfy
    case webhook

    var id: String { rawValue }

    var symbolName: String {
        switch self {
        case .bark: return "bell.badge.fill"
        case .telegram: return "paperplane.fill"
        case .feishu: return "bubble.left.and.bubble.right.fill"
        case .dingtalk: return "bolt.horizontal.circle.fill"
        case .wecom: return "building.2.fill"
        case .pushdeer: return "antenna.radiowaves.left.and.right"
        case .ntfy: return "megaphone.fill"
        case .webhook: return "network"
        }
    }

    var defaultDisplayName: String {
        switch self {
        case .bark: return "Bark"
        case .telegram: return "Telegram Bot"
        case .feishu: return NSLocalizedString("ui_notif_provider_feishu", value: "Feishu Bot", comment: "")
        case .dingtalk: return NSLocalizedString("ui_notif_provider_dingtalk", value: "DingTalk Bot", comment: "")
        case .wecom: return NSLocalizedString("ui_notif_provider_wecom", value: "WeCom Bot", comment: "")
        case .pushdeer: return "PushDeer"
        case .ntfy: return "ntfy"
        case .webhook: return NSLocalizedString("ui_notif_provider_webhook", value: "Webhook", comment: "")
        }
    }

    var defaultEndpointURL: String {
        switch self {
        case .bark: return "https://api.day.app/"
        case .telegram: return "https://api.telegram.org"
        case .feishu: return ""
        case .dingtalk: return ""
        case .wecom: return ""
        case .pushdeer: return "https://api2.pushdeer.com/message/push"
        case .ntfy: return "https://ntfy.sh/"
        case .webhook: return ""
        }
    }
}

struct EventNotificationChannel: Codable, Identifiable, Equatable {
    var id: UUID
    var name: String
    var provider: NotificationProviderKind
    var enabled: Bool
    var endpointURL: String
    var tokenOrKey: String
    var chatIDOrTarget: String
    var triggers: Set<ScriptTriggerEvent>
    var allowInsecureSSL: Bool
    // Bark advanced options
    var barkSound: String
    var barkLevel: String // "" / "auto" / "active" / "timeSensitive" / "passive"
    var barkIcon: String
    var barkArchive: Bool

    init(
        id: UUID = UUID(),
        name: String,
        provider: NotificationProviderKind,
        enabled: Bool = true,
        endpointURL: String = "",
        tokenOrKey: String = "",
        chatIDOrTarget: String = "",
        triggers: Set<ScriptTriggerEvent> = ScriptTriggerEvent.allSet,
        allowInsecureSSL: Bool = false,
        barkSound: String = "",
        barkLevel: String = "auto",
        barkIcon: String = "",
        barkArchive: Bool = false
    ) {
        self.id = id
        self.name = name
        self.provider = provider
        self.enabled = enabled
        self.endpointURL = endpointURL
        self.tokenOrKey = tokenOrKey
        self.chatIDOrTarget = chatIDOrTarget
        self.triggers = triggers
        self.allowInsecureSSL = allowInsecureSSL
        self.barkSound = barkSound
        self.barkLevel = barkLevel
        self.barkIcon = barkIcon
        self.barkArchive = barkArchive
    }

    enum CodingKeys: String, CodingKey {
        case id, name, provider, enabled, endpointURL, tokenOrKey, chatIDOrTarget, triggers, allowInsecureSSL
        case barkSound, barkLevel, barkIcon, barkArchive
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        provider = try c.decodeIfPresent(NotificationProviderKind.self, forKey: .provider) ?? .bark
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? provider.defaultDisplayName
        enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? true
        endpointURL = try c.decodeIfPresent(String.self, forKey: .endpointURL) ?? ""
        tokenOrKey = try c.decodeIfPresent(String.self, forKey: .tokenOrKey) ?? ""
        chatIDOrTarget = try c.decodeIfPresent(String.self, forKey: .chatIDOrTarget) ?? ""
        triggers = try c.decodeIfPresent(Set<ScriptTriggerEvent>.self, forKey: .triggers) ?? ScriptTriggerEvent.allSet
        allowInsecureSSL = try c.decodeIfPresent(Bool.self, forKey: .allowInsecureSSL) ?? false
        barkSound = try c.decodeIfPresent(String.self, forKey: .barkSound) ?? ""
        barkLevel = try c.decodeIfPresent(String.self, forKey: .barkLevel) ?? "auto"
        barkIcon = try c.decodeIfPresent(String.self, forKey: .barkIcon) ?? ""
        barkArchive = try c.decodeIfPresent(Bool.self, forKey: .barkArchive) ?? false
    }

    var effectiveDisplayName: String {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? provider.defaultDisplayName : trimmed
    }

    func redactedForBackup() -> EventNotificationChannel {
        var copy = self
        copy.tokenOrKey = ""
        let trimmed = copy.endpointURL.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty {
            if let comps = URLComponents(string: trimmed), let host = comps.host, let scheme = comps.scheme {
                let portPart = comps.port.map { ":\($0)" } ?? ""
                copy.endpointURL = "\(scheme)://\(host)\(portPart)/<redacted>"
            } else {
                copy.endpointURL = "<redacted>"
            }
        }
        return copy
    }
}

struct EventNotificationPayload: Equatable {
    let event: String
    let title: String
    let body: String
    let deviceName: String
    let deviceID: String
    let rssi: Int?
    let hostName: String
    let timestampISO8601: String
}

enum EventNotificationError: LocalizedError {
    case invalidConfig(String)
    case serverStatus(Int, String?)
    case network(String)

    var errorDescription: String? {
        switch self {
        case .invalidConfig(let msg):
            return msg
        case .serverStatus(let code, let snippet):
            if let snippet = snippet, !snippet.isEmpty {
                return "HTTP \(code): \(snippet)"
            }
            return "HTTP \(code)"
        case .network(let msg):
            return msg
        }
    }
}

enum EventNotificationClient {
    private static let strictDelegate = WebDAVSessionDelegate(allowInsecureSSL: false)
    private static let insecureDelegate = WebDAVSessionDelegate(allowInsecureSSL: true)

    private static let strictSession: URLSession = {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = 12
        cfg.timeoutIntervalForResource = 20
        return URLSession(configuration: cfg, delegate: strictDelegate, delegateQueue: nil)
    }()

    private static let insecureSession: URLSession = {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = 12
        cfg.timeoutIntervalForResource = 20
        return URLSession(configuration: cfg, delegate: insecureDelegate, delegateQueue: nil)
    }()

    private static func validHTTPURL(_ raw: String) -> URL? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              let url = URL(string: trimmed),
              let scheme = url.scheme?.lowercased(),
              scheme == "https" || scheme == "http",
              url.host != nil else {
            return nil
        }
        return url
    }

    static func buildRequest(
        for channel: EventNotificationChannel,
        payload: EventNotificationPayload
    ) -> Result<URLRequest, EventNotificationError> {
        let endpoint = channel.endpointURL.trimmingCharacters(in: .whitespacesAndNewlines)
        let token = channel.tokenOrKey.trimmingCharacters(in: .whitespacesAndNewlines)
        let target = channel.chatIDOrTarget.trimmingCharacters(in: .whitespacesAndNewlines)

        func jsonRequest(url: URL, dict: [String: Any], authHeader: String? = nil) -> Result<URLRequest, EventNotificationError> {
            guard let bodyData = try? JSONSerialization.data(withJSONObject: dict, options: []) else {
                return .failure(.invalidConfig("Failed to encode JSON payload."))
            }
            var req = URLRequest(url: url)
            req.httpMethod = "POST"
            req.timeoutInterval = 12
            req.setValue("application/json; charset=utf-8", forHTTPHeaderField: "Content-Type")
            req.setValue("BLEUnlock", forHTTPHeaderField: "User-Agent")
            if let auth = authHeader, !auth.isEmpty {
                req.setValue(auth, forHTTPHeaderField: "Authorization")
            }
            req.httpBody = bodyData
            return .success(req)
        }

        func hmacSHA256Base64(key: Data, message: Data) -> String {
            var mac = [UInt8](repeating: 0, count: Int(CC_SHA256_DIGEST_LENGTH))
            key.withUnsafeBytes { keyPtr in
                message.withUnsafeBytes { msgPtr in
                    CCHmac(
                        CCHmacAlgorithm(kCCHmacAlgSHA256),
                        keyPtr.baseAddress, key.count,
                        msgPtr.baseAddress, message.count,
                        &mac
                    )
                }
            }
            return Data(mac).base64EncodedString()
        }

        switch channel.provider {
        case .bark:
            guard var url = validHTTPURL(endpoint) else {
                return .failure(.invalidConfig("Invalid Bark URL (e.g. https://api.day.app/YOUR_KEY)."))
            }
            let group = target.isEmpty ? "BLEUnlock" : target
            var barkBody: [String: Any] = [
                "title": payload.title,
                "body": payload.body,
                "group": group
            ]
            let sound = channel.barkSound.trimmingCharacters(in: .whitespacesAndNewlines)
            if !sound.isEmpty {
                barkBody["sound"] = sound
            }
            let level = channel.barkLevel.trimmingCharacters(in: .whitespacesAndNewlines)
            if level == "auto" {
                if payload.event == "intruded" || payload.event == "script_failed" || payload.event == "power_unplugged" {
                    barkBody["level"] = "timeSensitive"
                }
            } else if !level.isEmpty {
                barkBody["level"] = level
            }
            let icon = channel.barkIcon.trimmingCharacters(in: .whitespacesAndNewlines)
            if !icon.isEmpty {
                barkBody["icon"] = icon
            }
            if channel.barkArchive {
                barkBody["isArchive"] = "1"
            }
            let lowerPath = url.path.lowercased()
            if lowerPath.hasSuffix("/push") {
                guard !token.isEmpty else {
                    return .failure(.invalidConfig("Bark /push endpoint requires a Device Key."))
                }
                barkBody["device_key"] = token
                return jsonRequest(url: url, dict: barkBody)
            }
            if (url.path.isEmpty || url.path == "/") {
                guard !token.isEmpty else {
                    return .failure(.invalidConfig("Please include your Bark Device Key in the URL or Key field."))
                }
                url = url.appendingPathComponent(token)
            }
            return jsonRequest(url: url, dict: barkBody)

        case .telegram:
            let baseStr = endpoint.isEmpty ? "https://api.telegram.org" : endpoint
            guard let base = validHTTPURL(baseStr) else {
                return .failure(.invalidConfig("Invalid Telegram API URL."))
            }
            guard !token.isEmpty else {
                return .failure(.invalidConfig("Telegram Bot Token is required."))
            }
            guard !target.isEmpty else {
                return .failure(.invalidConfig("Telegram Chat ID is required."))
            }
            let url = base
                .appendingPathComponent("bot\(token)")
                .appendingPathComponent("sendMessage")
            return jsonRequest(url: url, dict: [
                "chat_id": target,
                "text": "\(payload.title)\n\(payload.body)"
            ])

        case .feishu:
            guard let url = validHTTPURL(endpoint) else {
                return .failure(.invalidConfig("Invalid Feishu Webhook URL."))
            }
            var body: [String: Any] = [
                "msg_type": "text",
                "content": ["text": "\(payload.title)\n\(payload.body)"]
            ]
            if !token.isEmpty {
                let ts = Int64(Date().timeIntervalSince1970)
                let keyStr = "\(ts)\n\(token)"
                let sign = hmacSHA256Base64(key: Data(keyStr.utf8), message: Data())
                body["timestamp"] = String(ts)
                body["sign"] = sign
            }
            return jsonRequest(url: url, dict: body)

        case .dingtalk:
            guard var url = validHTTPURL(endpoint) else {
                return .failure(.invalidConfig("Invalid DingTalk Webhook URL."))
            }
            if !token.isEmpty, var comps = URLComponents(url: url, resolvingAgainstBaseURL: false) {
                let ts = Int64(Date().timeIntervalSince1970 * 1000)
                let stringToSign = "\(ts)\n\(token)"
                let sign = hmacSHA256Base64(key: Data(token.utf8), message: Data(stringToSign.utf8))
                // URLQueryItem does not percent-encode '+', '/', '=' in Base64, which DingTalk
                // decodes as space and rejects (~49% of signatures). Encode strictly via percentEncodedQuery.
                let strictQueryValue = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-._~"))
                let encodedSign = sign.addingPercentEncoding(withAllowedCharacters: strictQueryValue) ?? sign
                let existingPairs = (comps.percentEncodedQuery ?? "")
                    .split(separator: "&")
                    .map(String.init)
                    .filter { !$0.hasPrefix("timestamp=") && !$0.hasPrefix("sign=") }
                comps.percentEncodedQuery = (existingPairs + ["timestamp=\(ts)", "sign=\(encodedSign)"])
                    .joined(separator: "&")
                if let signedURL = comps.url {
                    url = signedURL
                }
            }
            return jsonRequest(url: url, dict: [
                "msgtype": "text",
                "text": ["content": "\(payload.title)\n\(payload.body)"]
            ])

        case .wecom:
            guard let url = validHTTPURL(endpoint) else {
                return .failure(.invalidConfig("Invalid WeCom Webhook URL."))
            }
            return jsonRequest(url: url, dict: [
                "msgtype": "text",
                "text": ["content": "\(payload.title)\n\(payload.body)"]
            ])

        case .pushdeer:
            let urlStr = endpoint.isEmpty ? "https://api2.pushdeer.com/message/push" : endpoint
            guard let url = validHTTPURL(urlStr) else {
                return .failure(.invalidConfig("Invalid PushDeer URL."))
            }
            guard !token.isEmpty else {
                return .failure(.invalidConfig("PushDeer PushKey is required."))
            }
            return jsonRequest(url: url, dict: [
                "pushkey": token,
                "text": payload.title,
                "desp": payload.body,
                "type": "markdown"
            ])

        case .ntfy:
            guard let url = validHTTPURL(endpoint), !url.path.isEmpty, url.path != "/" else {
                return .failure(.invalidConfig("Invalid ntfy topic URL (e.g. https://ntfy.sh/your-topic)."))
            }
            var req = URLRequest(url: url)
            req.httpMethod = "POST"
            req.timeoutInterval = 12
            req.setValue("text/plain; charset=utf-8", forHTTPHeaderField: "Content-Type")
            req.setValue("BLEUnlock", forHTTPHeaderField: "Title")
            req.setValue("BLEUnlock", forHTTPHeaderField: "User-Agent")
            if !token.isEmpty {
                let auth = (token.lowercased().hasPrefix("bearer ") || token.lowercased().hasPrefix("basic "))
                    ? token
                    : "Bearer \(token)"
                req.setValue(auth, forHTTPHeaderField: "Authorization")
            }
            req.httpBody = Data("\(payload.title)\n\(payload.body)".utf8)
            return .success(req)

        case .webhook:
            guard let url = validHTTPURL(endpoint) else {
                return .failure(.invalidConfig("Invalid Webhook URL (must start with http:// or https://)."))
            }
            var dict: [String: Any] = [
                "app": "BLEUnlock",
                "event": payload.event,
                "title": payload.title,
                "body": payload.body,
                "device": payload.deviceName,
                "device_id": payload.deviceID,
                "host": payload.hostName,
                "timestamp": payload.timestampISO8601
            ]
            if let rssi = payload.rssi {
                dict["rssi"] = rssi
            }
            let authHeader: String?
            if token.isEmpty {
                authHeader = nil
            } else if token.lowercased().hasPrefix("bearer ") || token.lowercased().hasPrefix("basic ") {
                authHeader = token
            } else {
                authHeader = "Bearer \(token)"
            }
            return jsonRequest(url: url, dict: dict, authHeader: authHeader)
        }
    }

    /// Checks provider-specific JSON error envelopes returned with HTTP 200.
    static func providerAPIError(for provider: NotificationProviderKind, data: Data?) -> String? {
        guard let data, !data.isEmpty,
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return nil
        }
        switch provider {
        case .dingtalk, .wecom:
            if let errcode = json["errcode"] as? Int, errcode != 0 {
                let msg = (json["errmsg"] as? String) ?? "errcode \(errcode)"
                return "\(msg) (errcode=\(errcode))"
            }
        case .feishu:
            if let code = json["code"] as? Int, code != 0 {
                let msg = (json["msg"] as? String) ?? "code \(code)"
                return "\(msg) (code=\(code))"
            }
            if let statusCode = json["StatusCode"] as? Int, statusCode != 0 {
                let msg = (json["StatusMessage"] as? String) ?? "StatusCode \(statusCode)"
                return "\(msg) (code=\(statusCode))"
            }
        case .pushdeer:
            if let code = json["code"] as? Int, code != 0 {
                let msg = (json["error"] as? String) ?? "code \(code)"
                return "\(msg) (code=\(code))"
            }
        case .bark:
            if let code = json["code"] as? Int, code != 200 {
                let msg = (json["message"] as? String) ?? "code \(code)"
                return "\(msg) (code=\(code))"
            }
        case .telegram:
            if let ok = json["ok"] as? Bool, !ok {
                return (json["description"] as? String) ?? "Telegram API error"
            }
        case .ntfy, .webhook:
            break
        }
        return nil
    }

    static func send(
        channel: EventNotificationChannel,
        payload: EventNotificationPayload,
        completion: @escaping (Result<Int, EventNotificationError>) -> Void
    ) {
        let req: URLRequest
        switch buildRequest(for: channel, payload: payload) {
        case .success(let built):
            req = built
        case .failure(let err):
            DispatchQueue.main.async { completion(.failure(err)) }
            return
        }

        let session = channel.allowInsecureSSL ? insecureSession : strictSession
        session.dataTask(with: req) { data, response, error in
            if let error = error {
                let msg = WebDAVClient.describeNetworkError(error, allowInsecureSSL: channel.allowInsecureSSL)
                DispatchQueue.main.async { completion(.failure(.network(msg))) }
                return
            }
            guard let http = response as? HTTPURLResponse else {
                DispatchQueue.main.async { completion(.failure(.network("Invalid server response"))) }
                return
            }
            let code = http.statusCode
            let snippet = data.flatMap { String(data: $0.prefix(160), encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) }
            if (200...299).contains(code) {
                if let apiErr = providerAPIError(for: channel.provider, data: data) {
                    DispatchQueue.main.async { completion(.failure(.serverStatus(code, apiErr))) }
                } else {
                    DispatchQueue.main.async { completion(.success(code)) }
                }
            } else {
                DispatchQueue.main.async { completion(.failure(.serverStatus(code, snippet))) }
            }
        }.resume()
    }

    /// Sends a security photo attachment on providers that natively support direct image upload
    /// (Telegram `sendPhoto`, WeCom `image`, ntfy binary PUT). Returns `false` synchronously if the
    /// channel does not support direct image uploads (caller should send a regular text alert).
    @discardableResult
    static func sendPhotoIfSupported(
        channel: EventNotificationChannel,
        caption: String,
        jpegData: Data,
        completion: @escaping (Result<Int, EventNotificationError>) -> Void
    ) -> Bool {
        let endpoint = channel.endpointURL.trimmingCharacters(in: .whitespacesAndNewlines)
        let token = channel.tokenOrKey.trimmingCharacters(in: .whitespacesAndNewlines)
        let extra = channel.chatIDOrTarget.trimmingCharacters(in: .whitespacesAndNewlines)

        let request: URLRequest
        switch channel.provider {
        case .telegram:
            guard !token.isEmpty, !extra.isEmpty else { return false }
            let base = endpoint.isEmpty ? "https://api.telegram.org" : endpoint.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            guard let url = validHTTPURL("\(base)/bot\(token)/sendPhoto") else { return false }
            let boundary = "BLEUnlockBoundary-\(UUID().uuidString)"
            var body = Data()
            func appendField(_ name: String, _ value: String) {
                body.append(Data("--\(boundary)\r\n".utf8))
                body.append(Data("Content-Disposition: form-data; name=\"\(name)\"\r\n\r\n".utf8))
                body.append(Data("\(value)\r\n".utf8))
            }
            appendField("chat_id", extra)
            appendField("caption", String(caption.prefix(900)))
            body.append(Data("--\(boundary)\r\n".utf8))
            body.append(Data("Content-Disposition: form-data; name=\"photo\"; filename=\"intruder.jpg\"\r\n".utf8))
            body.append(Data("Content-Type: image/jpeg\r\n\r\n".utf8))
            body.append(jpegData)
            body.append(Data("\r\n--\(boundary)--\r\n".utf8))
            var req = URLRequest(url: url)
            req.httpMethod = "POST"
            req.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
            req.httpBody = body
            request = req

        case .wecom:
            // WeCom webhook image message limit is 2 MiB before base64
            guard jpegData.count <= 2_000_000 else { return false }
            let urlStr: String
            if endpoint.lowercased().hasPrefix("http://") || endpoint.lowercased().hasPrefix("https://") {
                urlStr = endpoint
            } else if !token.isEmpty {
                urlStr = "https://qyapi.weixin.qq.com/cgi-bin/webhook/send?key=\(token)"
            } else {
                return false
            }
            guard let url = URL(string: urlStr) else { return false }
            let dict: [String: Any] = [
                "msgtype": "image",
                "image": [
                    "base64": jpegData.base64EncodedString(),
                    "md5": PureMD5.hexDigest(of: jpegData),
                ],
            ]
            guard let data = try? JSONSerialization.data(withJSONObject: dict) else { return false }
            var req = URLRequest(url: url)
            req.httpMethod = "POST"
            req.setValue("application/json; charset=utf-8", forHTTPHeaderField: "Content-Type")
            req.httpBody = data
            request = req

        case .ntfy:
            // Standard ntfy channels store the full topic URL in `endpointURL`;
            // only append `extra` when `endpointURL` has no topic path.
            let ntfyURL: URL?
            if let parsed = validHTTPURL(endpoint), !parsed.path.isEmpty, parsed.path != "/" {
                ntfyURL = parsed
            } else if !extra.isEmpty {
                let base = (endpoint.isEmpty ? "https://ntfy.sh" : endpoint).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
                ntfyURL = validHTTPURL("\(base)/\(extra)")
            } else {
                ntfyURL = nil
            }
            guard let url = ntfyURL else { return false }
            var req = URLRequest(url: url)
            req.httpMethod = "PUT"
            req.httpBody = jpegData
            req.setValue("intruder.jpg", forHTTPHeaderField: "Filename")
            req.setValue("5", forHTTPHeaderField: "Priority")
            let normalizedCaption = caption
                .replacingOccurrences(of: "\r", with: " ")
                .replacingOccurrences(of: "\n", with: " ")
                .replacingOccurrences(of: "·", with: "-")
            let asciiSafe = String(normalizedCaption.unicodeScalars.filter { $0.isASCII && $0.value >= 32 })
                .trimmingCharacters(in: .whitespaces)
            let finalHeader = asciiSafe.isEmpty ? "BLEUnlock security alert" : String(asciiSafe.prefix(180))
            req.setValue(finalHeader, forHTTPHeaderField: "Message")
            if !token.isEmpty {
                if token.lowercased().hasPrefix("bearer ") || token.lowercased().hasPrefix("basic ") {
                    req.setValue(token, forHTTPHeaderField: "Authorization")
                } else {
                    req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
                }
            }
            request = req

        default:
            return false
        }

        let session = channel.allowInsecureSSL ? insecureSession : strictSession
        session.dataTask(with: request) { data, response, error in
            if let error = error {
                let msg = WebDAVClient.describeNetworkError(error, allowInsecureSSL: channel.allowInsecureSSL)
                DispatchQueue.main.async { completion(.failure(.network(msg))) }
                return
            }
            guard let http = response as? HTTPURLResponse else {
                DispatchQueue.main.async { completion(.failure(.network("Invalid server response"))) }
                return
            }
            let code = http.statusCode
            let snippet = data.flatMap { String(data: $0.prefix(160), encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) }
            if (200...299).contains(code) {
                if let apiErr = providerAPIError(for: channel.provider, data: data) {
                    DispatchQueue.main.async { completion(.failure(.serverStatus(code, apiErr))) }
                } else {
                    DispatchQueue.main.async { completion(.success(code)) }
                }
            } else {
                DispatchQueue.main.async { completion(.failure(.serverStatus(code, snippet))) }
            }
        }.resume()
        return true
    }
}

// MARK: - Notification Quiet Hours, Templates & Delivery History

struct NotificationQuietHours: Codable, Equatable {
    var enabled: Bool
    var startHour: Int
    var startMinute: Int
    var endHour: Int
    var endMinute: Int
    /// When true, high-priority security alerts (`intruded`, `script_failed`) still bypass quiet hours.
    var allowUrgentBypass: Bool

    static let defaultQuietHours = NotificationQuietHours(
        enabled: false,
        startHour: 23,
        startMinute: 0,
        endHour: 7,
        endMinute: 30,
        allowUrgentBypass: true
    )

    var formattedRange: String {
        String(format: "%02d:%02d – %02d:%02d",
               max(0, min(23, startHour)),
               max(0, min(59, startMinute)),
               max(0, min(23, endHour)),
               max(0, min(59, endMinute)))
    }

    func isSilenced(event: String, at date: Date = Date(), calendar: Calendar = .current) -> Bool {
        guard enabled else { return false }
        if allowUrgentBypass && (event == "intruded" || event == "script_failed" || event == "power_unplugged" || event == "test") {
            return false
        }
        let comps = calendar.dateComponents([.hour, .minute], from: date)
        guard let hour = comps.hour, let minute = comps.minute else { return false }
        let nowMin = hour * 60 + minute
        let start = max(0, min(23, startHour)) * 60 + max(0, min(59, startMinute))
        let end = max(0, min(23, endHour)) * 60 + max(0, min(59, endMinute))
        if start == end {
            return true
        }
        if start < end {
            return nowMin >= start && nowMin < end
        } else {
            return nowMin >= start || nowMin < end
        }
    }
}

struct NotificationTemplateConfig: Codable, Equatable {
    var titleTemplate: String
    var bodyTemplate: String

    static let defaultTemplate = NotificationTemplateConfig(titleTemplate: "", bodyTemplate: "")

    func render(
        defaultTitle: String,
        defaultBody: String,
        variables: [String: String]
    ) -> (title: String, body: String) {
        func apply(_ template: String, fallback: String) -> String {
            let trimmed = template.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { return fallback }
            var result = trimmed
            for (k, v) in variables {
                result = result.replacingOccurrences(of: "{\(k)}", with: v)
            }
            return result
        }
        return (
            title: apply(titleTemplate, fallback: defaultTitle),
            body: apply(bodyTemplate, fallback: defaultBody)
        )
    }
}

struct NotificationDeliveryRecord: Codable, Identifiable, Equatable {
    var id: UUID
    var channelId: UUID
    var channelName: String
    var provider: NotificationProviderKind
    var event: String
    var title: String
    var body: String
    var date: Date
    var succeeded: Bool
    var statusMessage: String

    init(
        id: UUID = UUID(),
        channelId: UUID,
        channelName: String,
        provider: NotificationProviderKind,
        event: String,
        title: String,
        body: String,
        date: Date = Date(),
        succeeded: Bool,
        statusMessage: String
    ) {
        self.id = id
        self.channelId = channelId
        self.channelName = channelName
        self.provider = provider
        self.event = event
        self.title = title
        self.body = body
        self.date = date
        self.succeeded = succeeded
        self.statusMessage = statusMessage
    }
}

