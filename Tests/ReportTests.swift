import Foundation
@testable import PowerWatch

@main
struct ReportTests {
    static func main() throws {
        let zero = ISO8601DateFormatter().date(from: "2026-12-21T06:25:00Z")!
        var local = Calendar(identifier: .gregorian)
        local.timeZone = TimeZone(identifier: "America/Phoenix")!
        var history = BackpackHistory()
        func sample(_ t: TimeInterval, _ internet: InternetCheck.State,
                    power: BackpackPower.State = .external, percent: Int = 80,
                    refresh: Bool? = nil) -> BackpackSegment {
            BackpackSegment(start: zero + t, end: zero + t, internet: internet, power: power,
                            codex: .unknown, claude: .disconnected, lidClosed: true,
                            startPercent: percent, endPercent: percent, refreshSent: refresh)
        }
        precondition(history.observe(sample(0, .checking)))
        precondition(history.observe(sample(5, .online)))
        precondition(!history.observe(sample(10, .online)))
        precondition(history.observe(sample(15, .offline)))
        precondition(history.observe(sample(20, .offline, power: .battery, percent: 79)))
        precondition(history.observe(sample(25, .offline, power: .battery, percent: 79, refresh: false)))
        precondition(!history.observe(sample(30, .offline, power: .battery, percent: 79)))
        precondition(history.observe(sample(120, .online))) // no samples for 90s
        history.end(at: zero + 125)
        let report = history.report(overnight: true, now: zero + 40000, calendar: local)
        precondition(!report.isLive && report.segments.count == 6)
        precondition(local.component(.hour, from: report.start) == 20 && local.component(.hour, from: report.end) == 9)
        let duration = { (s: [BackpackSegment]) in s.reduce(0.0) { $0 + $1.end.timeIntervalSince($1.start) } }
        precondition(duration(report.segments) == 35)
        precondition(duration(report.segments.filter { $0.internet == .offline }) == 15)
        precondition(duration(report.segments.filter { $0.power == .battery }) == 10)
        precondition(report.segments.filter { $0.refreshSent == false }.count == 1)
        precondition(history.report(overnight: false, now: zero + 125, calendar: local).segments == report.segments)
        let data = try JSONEncoder().encode(history.segments)
        var restored = BackpackHistory(data: data, now: zero + 126)
        precondition(restored.segments == report.segments && !restored.active)
        precondition(restored.observe(sample(129, .online)))
        precondition(restored.segments[5].end == zero + 125)
        precondition(restored.observe(sample(119, .offline))) // clock moved backwards
        precondition(restored.segments.last?.start == zero + 119)
        precondition(BackpackHistory(data: Data([0xff])).segments.isEmpty)
        precondition(BackpackHistory(data: data, now: zero + 87000).segments.isEmpty)
        let clipped = BackpackHistory(data: data, now: zero + 86408)
        precondition(clipped.segments.first?.start == zero + 8)
        let url = URL(fileURLWithPath: CommandLine.arguments[1]).appendingPathComponent("test-report.json")
        let store = BackpackStore(url: url)
        store.save(report.segments)
        store.save([], flush: true)
        precondition(!FileManager.default.fileExists(atPath: url.path))
        var policy = RecoveryPolicy()
        var requests: [Int] = []
        for t in stride(from: 0, through: 1800, by: 5) {
            if policy.shouldRefresh(eligible: t != 200, now: zero + Double(t)) { requests.append(t) }
        }
        precondition(requests == [120, 1020])
        precondition(!policy.shouldRefresh(eligible: true, now: zero + 5000)) // blind gap
        precondition(!policy.shouldRefresh(eligible: false, now: zero + 5005))
        print("Backpack report, retention, recovery and erase tests passed")
    }
}
