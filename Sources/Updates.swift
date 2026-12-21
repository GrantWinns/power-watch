import AppKit
import Observation
import UserNotifications

/// Links always originate here. Neither a server-provided URL nor a cached URL is opened verbatim.
struct PowerWatchRelease: Equatable {
    private static let releases = "https://github.com/GrantWinns/power-watch/releases"
    private static let endpoint = URL(string: "https://api.github.com/repos/GrantWinns/power-watch/releases/latest")!
    static let latestURL = URL(string: "\(releases)/latest")!

    let tag: String
    let version: String
    let releaseURL: URL
    private(set) var downloadURL: URL?

    // Compare numeric components, including a two-part tag such as v1.2, without accepting
    // prerelease suffixes, paths, negative components, or integer overflow.
    private static func components(_ version: String) -> [Int]? {
        let parts = version.split(separator: ".", omittingEmptySubsequences: false)
        guard (2...3).contains(parts.count) else { return nil }
        var result = [Int]()
        for part in parts {
            guard part.allSatisfy({ $0.isASCII && $0.isNumber }), let n = Int(part),
                  String(n) == part else { return nil }
            result.append(n)
        }
        if result.count == 2 { result.append(0) }
        return result
    }

    private init?(tag: String, hasDiskImage: Bool) {
        let version = tag.hasPrefix("v") ? String(tag.dropFirst()) : tag
        guard Self.components(version) != nil else { return nil }
        self.tag = tag
        self.version = version
        releaseURL = URL(string: "\(Self.releases)/tag/\(tag)")!
        if hasDiskImage {
            downloadURL = URL(string: "\(Self.releases)/download/\(tag)/PowerWatch-\(version).dmg")
        }
    }

    func isNewer(than installed: String) -> Bool {
        guard let current = Self.components(installed), let next = Self.components(version) else { return false }
        return current.lexicographicallyPrecedes(next)
    }

    static func decode(_ data: Data) throws -> PowerWatchRelease {
        struct Release: Decodable {
            struct Asset: Decodable {
                let name: String?
                let state: String?
                let browser_download_url: String?
            }
            let tag_name: String
            let draft: Bool
            let prerelease: Bool
            let assets: [Asset]?
        }
        let entry = try JSONDecoder().decode(Release.self, from: data)
        guard !entry.draft, !entry.prerelease,
              var release = Self(tag: entry.tag_name, hasDiskImage: true) else {
            throw URLError(.cannotParseResponse)
        }
        // package.sh produces exactly this universal disk image. If it's missing, incomplete
        // or hosted somewhere unexpected, offer only the tag's GitHub release page.
        if entry.assets?.contains(where: {
            $0.state == "uploaded" && $0.name == release.downloadURL?.lastPathComponent
                && $0.browser_download_url == release.downloadURL?.absoluteString
        }) != true {
            release.downloadURL = nil
        }
        return release
    }

    static func latest() async throws -> PowerWatchRelease {
        let config = URLSessionConfiguration.ephemeral
        config.httpShouldSetCookies = false
        config.urlCredentialStorage = nil
        config.timeoutIntervalForResource = 30
        let session = URLSession(configuration: config)
        defer { session.finishTasksAndInvalidate() }
        var request = URLRequest(url: endpoint, timeoutInterval: 15)
        request.setValue("PowerWatch", forHTTPHeaderField: "User-Agent")
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse, http.url == endpoint else {
            throw URLError(.badServerResponse)
        }
        switch http.statusCode {
        case 200: return try decode(data)
        case 403, 429: throw UpdateError.rateLimited
        default: throw URLError(.badServerResponse)
        }
    }

    fileprivate static func cached(in defaults: UserDefaults) -> Self? {
        guard let tag = defaults.string(forKey: "updates.tag") else { return nil }
        return Self(tag: tag, hasDiskImage: defaults.bool(forKey: "updates.hasDiskImage"))
    }
}

private enum UpdateError: Error { case rateLimited }

@MainActor @Observable
final class UpdateChecker {
    static let shared = UpdateChecker(clearNotification: {
        UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: [notificationID])
    })
    private static let day: TimeInterval = 24 * 60 * 60
    private nonisolated static let notificationID = "powerwatch.update"

    private let defaults: UserDefaults
    private let fetch: () async throws -> PowerWatchRelease
    private let notify: (String) async -> Bool
    private let clearNotification: () -> Void
    @ObservationIgnored private var timer: Timer?
    @ObservationIgnored private var request: Task<Void, Never>?
    @ObservationIgnored private var checkingAutomatically = false

    let installedVersion: String
    private(set) var available: PowerWatchRelease?
    private(set) var lastChecked: Date?
    private(set) var isChecking = false
    private(set) var errorMessage: String?

    var automaticChecks: Bool {
        didSet {
            guard automaticChecks != oldValue else { return }
            defaults.set(automaticChecks, forKey: "updates.automatic")
            if automaticChecks {
                start()
            } else {
                timer?.invalidate()
                if checkingAutomatically { request?.cancel() }
            }
        }
    }

    init(installedVersion: String = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "dev",
         defaults: UserDefaults = .standard,
         fetch: @escaping () async throws -> PowerWatchRelease = PowerWatchRelease.latest,
         notify: @escaping (String) async -> Bool = UpdateChecker.postNotification,
         clearNotification: @escaping () -> Void = {}) {
        self.installedVersion = installedVersion
        self.defaults = defaults
        self.fetch = fetch
        self.notify = notify
        self.clearNotification = clearNotification
        automaticChecks = defaults.object(forKey: "updates.automatic") as? Bool ?? true
        lastChecked = defaults.object(forKey: "updates.lastChecked") as? Date
        if let cached = PowerWatchRelease.cached(in: defaults), cached.isNewer(than: installedVersion) {
            available = cached
        } else if defaults.string(forKey: "updates.tag") != nil {
            clearNotification()
            defaults.removeObject(forKey: "updates.tag")
            defaults.removeObject(forKey: "updates.hasDiskImage")
        }
    }

    /// Called once at launch. A restart should not repeat a successful check from earlier today.
    func start() {
        guard automaticChecks, !isChecking else { return }
        if let lastChecked, (0..<Self.day).contains(-lastChecked.timeIntervalSinceNow) {
            schedule(after: Self.day + lastChecked.timeIntervalSinceNow)
        } else {
            check(automatic: true)
        }
    }

    func checkNow() { check(automatic: false) }

    private func schedule(after interval: TimeInterval) {
        timer?.invalidate()
        let next = Timer(timeInterval: interval, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.check(automatic: true) }
        }
        next.tolerance = 60
        RunLoop.main.add(next, forMode: .common)
        timer = next
    }

    private func check(automatic: Bool) {
        guard !isChecking, !automatic || automaticChecks else { return }
        timer?.invalidate()
        checkingAutomatically = automatic
        isChecking = true
        errorMessage = nil
        request = Task {
            defer {
                isChecking = false
                request = nil
                if automaticChecks {
                    if Task.isCancelled { start() }
                    else { schedule(after: errorMessage == nil ? Self.day : 3600) }
                }
            }
            do {
                try Task.checkCancellation()
                let release = try await fetch()
                guard !Task.isCancelled else { return }
                let hasUpdate = release.isNewer(than: installedVersion)
                if available != nil && !hasUpdate { clearNotification() }
                available = hasUpdate ? release : nil
                lastChecked = .now
                defaults.set(lastChecked, forKey: "updates.lastChecked")
                defaults.set(available?.tag, forKey: "updates.tag")
                defaults.set(available?.downloadURL != nil, forKey: "updates.hasDiskImage")
                if let available, automaticChecks,
                   available.isNewer(than: defaults.string(forKey: "updates.notified") ?? "0.0"),
                   await notify(available.version) {
                    defaults.set(available.version, forKey: "updates.notified")
                }
            } catch {
                // Offline or a malformed response must not discard a known update.
                guard !Task.isCancelled else { return }
                switch error {
                case UpdateError.rateLimited:
                    errorMessage = "GitHub’s request limit was reached. Try again later."
                case URLError.notConnectedToInternet, URLError.networkConnectionLost, URLError.timedOut:
                    errorMessage = "Can’t reach GitHub. Check your connection and try again."
                default:
                    errorMessage = "Couldn’t check for updates. Try again later."
                }
            }
        }
    }

    func openUpdate() {
        guard let available else { return }
        if let url = available.downloadURL, NSWorkspace.shared.open(url) { return }
        openReleaseNotes()
    }

    func openReleaseNotes() {
        NSWorkspace.shared.open(available?.releaseURL ?? PowerWatchRelease.latestURL)
    }

    nonisolated static func isUpdateNotification(_ identifier: String) -> Bool {
        identifier == notificationID
    }

    private static func postNotification(_ version: String) async -> Bool {
        let center = UNUserNotificationCenter.current()
        do {
            // Wait until there's an actual update to request permission. A denied alert
            // leaves the persistent update link usable in Settings and the menu bar.
            let settings = await center.notificationSettings()
            guard !Task.isCancelled, settings.authorizationStatus != .denied else { return false }
            if settings.authorizationStatus == .notDetermined {
                guard try await center.requestAuthorization(options: [.alert, .sound]) else { return false }
            }
            guard !Task.isCancelled else { return false }
            let content = UNMutableNotificationContent()
            content.title = "Power Watch \(version) is available"
            content.body = "Open Settings to see what’s new and download the update."
            try await center.add(UNNotificationRequest(identifier: notificationID, content: content, trigger: nil))
            return true
        } catch {
            NSLog("Power Watch update notification: \(error)")
            return false
        }
    }
}
