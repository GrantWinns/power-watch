// Run from the repository root with Xcode's swiftc:
// xcrun swiftc -parse-as-library Sources/Updates.swift Tests/UpdatesTests.swift -o /tmp/pw-update-tests
// /tmp/pw-update-tests
// No network, desktop alerts or writes to the user's preferences are required.
import Foundation

private final class MemoryDefaults: UserDefaults {
    private var values: [String: Any] = [:]
    override func set(_ value: Any?, forKey key: String) { values[key] = value }
    override func set(_ value: Bool, forKey key: String) { values[key] = value }
    override func object(forKey key: String) -> Any? { values[key] }
    override func bool(forKey key: String) -> Bool { values[key] as? Bool ?? false }
    override func string(forKey key: String) -> String? { values[key] as? String }
    override func removeObject(forKey key: String) { values.removeValue(forKey: key) }
}

@main @MainActor
struct UpdatesTests {
    private static let releases = "https://github.com/GrantWinns/power-watch/releases"

    private static func fixture(_ tag: String, draft: Bool = false, prerelease: Bool = false,
                                assetURL: String? = nil, state: String = "uploaded") throws -> PowerWatchRelease {
        var assets = [[String: String]]()
        if let assetURL {
            assets.append(["name": "PowerWatch-1.10.0.dmg", "state": state, "browser_download_url": assetURL])
        }
        let data = try JSONSerialization.data(withJSONObject:
            ["tag_name": tag, "draft": draft, "prerelease": prerelease, "assets": assets] as [String: Any])
        return try PowerWatchRelease.decode(data)
    }

    private static func finish(_ checker: UpdateChecker) async {
        let deadline = Date.now.addingTimeInterval(5)
        while checker.isChecking {
            precondition(Date.now < deadline, "Timed out waiting for the update check")
            await Task.yield()
        }
    }

    static func main() async throws {
        let dmg = "\(releases)/download/v1.10.0/PowerWatch-1.10.0.dmg"
        let next = try fixture("v1.10.0", assetURL: dmg)
        precondition(next.version == "1.10.0" && next.isNewer(than: "1.9.9"))
        precondition(!next.isNewer(than: "1.10") && !next.isNewer(than: "2.0.0"))
        precondition(next.downloadURL?.absoluteString == dmg)
        precondition(next.releaseURL.absoluteString == "\(releases)/tag/v1.10.0")
        let plain = try fixture("1.10")
        precondition(!plain.isNewer(than: "1.10.0") && plain.downloadURL == nil)
        for malformed in ["1.0.0-beta", "v-1.0", "1..2", "01.0.0", "v1.2.3/other", "9999999999999999999999.1"] {
            precondition((try? fixture(malformed)) == nil)
        }
        precondition((try? fixture("v1.10.0", draft: true)) == nil)
        precondition((try? fixture("v1.10.0", prerelease: true)) == nil)
        precondition((try? PowerWatchRelease.decode(Data("{}".utf8))) == nil)
        for wrong in ["https://example.org/PowerWatch-1.10.0.dmg",
                      "\(releases)/download/v1.1.0/PowerWatch-1.10.0.dmg", dmg + "?redirect=elsewhere"] {
            let disputed = try fixture("v1.10.0", assetURL: wrong)
            precondition(disputed.downloadURL == nil && disputed.releaseURL == next.releaseURL)
        }
        let unfinished = try fixture("v1.10.0", assetURL: dmg, state: "starter")
        precondition(unfinished.downloadURL == nil)

        let defaults = MemoryDefaults()
        var checks = 0
        var cleared = 0
        var notifications = [String]()
        var result: Result<PowerWatchRelease, Error> = .success(next)
        func checker(_ installed: String = "1.9.9") -> UpdateChecker {
            UpdateChecker(installedVersion: installed, defaults: defaults,
                          fetch: { checks += 1; return try result.get() },
                          notify: { notifications.append($0); return true },
                          clearNotification: { cleared += 1 })
        }

        let first = checker()
        first.start()
        first.checkNow()
        await finish(first)
        precondition(checks == 1 && notifications == ["1.10.0"])
        precondition(first.available == next && first.lastChecked != nil && first.errorMessage == nil)

        let relaunched = checker()
        relaunched.start()
        precondition(!relaunched.isChecking && checks == 1 && relaunched.available == next)
        relaunched.checkNow()
        await finish(relaunched)
        precondition(checks == 2 && notifications == ["1.10.0"])

        result = .failure(URLError(.notConnectedToInternet))
        let previousCheck = relaunched.lastChecked
        relaunched.checkNow()
        await finish(relaunched)
        precondition(relaunched.errorMessage != nil && relaunched.lastChecked == previousCheck)
        precondition(relaunched.available == next && checker().available == next)
        precondition(checker("1.10.0").available == nil && defaults.string(forKey: "updates.tag") == nil)
        precondition(cleared == 1)

        result = .success(try fixture("v2.0.0"))
        defaults.set(Date.now.addingTimeInterval(-90_000), forKey: "updates.lastChecked")
        let older = checker()
        older.start()
        await finish(older)
        precondition(older.available?.version == "2.0.0" && notifications == ["1.10.0", "2.0.0"])
        result = .success(next)
        older.checkNow()
        await finish(older)
        precondition(notifications.count == 2, "A rollback must not repeat a notification")

        older.automaticChecks = false
        let optedOut = checker()
        optedOut.start()
        precondition(!optedOut.isChecking && !optedOut.automaticChecks)
        result = .success(try fixture("v3.0.0"))
        optedOut.checkNow()
        await finish(optedOut)
        precondition(optedOut.available?.version == "3.0.0" && notifications.count == 2)
        result = .success(try fixture("v1.9.9"))
        optedOut.checkNow()
        await finish(optedOut)
        precondition(optedOut.available == nil && checker().available == nil)

        let cancelled = UpdateChecker(installedVersion: "1.0", defaults: MemoryDefaults(),
                                      fetch: { next }, notify: { _ in fatalError("Unexpected notification") })
        cancelled.start()
        cancelled.automaticChecks = false
        await finish(cancelled)
        precondition(cancelled.available == nil && cancelled.errorMessage == nil)
        let denied = UpdateChecker(installedVersion: "1.0", defaults: MemoryDefaults(),
                                   fetch: { next }, notify: { _ in false })
        denied.start()
        await finish(denied)
        precondition(denied.available == next && denied.errorMessage == nil)
        precondition(UpdateChecker.isUpdateNotification("powerwatch.update"))
        precondition(!UpdateChecker.isUpdateNotification("weak"))
        print("Power Watch update tests passed")
    }
}
