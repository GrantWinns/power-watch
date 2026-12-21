import Foundation

/// A missed renewal must end a session even if the UI is hung or the wall clock changes.
struct Lease {
    static let lifetime: TimeInterval = 60
    let minimum: Int
    let deadline: TimeInterval
    let refreshed: TimeInterval

    func failure(now: TimeInterval, uptime: TimeInterval, onAC: Bool?, charge: Int?, hot: Bool) -> String? {
        guard (5...100).contains(minimum), deadline.isFinite, deadline > now else {
            return "Backpack time expired or invalid limits"
        }
        guard uptime - refreshed < Self.lifetime else { return "Power Watch stopped responding" }
        guard !hot else { return "The Mac is too hot" }
        guard let onAC, let charge, (0...100).contains(charge) else { return "Battery status unavailable" }
        if !onAC && charge <= minimum { return "Battery reached the \(minimum)% limit" }
        return nil
    }
}
