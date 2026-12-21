import AppKit
import Observation
import UserNotifications

// MARK: - Samples and ranges

struct PowerSample: Identifiable {
    var id: Date { date }
    let date: Date
    let wall: Double
    let battery: Double
    let mac: Double
    var ai: Double = 0  // W used by AI agent processes
    var gap = false   // synthetic zero point that marks missing data (Mac asleep, app not running)
}

enum TimeRange: String, CaseIterable, Identifiable {
    case m1 = "1m", m5 = "5m", m15 = "15m", h1 = "1h", h6 = "6h", h24 = "24h"
    var id: String { rawValue }
    var seconds: TimeInterval {
        switch self {
        case .m1: 60
        case .m5: 300
        case .m15: 900
        case .h1: 3600
        case .h6: 21600
        case .h24: 86400
        }
    }
}

struct ChartData {
    var points: [PowerSample]
    var start: Date
    var end: Date
    var averageIn: Double?
    var maxIn: Double?
    var energyIn: Double   // Wh
}

enum MenuBarStyle: String, CaseIterable, Identifiable {
    case power, mac, percent, both, icon
    var id: String { rawValue }
    var title: String {
        switch self {
        case .power: "Live power"
        case .mac: "Mac usage"
        case .percent: "Battery charge"
        case .both: "Live power and charge"
        case .icon: "Icon only"
        }
    }

    func label(for reading: PowerReading) -> String {
        let percent = "\(reading.percent)%"
        guard self != .icon else { return "" }
        guard self != .percent, !reading.external || reading.telemetry else { return percent }
        let power = self == .mac ? reading.mac : reading.sourceWatts
        let watts = "\(Int(power.rounded())) W"
        return self == .both ? "\(watts) · \(percent)" : watts
    }
}

extension PowerReading {
    var sourceWatts: Double { external ? wall : max(0, -battery) }
}

/// Totals since the charger was connected (or disconnected), or since the app started.
struct Session: Equatable {
    var start: Date
    var external: Bool
    var startPercent: Int
    var energyIn: Double = 0        // Wh from the charger
    var energyBattery: Double = 0   // Wh into the battery (charger) or out of it (battery)
    var energyMac: Double = 0       // Wh the Mac used
    var peak: Double = 0            // highest W in (charger) or out of the battery (battery)
    var seconds: Double = 0
    var average: Double { seconds > 0 ? (external ? energyIn : energyBattery) * 3600 / seconds : 0 }
    var macAverage: Double { seconds > 0 ? energyMac * 3600 / seconds : 0 }
}

// MARK: - Monitor

@Observable
@MainActor
final class PowerMonitor {
    private(set) var current: PowerReading?
    private(set) var info = BatteryInfo()
    private(set) var session: Session?
    private(set) var weakCharger = false
    /// Bumped once per sample while something is on screen; views that chart history read it to refresh.
    private(set) var revision = 0
    /// AI agent processes found in the last scan (every 5 s).
    private(set) var agents: [AgentGroup] = []
    var agentWatts: Double { agents.reduce(0) { $0 + $1.watts } }
    var agentsWorking: Bool { agents.contains { $0.working } }
    let awake = AwakeController()
    var backpack: BackpackMonitor { awake.backpack }
    // Menu bar label state, only written when it actually changes.
    private(set) var menuText = ""
    private(set) var menuSymbol = "bolt.fill"

    var menuStyle: MenuBarStyle {
        didSet { Prefs.set(menuStyle.rawValue, Prefs.menuStyle); updateMenu() }
    }
    var keepHistory: Bool {
        didSet {
            Prefs.set(keepHistory, Prefs.keepHistory)
            backpack.saveReports = keepHistory
            if keepHistory { save() } else { History.delete() }
        }
    }
    var alertWeakCharger: Bool {
        didSet { Prefs.set(alertWeakCharger, Prefs.alertWeak); if alertWeakCharger { Notifier.requestPermission() } }
    }
    var alertChargeLimit: Bool {
        didSet { Prefs.set(alertChargeLimit, Prefs.alertLimit); if alertChargeLimit { Notifier.requestPermission() } }
    }
    var agentIdleMinutes: Int {
        didSet { Prefs.set(agentIdleMinutes, Prefs.agentIdle); awake.agentGrace = TimeInterval(agentIdleMinutes * 60) }
    }
    var chargeLimit: Int {
        didSet { Prefs.set(chargeLimit, Prefs.chargeLimit); limitNotified = (current?.percent ?? 0) >= chargeLimit }
    }

    @ObservationIgnored private var samples: [PowerSample] = []
    @ObservationIgnored private let reader = PowerReader()
    @ObservationIgnored private var timer: Timer?
    @ObservationIgnored private var interval: TimeInterval = 0
    @ObservationIgnored private var ticks = 0
    @ObservationIgnored private var visibleViews = 0
    @ObservationIgnored private var lastTick: Date?
    @ObservationIgnored private var lastSave = Date.now
    @ObservationIgnored private var drainSince: Date?
    @ObservationIgnored private var drainStartPercent = 0
    @ObservationIgnored private var weakNotified = false
    @ObservationIgnored private var limitNotified = false
    @ObservationIgnored private let scanner = AgentScanner()
    @ObservationIgnored private var lastAgentScan = Date.distantPast

    static let foregroundInterval: TimeInterval = 1
    static let backgroundInterval: TimeInterval = 5
    static let historyLength: TimeInterval = TimeRange.h24.seconds
    static let saveInterval: TimeInterval = 300

    /// False on Macs without a battery (iMac, Mac mini, Mac Studio, Mac Pro).
    var hasBattery: Bool { reader.available }

    init() {
        let d = UserDefaults.standard
        menuStyle = MenuBarStyle(rawValue: d.string(forKey: Prefs.menuStyle) ?? "") ?? .power
        keepHistory = d.object(forKey: Prefs.keepHistory) as? Bool ?? true
        alertWeakCharger = d.bool(forKey: Prefs.alertWeak)
        alertChargeLimit = d.bool(forKey: Prefs.alertLimit)
        chargeLimit = d.object(forKey: Prefs.chargeLimit) as? Int ?? 80
        agentIdleMinutes = d.object(forKey: Prefs.agentIdle) as? Int ?? 10
        awake.agentGrace = TimeInterval(agentIdleMinutes * 60)

        if keepHistory {
            let cutoff = Date.now.addingTimeInterval(-Self.historyLength)
            samples = History.load().filter { $0.date >= cutoff }
        }
        info = reader.readInfo()
        tick()
        schedule()

        let nc = NotificationCenter.default
        nc.addObserver(forName: NSApplication.willTerminateNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.save(sync: true) }
        }
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.save() }
        }
    }

    func viewAppeared() { visibleViews += 1; schedule(); tick() }
    func viewDisappeared() { visibleViews = max(0, visibleViews - 1); schedule() }

    private func schedule() {
        let wanted = visibleViews > 0 ? Self.foregroundInterval : Self.backgroundInterval
        guard wanted != interval else { return }
        interval = wanted
        timer?.invalidate()
        let t = Timer(timeInterval: wanted, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        t.tolerance = wanted * 0.25
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    private func tick() {
        guard let r = reader.read() else { return }
        let now = Date.now
        // viewAppeared() can call tick() right after a timer tick; skip near-duplicate samples.
        if let lastTick, now.timeIntervalSince(lastTick) < 0.5 { return }
        let dt = lastTick.map { now.timeIntervalSince($0) } ?? 0
        lastTick = now

        ticks += 1
        if ticks % 60 == 0 {
            let i = reader.readInfo()
            if i != info { info = i }
        }
        if r != current { current = r }

        if now.timeIntervalSince(lastAgentScan) >= 4.5 {
            lastAgentScan = now
            let g = scanner.scan()
            if g != agents { agents = g }
        }
        awake.update(reading: r, agentsWorking: agentsWorking)

        updateSession(r, now: now, dt: dt)
        updateAlerts(r, now: now)
        updateMenu()

        samples.append(PowerSample(date: now, wall: r.wall, battery: r.battery, mac: r.mac, ai: agentWatts))
        // Trim history older than 24 h, in batches rather than every tick.
        if samples.count % 300 == 0 {
            let cutoff = now.addingTimeInterval(-Self.historyLength)
            let idx = firstIndex(atOrAfter: cutoff)
            if idx > 0 { samples.removeFirst(idx) }
        }
        if keepHistory, now.timeIntervalSince(lastSave) > Self.saveInterval { save() }
        if visibleViews > 0 { revision &+= 1 }
    }

    private func updateSession(_ r: PowerReading, now: Date, dt: Double) {
        if session == nil || session?.external != r.external {
            var s = Session(start: now, external: r.external, startPercent: r.percent)
            s.peak = r.external ? r.wall : max(-r.battery, 0)
            session = s
            drainSince = nil
            weakCharger = false
            weakNotified = false
            limitNotified = r.percent >= chargeLimit
            return
        }
        // Ignore long gaps (sleep): they are not time the charger was supplying power.
        guard var s = session, dt > 0, dt < 30 else { return }
        s.seconds += dt
        s.energyMac += r.mac * dt / 3600
        if r.external {
            s.energyIn += r.wall * dt / 3600
            s.energyBattery += max(r.battery, 0) * dt / 3600
            s.peak = max(s.peak, r.wall)
        } else {
            s.energyBattery += max(-r.battery, 0) * dt / 3600
            s.peak = max(s.peak, -r.battery)
        }
        session = s
    }

    private func updateAlerts(_ r: PowerReading, now: Date) {
        // Too weak: a charger is connected, but the battery goes down for 2 minutes without a break
        // and the charge percent does not go up. This includes a charger that supplies 0 W (for example
        // a 5 V USB port). Short load peaks above the charger power do not count: macOS updates the
        // battery values only every 30-60 s, so one peak can stay in the readings for a long time.
        let draining = r.external && r.battery < -0.5 && r.percent < 100
        if draining {
            if drainSince == nil { drainSince = now; drainStartPercent = r.percent }
        } else {
            drainSince = nil
        }
        let weak = drainSince.map { now.timeIntervalSince($0) >= 120 && r.percent <= drainStartPercent } ?? false
        if weak != weakCharger { weakCharger = weak }
        if weak, !weakNotified {
            weakNotified = true
            if alertWeakCharger && !(awake.lidArmed && backpack.alerts) {
                let w = r.charger?.watts ?? 0
                Notifier.post(id: "weak",
                              title: "Charger too weak",
                              body: "The Mac uses \(watts(r.mac, digits: 0)) W. The charger\(w > 0 ? " (\(w) W)" : "") supplies \(watts(r.wall, digits: 0)) W. The battery charge decreases.")
            }
        }

        if r.external, r.percent >= chargeLimit, !limitNotified {
            limitNotified = true
            if alertChargeLimit {
                Notifier.post(id: "limit", title: "Battery at \(r.percent)%", body: "You can disconnect the charger.")
            }
        } else if r.percent < chargeLimit - 2 {
            limitNotified = false
        }
    }

    private func updateMenu() {
        guard let r = current else { return }
        let text = menuStyle.label(for: r)
        let symbol: String
        if weakCharger {
            symbol = "bolt.trianglebadge.exclamationmark.fill"
        } else if r.external {
            symbol = r.charging ? "bolt.fill" : "powerplug.fill"
        } else {
            symbol = batterySymbol(r.percent)
        }
        if text != menuText { menuText = text }
        if symbol != menuSymbol { menuSymbol = symbol }
    }

    // MARK: History

    private func firstIndex(atOrAfter date: Date) -> Int {
        var lo = 0, hi = samples.count
        while lo < hi {
            let mid = (lo + hi) / 2
            if samples[mid].date < date { lo = mid + 1 } else { hi = mid }
        }
        return lo
    }

    /// Samples in range, averaged into at most `maxPoints` time buckets. Missing data shows as zero.
    func chartData(_ range: TimeRange, maxPoints: Int = 180) -> ChartData {
        _ = revision  // register dependency for Observation
        let end = Date.now
        let start = end.addingTimeInterval(-range.seconds)
        let slice = samples[firstIndex(atOrAfter: start)...]
        let gapLimit = max(20, range.seconds / Double(maxPoints) * 2.5)

        // Totals over the raw samples.
        var energy = 0.0, sumW = 0.0, sumT = 0.0, peak: Double?
        var prev: PowerSample?
        for s in slice {
            if let p = prev {
                let dt = s.date.timeIntervalSince(p.date)
                if dt < gapLimit { energy += s.wall * dt / 3600; sumW += s.wall * dt; sumT += dt }
            }
            peak = max(peak ?? 0, s.wall)
            prev = s
        }

        var points: [PowerSample] = []
        if slice.count <= maxPoints {
            points = Array(slice)
        } else {
            let width = range.seconds / Double(maxPoints)
            var bucket = -1, n = 0.0, w = 0.0, b = 0.0, m = 0.0, a = 0.0
            var last = end
            func flush() {
                guard n > 0 else { return }
                points.append(PowerSample(date: last, wall: w / n, battery: b / n, mac: m / n, ai: a / n))
            }
            for s in slice {
                let i = Int(s.date.timeIntervalSince(start) / width)
                if i != bucket { flush(); bucket = i; n = 0; w = 0; b = 0; m = 0; a = 0 }
                n += 1; w += s.wall; b += s.battery; m += s.mac; a += s.ai; last = s.date
            }
            flush()
        }

        // Drop to zero across gaps so the chart does not draw a line through missing time.
        var out: [PowerSample] = []
        out.reserveCapacity(points.count + 8)
        for p in points {
            if let q = out.last, p.date.timeIntervalSince(q.date) > gapLimit {
                out.append(PowerSample(date: q.date.addingTimeInterval(0.5), wall: 0, battery: 0, mac: 0, gap: true))
                out.append(PowerSample(date: p.date.addingTimeInterval(-0.5), wall: 0, battery: 0, mac: 0, gap: true))
            }
            out.append(p)
        }

        return ChartData(points: out, start: start, end: end,
                         averageIn: sumT > 0 ? sumW / sumT : nil, maxIn: peak, energyIn: energy)
    }

    var historyStart: Date? { samples.first?.date }

    func clearHistory() {
        samples.removeAll()
        backpack.clear()
        History.delete()
        revision &+= 1
    }

    func csv() -> String {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        var lines = ["time,power_in_w,battery_w,mac_w,ai_agents_w"]
        lines.reserveCapacity(samples.count + 1)
        for s in samples {
            lines.append("\(f.string(from: s.date)),\(watts(s.wall, digits: 2)),\(watts(s.battery, digits: 2)),\(watts(s.mac, digits: 2)),\(watts(s.ai, digits: 2))")
        }
        return lines.joined(separator: "\n") + "\n"
    }

    func save(sync: Bool = false) {
        guard keepHistory else { return }
        lastSave = .now
        let data = History.encode(samples)
        if sync {
            History.write(data)
        } else {
            DispatchQueue.global(qos: .utility).async { History.write(data) }
        }
    }
}

func batterySymbol(_ percent: Int) -> String {
    switch percent {
    case 88...: "battery.100percent"
    case 63..<88: "battery.75percent"
    case 38..<63: "battery.50percent"
    case 13..<38: "battery.25percent"
    default: "battery.0percent"
    }
}

// MARK: - Preferences

enum Prefs {
    static let menuStyle = "menuStyle"
    static let keepHistory = "keepHistory"
    static let alertWeak = "alertWeakCharger"
    static let alertLimit = "alertChargeLimit"
    static let chargeLimit = "chargeLimit"
    static let range = "range"
    static let agentIdle = "agentIdleMinutes"
    static let keepDisplay = "keepDisplayOn"
    static let minBattery = "minBattery"
    static let requireHotspot = "requireHotspot"

    static func set(_ value: Any, _ key: String) { UserDefaults.standard.set(value, forKey: key) }
}

// MARK: - History file
//
// ~/Library/Application Support/Power Watch/history.bin
// "PWH2" then 24-byte records: Float64 time (reference date) + Float32 wall, battery, mac, ai.
// Version 1.0 files ("PWH1", 20-byte records without ai) still load.

enum History {
    static var url: URL {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Power Watch", isDirectory: true)
        return dir.appendingPathComponent("history.bin")
    }
    private static let magic = Data("PWH2".utf8)
    private static let magicV1 = Data("PWH1".utf8)

    static func encode(_ samples: [PowerSample]) -> Data {
        var data = Data(capacity: magic.count + samples.count * 24)
        data.append(magic)
        for s in samples {
            var t = s.date.timeIntervalSinceReferenceDate.bitPattern.littleEndian
            var w = Float(s.wall).bitPattern.littleEndian
            var b = Float(s.battery).bitPattern.littleEndian
            var m = Float(s.mac).bitPattern.littleEndian
            var a = Float(s.ai).bitPattern.littleEndian
            withUnsafeBytes(of: &t) { data.append(contentsOf: $0) }
            withUnsafeBytes(of: &w) { data.append(contentsOf: $0) }
            withUnsafeBytes(of: &b) { data.append(contentsOf: $0) }
            withUnsafeBytes(of: &m) { data.append(contentsOf: $0) }
            withUnsafeBytes(of: &a) { data.append(contentsOf: $0) }
        }
        return data
    }

    static func write(_ data: Data) {
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: url, options: .atomic)
        } catch {
            NSLog("Power Watch: could not save history: \(error)")
        }
    }

    static func load() -> [PowerSample] {
        guard let data = try? Data(contentsOf: url) else { return [] }
        let head = data.prefix(4)
        guard head == magic || head == magicV1 else { return [] }
        let recordSize = head == magic ? 24 : 20
        let body = data.dropFirst(4)
        let count = body.count / recordSize
        var out: [PowerSample] = []
        out.reserveCapacity(count)
        body.withUnsafeBytes { raw in
            for i in 0..<count {
                let o = i * recordSize
                let t = Double(bitPattern: UInt64(littleEndian: raw.loadUnaligned(fromByteOffset: o, as: UInt64.self)))
                func f(_ k: Int) -> Double {
                    Double(Float(bitPattern: UInt32(littleEndian: raw.loadUnaligned(fromByteOffset: o + 8 + k * 4, as: UInt32.self))))
                }
                out.append(PowerSample(date: Date(timeIntervalSinceReferenceDate: t), wall: f(0), battery: f(1), mac: f(2),
                                       ai: recordSize == 24 ? f(3) : 0))
            }
        }
        return out.sorted { $0.date < $1.date }
    }

    static func delete() { try? FileManager.default.removeItem(at: url) }
}

// MARK: - Notifications

enum Notifier {
    static func requestPermission() {
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, error in
            if let error { NSLog("Power Watch: notification permission: \(error)") }
        }
    }

    static func post(id: String, title: String, body: String) {
        let c = UNMutableNotificationContent()
        c.title = title
        c.body = body
        c.sound = .default
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: id, content: c, trigger: nil)) { error in
            if let error { NSLog("Power Watch: notification: \(error)") }
        }
    }
}
