import Foundation
import Observation

/// A viable network route alone doesn't tell us whether a request can leave the Mac.
/// Use the existing power sampler's clock so Backpack adds no repeating timer.
@MainActor @Observable
final class InternetCheck {
    enum State: String, Codable { case off, checking, online, offline }

    private(set) var state: State = .off
    private(set) var lastChecked: Date?
    private(set) var attempts = 0
    var isChecking: Bool { request != nil }

    private var request: Task<Void, Never>?
    @ObservationIgnored private var route: Bool?
    private let clock: () -> Date
    private let fetch: (URL) async throws -> (Int, Data)

    init(clock: @escaping () -> Date = { .now },
         fetch: @escaping (URL) async throws -> (Int, Data) = InternetProbe.fetch) {
        self.clock = clock
        self.fetch = fetch
    }

    func update(enabled: Bool, pathAvailable: Bool, now: Date) {
        guard enabled else {
            guard route != nil else { return }
            request?.cancel()
            request = nil
            route = nil
            lastChecked = nil
            attempts = 0
            state = .off
            return
        }
        if route != pathAvailable {
            route = pathAvailable
            checkNow()
            return
        }
        guard request == nil, let lastChecked else { return }
        let elapsed = now.timeIntervalSince(lastChecked)
        // Confirm a failure promptly, then back off on extended outages.
        let interval: TimeInterval
        switch attempts {
        case 1: interval = 10
        case 2: interval = 15
        case 3: interval = 30
        default: interval = 60
        }
        if elapsed >= interval || elapsed < 0 { checkNow() }
    }

    func checkNow() {
        guard let route else { return }
        request?.cancel()
        request = nil
        guard route else { record(false); return }
        if state == .off { state = .checking }
        request = Task { [weak self, fetch] in
            let reachable = await InternetProbe.check(fetch: fetch)
            // A stale response cannot revive a stopped session or replace a newer check.
            guard !Task.isCancelled, let self else { return }
            self.request = nil
            self.record(reachable)
        }
    }

    private func record(_ reachable: Bool) {
        lastChecked = clock()
        attempts = reachable ? 0 : attempts + 1
        state = reachable ? .online : (attempts >= 2 ? .offline : .checking)
    }
}

/// Use a second provider only when the first one fails. A sign-in page, generic
/// HTTP 200 or redirect is insufficient evidence of a working connection.
private final class InternetProbe: NSObject, URLSessionTaskDelegate {
    private static let apple = URL(string: "https://captive.apple.com/hotspot-detect.html")!
    private static let fallback = URL(string: "https://www.gstatic.com/generate_204")!

    @MainActor
    static func check(fetch: (URL) async throws -> (Int, Data)) async -> Bool {
        guard !Task.isCancelled else { return false }
        if let (status, body) = try? await fetch(apple), status == 200, body.count <= 512 {
            let html = String(decoding: body, as: UTF8.self).lowercased().filter { !$0.isWhitespace }
            if html == "<html><head><title>success</title></head><body>success</body></html>" { return true }
        }
        guard !Task.isCancelled, let (status, body) = try? await fetch(fallback) else { return false }
        return status == 204 && body.isEmpty
    }

    static func fetch(_ url: URL) async throws -> (Int, Data) {
        let config = URLSessionConfiguration.ephemeral
        config.urlCache = nil
        config.httpCookieStorage = nil
        config.httpShouldSetCookies = false
        config.urlCredentialStorage = nil
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        config.waitsForConnectivity = false
        config.timeoutIntervalForRequest = 5
        config.timeoutIntervalForResource = 7
        let session = URLSession(configuration: config, delegate: InternetProbe(), delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        let (bytes, response) = try await session.bytes(from: url)
        guard let http = response as? HTTPURLResponse, http.url == url else {
            throw URLError(.badServerResponse)
        }
        var body = Data()
        for try await byte in bytes {
            guard body.count < 512 else { throw URLError(.dataLengthExceedsMaximum) }
            body.append(byte)
        }
        return (http.statusCode, body)
    }

    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest,
                    completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}
