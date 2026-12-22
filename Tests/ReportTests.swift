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
        var sustained = RecoveryPolicy()
        var repeated: [Int] = []
        for t in stride(from: 0, through: 3600, by: 5) {
            if sustained.shouldRefresh(eligible: true, now: zero + Double(t)) { repeated.append(t) }
        }
        precondition(repeated == [120, 1020, 1920, 2820])
        precondition(!sustained.shouldRefresh(eligible: true, now: zero + 5000))
        for t in stride(from: 5005, to: 5120, by: 5) {
            precondition(!sustained.shouldRefresh(eligible: true, now: zero + Double(t)))
        }
        precondition(sustained.shouldRefresh(eligible: true, now: zero + 5120))
        var completion = RecoveryPolicy()
        for t in stride(from: 0, to: 120, by: 5) {
            precondition(!completion.shouldRefresh(eligible: true, now: zero + Double(t)))
        }
        precondition(completion.shouldRefresh(eligible: true, now: zero + 120))
        completion.finished(now: zero + 122)
        for t in stride(from: 125, through: 1020, by: 5) {
            precondition(!completion.shouldRefresh(eligible: true, now: zero + Double(t)))
        }
        precondition(completion.shouldRefresh(eligible: true, now: zero + 1025))
        var coverage = BackpackHistory()
        var online = sample(0, .online)
        online.claude = .connected
        _ = coverage.observe(online)
        online.start = zero + 5
        online.end = online.start
        _ = coverage.observe(online)
        coverage.end(at: zero + 10)
        _ = coverage.observe(sample(100, .offline))
        _ = coverage.observe(sample(200, .online))
        let gaps = coverage.report(overnight: false, now: zero + 200, calendar: local)
        precondition(gaps.coverage(at: zero - 5) == .unrecorded)
        precondition(gaps.coverage(at: zero + 5) == .recorded)
        precondition(gaps.coverage(at: zero + 50) == .notMonitoring)
        precondition(gaps.coverage(at: zero + 150) == .unrecorded)
        precondition(gaps.recordedSeconds == 10)
        precondition(gaps.unrecordedSeconds == 86400 - 10)
        precondition(!gaps.hasInterruption) // an isolated zero-duration reading
        precondition(!coverage.report(overnight: false, now: zero + 216).isLive)
        let restoredGaps = BackpackHistory(data: try JSONEncoder().encode(coverage.segments), now: zero + 200)
        precondition(restoredGaps.report(overnight: false, now: zero + 200).coverage(at: zero + 50) == .notMonitoring)
        precondition(report.hasInterruption)
        precondition(report.coverage(at: zero + 75) == .unrecorded)
        precondition(report.coverage(at: zero + 130) == .notMonitoring)
        precondition(!policy.shouldRefresh(eligible: true, now: zero + 5000)) // blind gap
        precondition(!policy.shouldRefresh(eligible: false, now: zero + 5005))
        print("Backpack report, retention, recovery and erase tests passed")
    }
}
