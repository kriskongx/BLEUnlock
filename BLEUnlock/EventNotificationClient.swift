import Foundation
import CommonCrypto

// MARK: - Event Push Notifications (Bark, Telegram, Feishu, DingTalk, WeCom, PushDeer, ntfy, Email, Webhook)

enum NotificationProviderKind: String, Codable, CaseIterable, Identifiable {
    case bark
    case telegram
    case feishu
    case dingtalk
    case wecom
    case pushdeer
    case ntfy
    case email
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
        case .email: return "envelope.fill"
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
        case .email: return NSLocalizedString("ui_notif_provider_email", value: "Email (SMTP)", comment: "")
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
        case .email: return ""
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
    // Email (SMTP) options
    var smtpUsername: String
    var smtpFromAddress: String
    var smtpSecurity: String // "auto" / "ssl" / "starttls" / "none"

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
        barkArchive: Bool = false,
        smtpUsername: String = "",
        smtpFromAddress: String = "",
        smtpSecurity: String = "auto"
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
        self.smtpUsername = smtpUsername
        self.smtpFromAddress = smtpFromAddress
        self.smtpSecurity = smtpSecurity
    }

    enum CodingKeys: String, CodingKey {
        case id, name, provider, enabled, endpointURL, tokenOrKey, chatIDOrTarget, triggers, allowInsecureSSL
        case barkSound, barkLevel, barkIcon, barkArchive
        case smtpUsername, smtpFromAddress, smtpSecurity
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
        smtpUsername = try c.decodeIfPresent(String.self, forKey: .smtpUsername) ?? ""
        smtpFromAddress = try c.decodeIfPresent(String.self, forKey: .smtpFromAddress) ?? ""
        smtpSecurity = try c.decodeIfPresent(String.self, forKey: .smtpSecurity) ?? "auto"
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
            if provider == .email {
                if let comps = URLComponents(string: trimmed.contains("://") ? trimmed : "smtp://\(trimmed)"),
                   let host = comps.host, !host.isEmpty {
                    let portPart = comps.port.map { ":\($0)" } ?? ""
                    if trimmed.contains("://"), let scheme = comps.scheme {
                        copy.endpointURL = "\(scheme)://\(host)\(portPart)"
                    } else {
                        copy.endpointURL = "\(host)\(portPart)"
                    }
                } else {
                    copy.endpointURL = "<redacted>"
                }
            } else if let comps = URLComponents(string: trimmed), let host = comps.host, let scheme = comps.scheme {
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
    var htmlBody: String?

    init(
        event: String,
        title: String,
        body: String,
        deviceName: String,
        deviceID: String,
        rssi: Int?,
        hostName: String,
        timestampISO8601: String,
        htmlBody: String? = nil
    ) {
        self.event = event
        self.title = title
        self.body = body
        self.deviceName = deviceName
        self.deviceID = deviceID
        self.rssi = rssi
        self.hostName = hostName
        self.timestampISO8601 = timestampISO8601
        self.htmlBody = htmlBody
    }
}

enum EventNotificationError: LocalizedError {
    case invalidConfig(String)
    case serverStatus(Int, String?)
    case smtpStatus(Int, String?)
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
        case .smtpStatus(let code, let snippet):
            if let snippet = snippet, !snippet.isEmpty {
                return "SMTP \(code): \(snippet)"
            }
            return "SMTP \(code)"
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

        case .email:
            return .failure(.invalidConfig("Email channels use SMTP rather than HTTP requests."))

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
        case .ntfy, .email, .webhook:
            break
        }
        return nil
    }

    static func validateConfig(for channel: EventNotificationChannel) -> Result<Void, EventNotificationError> {
        if channel.provider == .email {
            return SMTPNotificationClient.parseConfig(for: channel).map { _ in () }
        }
        let probePayload = EventNotificationPayload(
            event: "test",
            title: "BLEUnlock",
            body: "probe",
            deviceName: "",
            deviceID: "",
            rssi: nil,
            hostName: "Mac",
            timestampISO8601: ""
        )
        return buildRequest(for: channel, payload: probePayload).map { _ in () }
    }

    static func send(
        channel: EventNotificationChannel,
        payload: EventNotificationPayload,
        completion: @escaping (Result<Int, EventNotificationError>) -> Void
    ) {
        if channel.provider == .email {
            switch SMTPNotificationClient.parseConfig(for: channel) {
            case .failure(let err):
                DispatchQueue.main.async { completion(.failure(err)) }
            case .success(let cfg):
                let session = cfg.allowInsecureSSL ? insecureSession : strictSession
                let html = payload.htmlBody ?? EmailHTMLRenderer.renderEventEmail(payload: payload)
                SMTPNotificationClient.send(
                    config: cfg,
                    session: session,
                    subject: payload.title,
                    body: payload.body,
                    htmlBody: html,
                    jpegAttachment: nil,
                    completion: completion
                )
            }
            return
        }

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

        case .email:
            // Keep email attachments within common 10 MiB raw size limit
            guard jpegData.count <= 10_000_000 else { return false }
            switch SMTPNotificationClient.parseConfig(for: channel) {
            case .failure(let err):
                DispatchQueue.main.async { completion(.failure(err)) }
                return true
            case .success(let cfg):
                let session = cfg.allowInsecureSSL ? insecureSession : strictSession
                let firstLine = caption
                    .components(separatedBy: .newlines)
                    .first(where: { !$0.trimmingCharacters(in: .whitespaces).isEmpty })
                    ?? "BLEUnlock Security Alert"
                let alertPayload = EventNotificationPayload(
                    event: "intruded",
                    title: firstLine,
                    body: caption,
                    deviceName: "",
                    deviceID: "",
                    rssi: nil,
                    hostName: Host.current().localizedName ?? ProcessInfo.processInfo.hostName,
                    timestampISO8601: ""
                )
                let html = EmailHTMLRenderer.renderEventEmail(payload: alertPayload, hasPhotoAttachment: true)
                SMTPNotificationClient.send(
                    config: cfg,
                    session: session,
                    subject: firstLine,
                    body: caption,
                    htmlBody: html,
                    jpegAttachment: jpegData,
                    completion: completion
                )
                return true
            }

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

// MARK: - Native SMTP Email Client (SMTPS / STARTTLS over URLSessionStreamTask)

enum SMTPSecurityMode: String, Codable, CaseIterable, Equatable {
    case auto
    case ssl
    case starttls
    case none
}

struct SMTPConfig: Equatable {
    let host: String
    let port: Int
    let security: SMTPSecurityMode
    let username: String
    let password: String
    let fromAddress: String
    let recipients: [String]
    let allowInsecureSSL: Bool
}

struct SMTPResponse: Equatable {
    let code: Int
    let lines: [String]

    var summary: String {
        lines.last ?? "SMTP \(code)"
    }
}

enum SMTPNotificationClient {
    private static let queue = DispatchQueue(label: "com.bleunlock.smtp", qos: .utility)

    private static let rfc2822DateFormatter: DateFormatter = {
        let df = DateFormatter()
        df.locale = Locale(identifier: "en_US_POSIX")
        df.timeZone = TimeZone.current
        df.dateFormat = "EEE, dd MMM yyyy HH:mm:ss Z"
        return df
    }()

    static func containsHeaderBreak(_ s: String) -> Bool {
        s.unicodeScalars.contains { $0 == "\r" || $0 == "\n" || $0.value == 0 }
    }

    static func isValidEmailAddress(_ raw: String) -> Bool {
        let s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !s.isEmpty, s.count <= 254, !containsHeaderBreak(s) else { return false }
        let forbidden = CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "<>,;\"()"))
        guard s.rangeOfCharacter(from: forbidden) == nil else { return false }
        let parts = s.split(separator: "@", omittingEmptySubsequences: false)
        guard parts.count == 2 else { return false }
        let local = parts[0]
        let domain = parts[1]
        guard !local.isEmpty, local.count <= 64,
              !domain.isEmpty, domain.contains("."),
              !domain.hasPrefix("."), !domain.hasSuffix(".") else {
            return false
        }
        return true
    }

    static func parseConfig(for channel: EventNotificationChannel) -> Result<SMTPConfig, EventNotificationError> {
        let rawEndpoint = channel.endpointURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !rawEndpoint.isEmpty else {
            return .failure(.invalidConfig("SMTP server address is required (e.g. smtp.qq.com:465)."))
        }
        guard !containsHeaderBreak(rawEndpoint) else {
            return .failure(.invalidConfig("Invalid characters in SMTP server address."))
        }

        let explicitScheme: String?
        let urlString: String
        if rawEndpoint.contains("://") {
            urlString = rawEndpoint
            explicitScheme = URL(string: rawEndpoint)?.scheme?.lowercased()
            if let s = explicitScheme, s != "smtp", s != "smtps" {
                return .failure(.invalidConfig("SMTP server URL scheme must be smtp:// or smtps://."))
            }
        } else {
            explicitScheme = nil
            urlString = "smtp://\(rawEndpoint)"
        }

        guard let comps = URLComponents(string: urlString),
              let host = comps.host?.trimmingCharacters(in: .whitespacesAndNewlines),
              !host.isEmpty,
              !containsHeaderBreak(host) else {
            return .failure(.invalidConfig("Invalid SMTP server address (e.g. smtp.qq.com:465)."))
        }

        let rawSec = channel.smtpSecurity.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let configuredMode = SMTPSecurityMode(rawValue: rawSec) ?? .auto

        let port: Int
        if let p = comps.port {
            guard (1...65535).contains(p) else {
                return .failure(.invalidConfig("Invalid SMTP port number."))
            }
            port = p
        } else if explicitScheme == "smtps" {
            port = 465
        } else {
            switch configuredMode {
            case .auto, .ssl: port = 465
            case .starttls: port = 587
            case .none: port = 25
            }
        }

        let resolvedSecurity: SMTPSecurityMode
        switch configuredMode {
        case .auto:
            if explicitScheme == "smtps" || port == 465 {
                resolvedSecurity = .ssl
            } else {
                resolvedSecurity = .starttls
            }
        case .ssl, .starttls, .none:
            resolvedSecurity = configuredMode
        }

        let username = channel.smtpUsername.trimmingCharacters(in: .whitespacesAndNewlines)
        let password = channel.tokenOrKey.trimmingCharacters(in: .whitespacesAndNewlines)
        let customFrom = channel.smtpFromAddress.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !containsHeaderBreak(username), !containsHeaderBreak(password), !containsHeaderBreak(customFrom) else {
            return .failure(.invalidConfig("Invalid control characters in SMTP account fields."))
        }

        if !username.isEmpty && password.isEmpty {
            return .failure(.invalidConfig("SMTP password or app-specific authorization code is required."))
        }
        if username.isEmpty && !password.isEmpty {
            return .failure(.invalidConfig("SMTP account / username is required when a password is set."))
        }

        let fromAddress = customFrom.isEmpty ? username : customFrom
        guard isValidEmailAddress(fromAddress) else {
            return .failure(.invalidConfig("Please enter a valid sender email address."))
        }

        let rawTargets = channel.chatIDOrTarget.trimmingCharacters(in: .whitespacesAndNewlines)
        let recipients: [String]
        if rawTargets.isEmpty {
            recipients = [fromAddress]
        } else {
            let separators = CharacterSet(charactersIn: ",;，；\n\r\t ")
            let parsed = rawTargets
                .components(separatedBy: separators)
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
            guard !parsed.isEmpty else {
                return .failure(.invalidConfig("Please enter at least one valid recipient email address."))
            }
            for addr in parsed {
                guard isValidEmailAddress(addr) else {
                    return .failure(.invalidConfig("Invalid recipient email address: \(addr)"))
                }
            }
            recipients = parsed
        }

        return .success(SMTPConfig(
            host: host,
            port: port,
            security: resolvedSecurity,
            username: username,
            password: password,
            fromAddress: fromAddress,
            recipients: recipients,
            allowInsecureSSL: channel.allowInsecureSSL
        ))
    }

    static func encodeRFC2047Header(_ text: String) -> String {
        let sanitized = text
            .replacingOccurrences(of: "\r", with: " ")
            .replacingOccurrences(of: "\n", with: " ")
            .trimmingCharacters(in: .whitespaces)
        if sanitized.unicodeScalars.allSatisfy({ $0.isASCII && $0.value >= 32 && $0.value <= 126 }) {
            return sanitized
        }
        let b64 = Data(sanitized.utf8).base64EncodedString()
        return "=?UTF-8?B?\(b64)?="
    }

    private static func wrapBase64(_ data: Data) -> String {
        let raw = data.base64EncodedString()
        guard raw.count > 76 else { return raw }
        var lines: [Substring] = []
        lines.reserveCapacity((raw.count / 76) + 1)
        var idx = raw.startIndex
        while idx < raw.endIndex {
            let next = raw.index(idx, offsetBy: 76, limitedBy: raw.endIndex) ?? raw.endIndex
            lines.append(raw[idx..<next])
            idx = next
        }
        return lines.joined(separator: "\r\n")
    }

    static func dotStuff(_ rawCRLF: String) -> String {
        let normalized = rawCRLF
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        let lines = normalized.split(separator: "\n", omittingEmptySubsequences: false)
        let stuffed = lines.map { line -> String in
            line.hasPrefix(".") ? ".\(line)" : String(line)
        }
        return stuffed.joined(separator: "\r\n") + "\r\n.\r\n"
    }

    static func buildMIMEMessage(
        from: String,
        recipients: [String],
        subject: String,
        body: String,
        htmlBody: String? = nil,
        jpegAttachment: Data?,
        date: Date = Date()
    ) -> Data {
        let dateHeader = queue.sync { rfc2822DateFormatter.string(from: date) }
        let msgID = "<\(UUID().uuidString.lowercased())@bleunlock.local>"
        let toHeader = recipients.map { "<\($0)>" }.joined(separator: ", ")
        let encodedSubject = encodeRFC2047Header(subject)
        let bodyBase64 = wrapBase64(Data(body.utf8))
        let htmlBase64 = htmlBody.flatMap { $0.isEmpty ? nil : wrapBase64(Data($0.utf8)) }

        var message = ""
        message += "From: BLEUnlock <\(from)>\r\n"
        message += "To: \(toHeader)\r\n"
        message += "Subject: \(encodedSubject)\r\n"
        message += "Date: \(dateHeader)\r\n"
        message += "Message-ID: \(msgID)\r\n"
        message += "X-Entity-Ref-ID: \(UUID().uuidString.lowercased())\r\n"
        message += "MIME-Version: 1.0\r\n"

        if let jpeg = jpegAttachment, !jpeg.isEmpty {
            let mixedBoundary = "BLEUnlock-MIX-\(UUID().uuidString.replacingOccurrences(of: "-", with: ""))"
            message += "Content-Type: multipart/mixed; boundary=\"\(mixedBoundary)\"\r\n\r\n"
            message += "--\(mixedBoundary)\r\n"
            if let htmlB64 = htmlBase64 {
                let altBoundary = "BLEUnlock-ALT-\(UUID().uuidString.replacingOccurrences(of: "-", with: ""))"
                message += "Content-Type: multipart/alternative; boundary=\"\(altBoundary)\"\r\n\r\n"
                message += "--\(altBoundary)\r\n"
                message += "Content-Type: text/plain; charset=\"UTF-8\"\r\n"
                message += "Content-Transfer-Encoding: base64\r\n\r\n"
                message += bodyBase64 + "\r\n\r\n"
                message += "--\(altBoundary)\r\n"
                message += "Content-Type: text/html; charset=\"UTF-8\"\r\n"
                message += "Content-Transfer-Encoding: base64\r\n\r\n"
                message += htmlB64 + "\r\n\r\n"
                message += "--\(altBoundary)--\r\n\r\n"
            } else {
                message += "Content-Type: text/plain; charset=\"UTF-8\"\r\n"
                message += "Content-Transfer-Encoding: base64\r\n\r\n"
                message += bodyBase64 + "\r\n\r\n"
            }
            message += "--\(mixedBoundary)\r\n"
            message += "Content-Type: image/jpeg; name=\"intruder.jpg\"\r\n"
            message += "Content-Disposition: attachment; filename=\"intruder.jpg\"\r\n"
            message += "Content-Transfer-Encoding: base64\r\n\r\n"
            message += wrapBase64(jpeg) + "\r\n\r\n"
            message += "--\(mixedBoundary)--\r\n"
        } else if let htmlB64 = htmlBase64 {
            let altBoundary = "BLEUnlock-ALT-\(UUID().uuidString.replacingOccurrences(of: "-", with: ""))"
            message += "Content-Type: multipart/alternative; boundary=\"\(altBoundary)\"\r\n\r\n"
            message += "--\(altBoundary)\r\n"
            message += "Content-Type: text/plain; charset=\"UTF-8\"\r\n"
            message += "Content-Transfer-Encoding: base64\r\n\r\n"
            message += bodyBase64 + "\r\n\r\n"
            message += "--\(altBoundary)\r\n"
            message += "Content-Type: text/html; charset=\"UTF-8\"\r\n"
            message += "Content-Transfer-Encoding: base64\r\n\r\n"
            message += htmlB64 + "\r\n\r\n"
            message += "--\(altBoundary)--\r\n"
        } else {
            message += "Content-Type: text/plain; charset=\"UTF-8\"\r\n"
            message += "Content-Transfer-Encoding: base64\r\n\r\n"
            message += bodyBase64 + "\r\n"
        }

        return Data(dotStuff(message).utf8)
    }

    static func parseCompleteSMTPResponse(from buffer: inout Data) -> SMTPResponse? {
        var offset = buffer.startIndex
        var collectedLines: [String] = []

        while offset < buffer.endIndex {
            guard let nlIndex = buffer[offset...].firstIndex(of: 0x0A) else {
                return nil
            }
            var lineEnd = nlIndex
            if lineEnd > offset && buffer[buffer.index(before: lineEnd)] == 0x0D {
                lineEnd = buffer.index(before: lineEnd)
            }
            let lineData = buffer[offset..<lineEnd]
            let lineStr = String(data: lineData, encoding: .utf8) ?? String(decoding: lineData, as: UTF8.self)
            collectedLines.append(lineStr)
            offset = buffer.index(after: nlIndex)

            let bytes = Array(lineStr.utf8)
            if bytes.count >= 3,
               bytes[0] >= 0x30 && bytes[0] <= 0x39,
               bytes[1] >= 0x30 && bytes[1] <= 0x39,
               bytes[2] >= 0x30 && bytes[2] <= 0x39 {
                let sep: UInt8 = bytes.count >= 4 ? bytes[3] : 0x20
                if sep == 0x20 {
                    let code = Int(bytes[0] - 0x30) * 100 + Int(bytes[1] - 0x30) * 10 + Int(bytes[2] - 0x30)
                    buffer.removeSubrange(buffer.startIndex..<offset)
                    return SMTPResponse(code: code, lines: collectedLines)
                }
            }
        }
        return nil
    }

    static func supportedAuthMechanisms(from ehloLines: [String]) -> Set<String> {
        var result: Set<String> = []
        for raw in ehloLines {
            let trimmed = raw.count > 4 ? String(raw.dropFirst(4)) : raw
            let upper = trimmed.uppercased()
            if upper.hasPrefix("AUTH ") || upper.hasPrefix("AUTH=") {
                let rest = upper.dropFirst(5)
                for token in rest.split(whereSeparator: { $0 == " " || $0 == "=" || $0 == "\t" }) {
                    result.insert(String(token))
                }
            }
        }
        return result
    }

    static func send(
        config: SMTPConfig,
        session: URLSession,
        subject: String,
        body: String,
        htmlBody: String? = nil,
        jpegAttachment: Data?,
        completion: @escaping (Result<Int, EventNotificationError>) -> Void
    ) {
        let mimePayload = buildMIMEMessage(
            from: config.fromAddress,
            recipients: config.recipients,
            subject: subject,
            body: body,
            htmlBody: htmlBody,
            jpegAttachment: jpegAttachment
        )
        let runner = SMTPSessionRunner(
            config: config,
            session: session,
            mimePayload: mimePayload,
            completion: completion
        )
        runner.start()
    }

    private final class SMTPSessionRunner {
        private let config: SMTPConfig
        private let task: URLSessionStreamTask
        private let mimePayload: Data
        private let completion: (Result<Int, EventNotificationError>) -> Void
        private let ioQueue = DispatchQueue(label: "com.bleunlock.smtp.session", qos: .utility)
        private var readBuffer = Data()
        private var finished = false
        private var retainedSelf: SMTPSessionRunner?
        private let stepTimeout: TimeInterval = 15

        init(
            config: SMTPConfig,
            session: URLSession,
            mimePayload: Data,
            completion: @escaping (Result<Int, EventNotificationError>) -> Void
        ) {
            self.config = config
            self.task = session.streamTask(withHostName: config.host, port: config.port)
            self.mimePayload = mimePayload
            self.completion = completion
        }

        func start() {
            retainedSelf = self
            if config.security == .ssl {
                task.startSecureConnection()
            }
            task.resume()
            readResponse { [weak self] resp in
                guard let self = self else { return }
                guard resp.code == 220 else {
                    self.fail(.smtpStatus(resp.code, resp.summary))
                    return
                }
                self.sendEHLO(upgradedTLS: self.config.security == .ssl)
            }
        }

        private func finish(_ result: Result<Int, EventNotificationError>) {
            ioQueue.async {
                guard !self.finished else { return }
                self.finished = true
                self.task.closeRead()
                self.task.closeWrite()
                self.task.cancel()
                let cb = self.completion
                self.retainedSelf = nil
                DispatchQueue.main.async { cb(result) }
            }
        }

        private func fail(_ error: EventNotificationError) {
            finish(.failure(error))
        }

        private func writeData(_ data: Data, then: @escaping () -> Void) {
            task.write(data, timeout: stepTimeout) { [weak self] error in
                guard let self = self else { return }
                self.ioQueue.async {
                    guard !self.finished else { return }
                    if let error = error {
                        let msg = WebDAVClient.describeNetworkError(error, allowInsecureSSL: self.config.allowInsecureSSL)
                        self.fail(.network(msg))
                        return
                    }
                    then()
                }
            }
        }

        private func sendCommand(_ command: String, then: @escaping (SMTPResponse) -> Void) {
            writeData(Data((command + "\r\n").utf8)) { [weak self] in
                self?.readResponse(then: then)
            }
        }

        private func readResponse(then: @escaping (SMTPResponse) -> Void) {
            ioQueue.async {
                guard !self.finished else { return }
                if let existing = SMTPNotificationClient.parseCompleteSMTPResponse(from: &self.readBuffer) {
                    then(existing)
                    return
                }
                self.readMore(then: then)
            }
        }

        private func readMore(then: @escaping (SMTPResponse) -> Void) {
            task.readData(ofMinLength: 1, maxLength: 4096, timeout: stepTimeout) { [weak self] data, eof, error in
                guard let self = self else { return }
                self.ioQueue.async {
                    guard !self.finished else { return }
                    if let error = error {
                        let msg = WebDAVClient.describeNetworkError(error, allowInsecureSSL: self.config.allowInsecureSSL)
                        self.fail(.network(msg))
                        return
                    }
                    if let chunk = data, !chunk.isEmpty {
                        if self.readBuffer.count + chunk.count > 65_536 {
                            self.fail(.network("SMTP server response exceeded 64 KB limit."))
                            return
                        }
                        self.readBuffer.append(chunk)
                        if let parsed = SMTPNotificationClient.parseCompleteSMTPResponse(from: &self.readBuffer) {
                            then(parsed)
                            return
                        }
                    }
                    if eof {
                        self.fail(.network("SMTP connection closed unexpectedly by server."))
                        return
                    }
                    self.readMore(then: then)
                }
            }
        }

        private func sendEHLO(upgradedTLS: Bool) {
            sendCommand("EHLO bleunlock.local") { [weak self] resp in
                guard let self = self else { return }
                guard resp.code == 250 else {
                    self.fail(.smtpStatus(resp.code, resp.summary))
                    return
                }
                if self.config.security == .starttls && !upgradedTLS {
                    self.sendCommand("STARTTLS") { [weak self] tlsResp in
                        guard let self = self else { return }
                        guard tlsResp.code == 220 else {
                            self.fail(.smtpStatus(tlsResp.code, tlsResp.summary))
                            return
                        }
                        self.task.startSecureConnection()
                        self.sendEHLO(upgradedTLS: true)
                    }
                    return
                }

                let mechanisms = SMTPNotificationClient.supportedAuthMechanisms(from: resp.lines)
                self.authenticateIfNeeded(mechanisms: mechanisms)
            }
        }

        private func authenticateIfNeeded(mechanisms: Set<String>) {
            guard !config.username.isEmpty else {
                sendMailFrom()
                return
            }
            if mechanisms.contains("LOGIN") && !mechanisms.contains("PLAIN") {
                authenticateWithLOGIN()
            } else {
                authenticateWithPLAIN(allowLoginFallback: true)
            }
        }

        private func authenticateWithPLAIN(allowLoginFallback: Bool) {
            var tokenData = Data()
            tokenData.append(0)
            tokenData.append(Data(config.username.utf8))
            tokenData.append(0)
            tokenData.append(Data(config.password.utf8))
            let b64 = tokenData.base64EncodedString()
            sendCommand("AUTH PLAIN \(b64)") { [weak self] resp in
                guard let self = self else { return }
                if resp.code == 235 {
                    self.sendMailFrom()
                } else if allowLoginFallback && (resp.code == 500 || resp.code == 502 || resp.code == 504) {
                    self.authenticateWithLOGIN()
                } else {
                    self.fail(.smtpStatus(resp.code, resp.summary))
                }
            }
        }

        private func authenticateWithLOGIN() {
            sendCommand("AUTH LOGIN") { [weak self] resp in
                guard let self = self else { return }
                guard resp.code == 334 else {
                    self.fail(.smtpStatus(resp.code, resp.summary))
                    return
                }
                let userB64 = Data(self.config.username.utf8).base64EncodedString()
                self.sendCommand(userB64) { [weak self] userResp in
                    guard let self = self else { return }
                    guard userResp.code == 334 else {
                        self.fail(.smtpStatus(userResp.code, userResp.summary))
                        return
                    }
                    let passB64 = Data(self.config.password.utf8).base64EncodedString()
                    self.sendCommand(passB64) { [weak self] passResp in
                        guard let self = self else { return }
                        guard passResp.code == 235 else {
                            self.fail(.smtpStatus(passResp.code, passResp.summary))
                            return
                        }
                        self.sendMailFrom()
                    }
                }
            }
        }

        private func sendMailFrom() {
            sendCommand("MAIL FROM:<\(config.fromAddress)>") { [weak self] resp in
                guard let self = self else { return }
                guard resp.code == 250 else {
                    self.fail(.smtpStatus(resp.code, resp.summary))
                    return
                }
                self.sendNextRecipient(index: 0)
            }
        }

        private func sendNextRecipient(index: Int) {
            guard index < config.recipients.count else {
                sendDataStage()
                return
            }
            let rcpt = config.recipients[index]
            sendCommand("RCPT TO:<\(rcpt)>") { [weak self] resp in
                guard let self = self else { return }
                guard resp.code == 250 || resp.code == 251 else {
                    self.fail(.smtpStatus(resp.code, resp.summary))
                    return
                }
                self.sendNextRecipient(index: index + 1)
            }
        }

        private func sendDataStage() {
            sendCommand("DATA") { [weak self] resp in
                guard let self = self else { return }
                guard resp.code == 354 else {
                    self.fail(.smtpStatus(resp.code, resp.summary))
                    return
                }
                self.writeData(self.mimePayload) { [weak self] in
                    self?.readResponse { [weak self] doneResp in
                        guard let self = self else { return }
                        guard doneResp.code == 250 else {
                            self.fail(.smtpStatus(doneResp.code, doneResp.summary))
                            return
                        }
                        let quitData = Data("QUIT\r\n".utf8)
                        self.task.write(quitData, timeout: 3) { _ in
                            self.finish(.success(doneResp.code))
                        }
                    }
                }
            }
        }
    }
}

// MARK: - Styled HTML Email Renderer

enum EmailHTMLRenderer {
    static func escapeHTML(_ text: String) -> String {
        var s = text
        s = s.replacingOccurrences(of: "&", with: "&amp;")
        s = s.replacingOccurrences(of: "<", with: "&lt;")
        s = s.replacingOccurrences(of: ">", with: "&gt;")
        s = s.replacingOccurrences(of: "\"", with: "&quot;")
        s = s.replacingOccurrences(of: "'", with: "&#39;")
        return s
    }

    /// Converts inline `**bold**` and `` `code` `` spans to safe HTML after escaping.
    static func renderInlineMarkdown(_ raw: String) -> String {
        var html = escapeHTML(raw)
        if let boldRegex = try? NSRegularExpression(pattern: #"\*\*(.+?)\*\*"#) {
            let range = NSRange(html.startIndex..., in: html)
            html = boldRegex.stringByReplacingMatches(
                in: html,
                range: range,
                withTemplate: "<strong style=\"color:#111827;font-weight:600;\">$1</strong>"
            )
        }
        if let codeRegex = try? NSRegularExpression(pattern: #"`([^`]+)`"#) {
            let range = NSRange(html.startIndex..., in: html)
            html = codeRegex.stringByReplacingMatches(
                in: html,
                range: range,
                withTemplate: "<code style=\"font-family:ui-monospace,SFMono-Regular,Menlo,monospace;font-size:12px;background:#eef2ff;color:#3730a3;padding:1px 5px;border-radius:4px;\">$1</code>"
            )
        }
        return html
    }

    static func renderEventEmail(payload: EventNotificationPayload, hasPhotoAttachment: Bool = false) -> String {
        let accent: (bg: String, border: String, badgeBg: String, badgeText: String, dot: String) = {
            switch payload.event {
            case "intruded", "power_unplugged", "script_failed":
                return ("#fff7ed", "#fdba74", "#ffedd5", "#c2410c", "#ea580c")
            case "unlocked", "script_succeeded", "test":
                return ("#f0fdf4", "#86efac", "#dcfce7", "#15803d", "#16a34a")
            default:
                return ("#eff6ff", "#93c5fd", "#dbeafe", "#1d4ed8", "#2563eb")
            }
        }()

        let rawLines = payload.body
            .replacingOccurrences(of: "\r\n", with: "\n")
            .components(separatedBy: "\n")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }

        var rowsHTML = ""
        for line in rawLines {
            let pair: (String, String)? = {
                for sep in ["：", ": "] {
                    if let r = line.range(of: sep) {
                        let k = String(line[..<r.lowerBound]).trimmingCharacters(in: .whitespaces)
                        let v = String(line[r.upperBound...]).trimmingCharacters(in: .whitespaces)
                        if !k.isEmpty && k.count <= 18 && !v.isEmpty {
                            return (k, v)
                        }
                    }
                }
                return nil
            }()

            if let (k, v) = pair {
                rowsHTML += """
                <tr>
                  <td style="padding:9px 12px;font-size:13px;color:#6b7280;width:110px;vertical-align:top;border-bottom:1px solid #f3f4f6;">\(escapeHTML(k))</td>
                  <td style="padding:9px 12px;font-size:13px;color:#111827;font-weight:500;vertical-align:top;border-bottom:1px solid #f3f4f6;word-break:break-word;">\(escapeHTML(v))</td>
                </tr>
                """
            } else {
                rowsHTML += """
                <tr>
                  <td colspan="2" style="padding:9px 12px;font-size:13px;color:#1f2937;line-height:1.6;border-bottom:1px solid #f3f4f6;word-break:break-word;">\(escapeHTML(line))</td>
                </tr>
                """
            }
        }

        let attachmentBanner: String
        if hasPhotoAttachment {
            attachmentBanner = """
            <div style="margin-top:14px;padding:10px 12px;background:#fff7ed;border:1px solid #fed7aa;border-radius:8px;font-size:12px;color:#9a3412;">
              📎 Attached snapshot: <strong>intruder.jpg</strong>
            </div>
            """
        } else {
            attachmentBanner = ""
        }

        return """
        <!DOCTYPE html>
        <html>
        <head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"></head>
        <body style="margin:0;padding:24px 12px;background:#f3f4f6;font-family:-apple-system,BlinkMacSystemFont,'SF Pro Text','PingFang SC','Helvetica Neue',Arial,sans-serif;color:#111827;">
          <table role="presentation" width="100%" cellspacing="0" cellpadding="0" style="max-width:560px;margin:0 auto;background:#ffffff;border-radius:14px;overflow:hidden;border:1px solid #e5e7eb;box-shadow:0 4px 16px rgba(15,23,42,0.06);">
            <tr>
              <td style="padding:18px 22px;background:\(accent.bg);border-bottom:1px solid \(accent.border);">
                <div style="font-size:11px;font-weight:600;letter-spacing:0.4px;text-transform:uppercase;color:\(accent.badgeText);margin-bottom:6px;">
                  <span style="display:inline-block;width:8px;height:8px;border-radius:50%;background:\(accent.dot);margin-right:6px;vertical-align:middle;"></span>BLEUnlock
                </div>
                <div style="font-size:17px;font-weight:700;color:#111827;line-height:1.35;">\(escapeHTML(payload.title))</div>
              </td>
            </tr>
            <tr>
              <td style="padding:16px 22px 20px 22px;">
                <table role="presentation" width="100%" cellspacing="0" cellpadding="0" style="border-collapse:collapse;">
                  \(rowsHTML)
                </table>
                \(attachmentBanner)
                <div style="margin-top:16px;padding-top:12px;border-top:1px solid #e5e7eb;font-size:11px;color:#9ca3af;text-align:center;">
                  BLEUnlock · \(escapeHTML(payload.hostName))\(payload.timestampISO8601.isEmpty ? "" : " · \(escapeHTML(payload.timestampISO8601))")
                </div>
              </td>
            </tr>
          </table>
        </body>
        </html>
        """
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

