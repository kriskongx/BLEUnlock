import Cocoa

enum RepositoryLinks {
    static let repository = "kriskongx/BLEUnlock"
    private static let webURL = "https://github.com/\(repository)"

    static let homepage = URL(string: "\(webURL)#readme")!
    static let releases = URL(string: "\(webURL)/releases")!
    static let latestReleaseAPI = URL(string: "https://api.github.com/repos/\(repository)/releases/latest")!
}

private let lastUpdateCheckKey = "lastUpdateCheck.\(RepositoryLinks.repository)"
private let INTERVAL = 24.0 * 60 * 60
private var lastNotifiedVersion: String? = nil
private var lastCheckAt = UserDefaults.standard.double(forKey: lastUpdateCheckKey)
private let pendingUpdateVersionKey = "pendingUpdateVersion"
private let pendingUpdateDownloadURLKey = "pendingUpdateDownloadURL"
private let pendingUpdateSHA256URLKey = "pendingUpdateSHA256URL"
private let pendingUpdateReleaseURLKey = "pendingUpdateReleaseURL"
private let pendingUpdateReleaseNotesKey = "pendingUpdateReleaseNotes"

enum UpdateCheckResult {
    case available(UpdatePackage)
    case upToDate
    case failure(String)
}

struct PendingUpdate {
    let version: String
    let downloadURL: URL?
    let sha256URL: URL?
    let releaseURL: URL
    let releaseNotes: String?

    var package: UpdatePackage {
        UpdatePackage(
            version: version,
            downloadURL: downloadURL,
            sha256URL: sha256URL,
            releaseURL: releaseURL,
            releaseNotes: releaseNotes
        )
    }
}

func checkUpdate(force: Bool = false, completion: ((UpdateCheckResult) -> Void)? = nil) {
    if !force {
        guard automaticUpdateChecksEnabled() else { return }
        let now = NSDate().timeIntervalSince1970
        guard now - lastCheckAt >= INTERVAL else { return }
    }
    doCheckUpdate(force: force, completion: completion)
}

func automaticUpdateChecksEnabled() -> Bool {
    let prefs = UserDefaults.standard
    if prefs.object(forKey: autoCheckUpdatesKey) == nil {
        return true
    }
    return prefs.bool(forKey: autoCheckUpdatesKey)
}

func pendingUpdate() -> PendingUpdate? {
    let prefs = UserDefaults.standard
    guard let version = prefs.string(forKey: pendingUpdateVersionKey),
          let releaseURLString = prefs.string(forKey: pendingUpdateReleaseURLKey),
          let releaseURL = URL(string: releaseURLString) else {
        return nil
    }

    guard releaseURL.absoluteString.hasPrefix("\(RepositoryLinks.releases.absoluteString)/tag/") else {
        clearPendingUpdate()
        return nil
    }

    if let currentVersion = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String,
       !SemVerComparator.isNewer(remote: version, than: currentVersion) {
        clearPendingUpdate()
        return nil
    }

    let rawDownloadURL = prefs.string(forKey: pendingUpdateDownloadURLKey).flatMap(URL.init(string:))
    let downloadURL = rawDownloadURL.flatMap { AppUpdateInstaller.isAllowedDownloadURL($0) ? $0 : nil }
    let rawSHA256URL = prefs.string(forKey: pendingUpdateSHA256URLKey).flatMap(URL.init(string:))
    let sha256URL = rawSHA256URL.flatMap { AppUpdateInstaller.isAllowedDownloadURL($0) ? $0 : nil }
    let releaseNotes = prefs.string(forKey: pendingUpdateReleaseNotesKey)
    return PendingUpdate(
        version: version,
        downloadURL: downloadURL,
        sha256URL: sha256URL,
        releaseURL: releaseURL,
        releaseNotes: releaseNotes
    )
}

func savePendingUpdate(_ package: UpdatePackage) {
    let prefs = UserDefaults.standard
    prefs.set(package.version, forKey: pendingUpdateVersionKey)
    prefs.set(package.releaseURL.absoluteString, forKey: pendingUpdateReleaseURLKey)
    if let downloadURL = package.downloadURL {
        prefs.set(downloadURL.absoluteString, forKey: pendingUpdateDownloadURLKey)
    } else {
        prefs.removeObject(forKey: pendingUpdateDownloadURLKey)
    }
    if let sha256URL = package.sha256URL {
        prefs.set(sha256URL.absoluteString, forKey: pendingUpdateSHA256URLKey)
    } else {
        prefs.removeObject(forKey: pendingUpdateSHA256URLKey)
    }
    if let releaseNotes = package.releaseNotes, !releaseNotes.isEmpty {
        prefs.set(releaseNotes, forKey: pendingUpdateReleaseNotesKey)
    } else {
        prefs.removeObject(forKey: pendingUpdateReleaseNotesKey)
    }
}

func clearPendingUpdate() {
    lastNotifiedVersion = nil
    lastCheckAt = 0
    let prefs = UserDefaults.standard
    prefs.removeObject(forKey: pendingUpdateVersionKey)
    prefs.removeObject(forKey: pendingUpdateDownloadURLKey)
    prefs.removeObject(forKey: pendingUpdateSHA256URLKey)
    prefs.removeObject(forKey: pendingUpdateReleaseURLKey)
    prefs.removeObject(forKey: pendingUpdateReleaseNotesKey)
}

private func doCheckUpdate(force: Bool, completion: ((UpdateCheckResult) -> Void)? = nil) {
    var request = URLRequest(url: RepositoryLinks.latestReleaseAPI)
    request.cachePolicy = .reloadIgnoringLocalAndRemoteCacheData
    request.setValue("BLEUnlock", forHTTPHeaderField: "User-Agent")
    request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
    let task = URLSession.shared.dataTask(with: request) { data, response, error in
        if let error {
            DispatchQueue.main.async {
                completion?(.failure(error.localizedDescription))
            }
            return
        }

        if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            DispatchQueue.main.async {
                completion?(.failure("GitHub API HTTP \(http.statusCode)"))
            }
            return
        }

        guard let data else {
            DispatchQueue.main.async {
                completion?(.failure("No response data"))
            }
            return
        }

        guard let releaseInfo = UpdateReleaseParser.parseReleaseInfo(from: data) else {
            DispatchQueue.main.async {
                completion?(.failure("Invalid GitHub release response"))
            }
            return
        }

        DispatchQueue.main.async {
            lastCheckAt = Date().timeIntervalSince1970
            UserDefaults.standard.set(lastCheckAt, forKey: lastUpdateCheckKey)
            let result = compareVersions(releaseInfo: releaseInfo, shouldNotify: !force)
            completion?(result)
        }
    }
    task.resume()
}

private func compareVersions(releaseInfo: ReleaseInfo, shouldNotify: Bool) -> UpdateCheckResult {
    guard let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String else {
        return .failure("Missing app version")
    }

    if SemVerComparator.isNewer(remote: releaseInfo.version, than: version) {
        if shouldNotify && lastNotifiedVersion != releaseInfo.version {
            notifyUpdateAvailable()
            lastNotifiedVersion = releaseInfo.version
        }
        return .available(UpdateReleaseParser.makePackage(from: releaseInfo))
    }

    return .upToDate
}
