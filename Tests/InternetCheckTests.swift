// All responses and dates are local fixtures. No real requests or settings changes.
import Foundation

@main @MainActor
struct InternetCheckTests {
    private static func wait(until done: () -> Bool) async {
        let deadline = Date.now.addingTimeInterval(3)
        while !done() {
            precondition(Date.now < deadline, "Timed out waiting for the internet check")
            await Task.yield()
        }
    }

    static func main() async {
        let apple = Data("<HTML><HEAD><TITLE>Success</TITLE></HEAD> <BODY>Success</BODY></HTML>".utf8)
        let portal = Data("<html><body>Sign in for internet access</body></html>".utf8)
        var now = Date(timeIntervalSince1970: 1_000_000)
        var requests = [String]()
        var primary: Result<(Int, Data), Error> = .success((200, apple))
        var secondary: Result<(Int, Data), Error> = .success((204, Data()))
        let check = InternetCheck(clock: { now }) { url in
            precondition(url.scheme == "https" && url.query == nil)
            requests.append(url.host!)
            return try (url.host == "captive.apple.com" ? primary : secondary).get()
        }
        func tick(_ seconds: Double, path: Bool = true) async {
            now.addTimeInterval(seconds)
            check.update(enabled: true, pathAvailable: path, now: now)
            await wait { !check.isChecking }
        }

        check.checkNow()
        precondition(check.state == .off && requests.isEmpty)
        await tick(0)
        precondition(requests == ["captive.apple.com"] && check.state == .online)
        let initial = now
        await tick(59)
        precondition(requests.count == 1 && check.lastChecked == initial)
        primary = .failure(URLError(.cannotFindHost))
        await tick(1)
        precondition(requests.suffix(2) == ["captive.apple.com", "www.gstatic.com"])
        precondition(check.state == .online && check.attempts == 0)
        secondary = .failure(URLError(.dnsLookupFailed))
        await tick(60)
        precondition(check.state == .checking && check.attempts == 1)
        await tick(9)
        precondition(check.attempts == 1)
        await tick(1)
        precondition(check.state == .offline && check.attempts == 2)
        primary = .success((200, portal))
        secondary = .success((200, portal))
        await tick(14)
        precondition(check.attempts == 2)
        await tick(1)
        precondition(check.state == .offline && check.attempts == 3)
        primary = .success((302, apple))
        secondary = .success((204, portal))
        await tick(29)
        precondition(check.attempts == 3)
        await tick(1)
        precondition(check.state == .offline && check.attempts == 4)
        primary = .success((200, apple))
        await tick(59)
        precondition(check.attempts == 4)
        await tick(1)
        precondition(check.state == .online && check.attempts == 0)

        let beforeLoss = requests.count
        await tick(1, path: false)
        await tick(10, path: false)
        precondition(check.state == .offline && requests.count == beforeLoss)
        await tick(1)
        precondition(check.state == .online && requests.count == beforeLoss + 1)
        check.checkNow()
        await wait { !check.isChecking }
        precondition(requests.count == beforeLoss + 2)

        // A cancelled transport can still return a perfectly valid response.
        var suspended: CheckedContinuation<(Int, Data), Never>?
        var resumed = false
        let delayed = InternetCheck(clock: { now }) { _ in
            let result = await withCheckedContinuation { suspended = $0 }
            resumed = true
            return result
        }
        delayed.update(enabled: true, pathAvailable: true, now: now)
        await wait { suspended != nil }
        delayed.update(enabled: false, pathAvailable: true, now: now)
        suspended!.resume(returning: (200, apple))
        await wait { resumed }
        await Task.yield()
        precondition(delayed.state == .off && delayed.lastChecked == nil)
        precondition(!delayed.isChecking && delayed.attempts == 0)
        print("Internet checks passed")
    }
}
