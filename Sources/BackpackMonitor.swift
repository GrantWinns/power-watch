import Foundation
import Observation

/// Two sustained minutes offline on Wi-Fi before a configuration hint, then retry after the cooldown.
/// Loss of a route, an unconfirmed failure or a gap cannot trigger a repair.
struct RecoveryPolicy {
    private var since: Date?
    private var lastSample: Date?
    private var lastAttempt: Date?

    mutating func shouldRefresh(eligible: Bool, now: Date) -> Bool {
        defer { lastSample = now }
        if !eligible || lastSample.map({ !(0...15).contains(now.timeIntervalSince($0)) }) == true {
            since = nil
        }
        guard eligible else { return false }
        if since == nil { since = now }
        guard let since, now.timeIntervalSince(since) >= 120,
              lastAttempt.map({ now.timeIntervalSince($0) >= 900 }) ?? true else { return false }
        lastAttempt = now
        return true
    }

    // The helper starts its own cooldown after completing the request.
    // Anchor our cooldown to the reply, not the earlier dispatch time.
    mutating func finished(now: Date) {
        lastAttempt = now
    }
}

@MainActor @Observable
final class BackpackMonitor {
    let internet = InternetCheck()
    let connections = AgentConnections()
    private(set) var power = BackpackPower()
    private(set) var powerWarning = false
    private(set) var lastRefresh: Bool?
    private(set) var hasReport = false

    var checkInternet: Bool {
        didSet {
            Prefs.set(checkInternet, "backpack.checkInternet")
            if !checkInternet { internet.update(enabled: false, pathAvailable: false, now: .now) }
        }
    }
    var repairWiFi: Bool { didSet { Prefs.set(repairWiFi, "backpack.repairWiFi") } }
    var expectAC: Bool { didSet { Prefs.set(expectAC, "backpack.expectAC") } }
    var watchAgents: Bool {
        didSet {
            Prefs.set(watchAgents, "backpack.watchAgents")
            if !watchAgents { connections.update(enabled: false, now: .now) }
        }
    }
    var alerts: Bool {
        didSet {
            Prefs.set(alerts, "backpack.alerts")
            if alerts { Notifier.requestPermission() }
        }
    }
    var saveReports: Bool {
        didSet {
            if !saveReports { store.save([], flush: true) }
        }
    }

    private let store: BackpackStore
    @ObservationIgnored private var history: BackpackHistory
    @ObservationIgnored private var saved = Date.distantPast
    @ObservationIgnored private var observed = Date.distantPast
    @ObservationIgnored private var lastRoute: NetworkState?
    @ObservationIgnored private var incident = false
    @ObservationIgnored private var disconnectedSince: Date?
    @ObservationIgnored private var lastAlert = Date.distantPast
    @ObservationIgnored private var recovery = RecoveryPolicy()
    @ObservationIgnored private var refreshEvent: Bool?
    @ObservationIgnored private var session = UUID()
    @ObservationIgnored private var lastMorning: Date?
    private var revision = 0

    init() {
        let d = UserDefaults.standard
        checkInternet = d.object(forKey: "backpack.checkInternet") as? Bool ?? true
        repairWiFi = d.bool(forKey: "backpack.repairWiFi")
        expectAC = d.bool(forKey: "backpack.expectAC")
        watchAgents = d.bool(forKey: "backpack.watchAgents")
        alerts = d.object(forKey: "backpack.alerts") as? Bool ?? true
        let saving = d.object(forKey: Prefs.keepHistory) as? Bool ?? true
        saveReports = saving
        let url = History.url.deletingLastPathComponent().appendingPathComponent("backpack.json")
        store = BackpackStore(url: url)
        history = BackpackHistory(data: saving ? try? Data(contentsOf: url) : nil)
        hasReport = !history.segments.isEmpty
        if FileManager.default.fileExists(atPath: url.path) {
            store.save(saveReports ? history.segments : [])
        }
    }

    var issue: String? {
        if internet.state == .offline { return "Internet unreachable" }
        if powerWarning { return power.state == .draining ? "Battery draining on AC" : "Running on battery" }
        if connections.codex == .disconnected { return "Codex disconnected" }
        if connections.claude == .disconnected { return "Claude disconnected" }
        return nil
    }

    func report(overnight: Bool) -> BackpackReport {
        _ = revision
        return history.report(overnight: overnight, now: .now)
    }

    func clear() {
        history = BackpackHistory()
        store.save([], flush: true)
        hasReport = false
        revision &+= 1
    }

    private func persist(now: Date, flush: Bool = false) {
        history.trim(now: now)
        hasReport = !history.segments.isEmpty
        if saveReports { store.save(history.segments, flush: flush) }
        saved = now
        revision &+= 1
    }

    func end() {
        let now = Date.now
        session = UUID()
        history.end(at: now)
        internet.update(enabled: false, pathAvailable: false, now: now)
        connections.update(enabled: false, now: now)
        power = BackpackPower()
        powerWarning = false
        incident = false
        disconnectedSince = nil
        lastRoute = nil
        refreshEvent = nil
        lastRefresh = nil
        recovery = RecoveryPolicy()
        persist(now: now, flush: true)
    }

    func sample(_ r: PowerReading, awake: AwakeController, now: Date) {
        guard awake.lidArmed else {
            if hasReport && now.timeIntervalSince(saved) > 300 { persist(now: now) }
            return
        }
        let route = awake.network
        if lastRoute == nil, alerts { Notifier.requestPermission() }
        internet.update(enabled: checkInternet, pathAvailable: route.online, now: now)
        if let lastRoute, lastRoute.online, route.online, lastRoute.kind != route.kind { internet.checkNow() }
        lastRoute = route
        connections.update(enabled: watchAgents, now: now)

        let warn = power.update(external: r.external, batteryWatts: r.battery, percent: r.percent, now: now, expectAC: expectAC)
        if power.state == .external { powerWarning = false }
        if warn {
            powerWarning = true
            if alerts {
                Notifier.post(id: "backpack.power",
                              title: r.external ? "Charger can’t keep up" : "Backpack is running on battery",
                              body: "Check the power cable and adapter. Battery at \(r.percent)%. Backpack stops at \(awake.minBattery)%.")
            }
        }
        updateConnectivity(now: now)
        if recovery.shouldRefresh(eligible: repairWiFi && checkInternet && internet.state == .offline
                                  && route.online && route.kind == "Wi-Fi", now: now) {
            awake.refreshWiFi { [weak self, session] sent in
                guard let self, session == self.session else { return }
                self.recovery.finished(now: .now)
                self.lastRefresh = sent
                self.refreshEvent = sent
                if sent && self.checkInternet { self.internet.checkNow() }
            }
        }
        let segment = BackpackSegment(start: now, end: now, internet: internet.state, power: power.state,
                                      codex: connections.codex, claude: connections.claude,
                                      lidClosed: awake.lidClosed, startPercent: r.percent, endPercent: r.percent,
                                      refreshSent: refreshEvent)
        refreshEvent = nil
        let changed = history.observe(segment)
        if changed || now.timeIntervalSince(saved) >= 300 { persist(now: now) }
        if now.timeIntervalSince(observed) >= 30 {
            observed = now
            revision &+= 1
            morningSummary(now: now)
        }
    }

    private func updateConnectivity(now: Date) {
        let offline = internet.state == .offline
        let agent = connections.codex == .disconnected ? "Codex" : "Claude"
        let disconnected = connections.codex == .disconnected || connections.claude == .disconnected
        guard offline || disconnected else {
            if incident, alerts, internet.state == .online, !disconnected {
                Notifier.post(id: "backpack.connection", title: "Internet check succeeded",
                              body: "Review the Backpack report and check whether interrupted tasks need to resume.")
            }
            incident = false
            disconnectedSince = nil
            return
        }
        if disconnectedSince == nil { disconnectedSince = now }
        guard !incident, offline || now.timeIntervalSince(disconnectedSince ?? now) >= 30,
              now.timeIntervalSince(lastAlert) >= 600, alerts else { return }
        lastAlert = now
        incident = true
        Notifier.post(id: "backpack.connection", title: offline ? "Internet unreachable" : "\(agent) disconnected",
                      body: offline ? "Power Watch is retrying. Cloud work may be interrupted."
                      : "Check your agents. Open the Backpack report for the connection timeline.")
    }

    private func morningSummary(now: Date) {
        let calendar = Calendar.current
        guard alerts, calendar.component(.hour, from: now) == 9,
              lastMorning.map({ !calendar.isDate($0, inSameDayAs: now) }) ?? true else { return }
        lastMorning = now
        let night = history.report(overnight: true, now: now)
        let seconds = night.segments.reduce(0.0) { $0 + $1.end.timeIntervalSince($1.start) }
        guard seconds >= 3600 else { return }
        let interrupted = night.hasInterruption
        Notifier.post(id: "backpack.morning", title: "Overnight report ready",
                      body: interrupted ? "Connection interruptions detected. Review the timeline before resuming work."
                      : "Review last night’s power and connection history.")
    }
}
