import Foundation

/// Only changes in these coarse states are retained. No host, network name, IP,
/// process identifiers, request content or log messages enter the report.
struct BackpackSegment: Codable, Equatable {
    var start: Date
    var end: Date
    var internet: InternetCheck.State
    var power: BackpackPower.State
    var codex: AgentConnections.State
    var claude: AgentConnections.State
    var lidClosed: Bool
    var startPercent: Int
    var endPercent: Int
    var refreshSent: Bool?

    func matches(_ other: Self) -> Bool {
        internet == other.internet && power == other.power && codex == other.codex
            && claude == other.claude && lidClosed == other.lidClosed
    }

    func clipped(to range: DateInterval) -> Self? {
        guard start <= range.end, end >= range.start else { return nil }
        var segment = self
        if start < range.start {
            segment.start = range.start
            segment.refreshSent = nil
            segment.startPercent = endPercent
        }
        if end > range.end {
            segment.end = range.end
            segment.endPercent = startPercent
        }
        return segment
    }
}

struct BackpackReport {
    let start: Date
    let end: Date
    let segments: [BackpackSegment]
    let isLive: Bool
}

struct BackpackHistory {
    static let retention: TimeInterval = 24 * 3600
    private static let limit = 4096
    private(set) var segments: [BackpackSegment] = []
    // Never resume the last segment after a restart, even if it was very recent.
    private(set) var active = false

    init(data: Data? = nil, now: Date = .now) {
        guard let data, data.count < 2_000_000,
              let decoded = try? JSONDecoder().decode([BackpackSegment].self, from: data) else { return }
        let range = DateInterval(start: now - Self.retention, end: now)
        for item in decoded.suffix(Self.limit) {
            guard item.end >= item.start, (0...100).contains(item.startPercent),
                  (0...100).contains(item.endPercent), let clipped = item.clipped(to: range),
                  clipped.start >= (segments.last?.end ?? range.start) else { continue }
            segments.append(clipped)
        }
    }

    mutating func trim(now: Date) {
        let cutoff = now - Self.retention
        let drop = segments.prefix(while: { $0.end < cutoff }).count
        if drop > 0 { segments.removeFirst(drop) }
        if segments.count > Self.limit { segments.removeFirst(segments.count - Self.limit) }
        if let first = segments.first, first.start < cutoff,
           let clipped = first.clipped(to: DateInterval(start: cutoff, end: now)) {
            segments[0] = clipped
        }
    }

    /// Close the previous interval only when a sample confirms continuity.
    /// Missing time is a gap. It cannot count as either success or an outage.
    mutating func observe(_ sample: BackpackSegment) -> Bool {
        let now = sample.start
        if let last = segments.last, now < last.end {
            segments.removeAll { $0.start > now }
            if !segments.isEmpty { segments[segments.count - 1].end = now }
            active = false
        }
        if active, let last = segments.last, now.timeIntervalSince(last.end) <= 15 {
            let i = segments.count - 1
            segments[i].end = now
            if last.matches(sample), sample.refreshSent == nil, last.endPercent == sample.endPercent {
                return false
            }
        }
        segments.append(sample)
        active = true
        trim(now: now)
        return true
    }

    mutating func end(at now: Date) {
        if active, let last = segments.last, (0...15).contains(now.timeIntervalSince(last.end)) {
            segments[segments.count - 1].end = now
        }
        active = false
    }

    func report(overnight: Bool, now: Date, calendar: Calendar = .current) -> BackpackReport {
        var start = now - Self.retention
        var end = now
        if overnight {
            let today = calendar.startOfDay(for: now)
            let evening = calendar.component(.hour, from: now) >= 20
            let night = evening ? today : calendar.date(byAdding: .day, value: -1, to: today)!
            start = calendar.date(bySettingHour: 20, minute: 0, second: 0, of: night)!
            let morning = calendar.date(byAdding: .day, value: 1, to: night)!
            end = min(now, calendar.date(bySettingHour: 9, minute: 0, second: 0, of: morning)!)
        }
        let range = DateInterval(start: start, end: end)
        return BackpackReport(start: start, end: end, segments: segments.compactMap { $0.clipped(to: range) },
                              isLive: active && end == now)
    }
}

/// Use a single writer so erasing a report wins over an in-flight save.
final class BackpackStore {
    private let queue = DispatchQueue(label: "PowerWatch.report", qos: .utility)
    let url: URL

    init(url: URL) { self.url = url }

    func save(_ items: [BackpackSegment], flush: Bool = false) {
        let write: @Sendable () -> Void = { [url] in
            if items.isEmpty {
                try? FileManager.default.removeItem(at: url)
                return
            }
            do {
                try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
                let data = try JSONEncoder().encode(items)
                try data.write(to: url, options: .atomic)
            } catch { NSLog("Power Watch could not save the Backpack report.") }
        }
        if flush { queue.sync(execute: write) } else { queue.async(execute: write) }
    }
}
