import Foundation

/// One instance per Backpack session. A single incident can start with a
/// weak charger and continue with the charger disconnected, or vice versa.
struct BackpackPower {
    enum State: String, Codable { case unknown, external, battery, draining }
    private(set) var state: State = .unknown

    private var lastSample: Date?
    private var lostSince: Date?
    private var connectedSince: Date?
    private var healthySince: Date?
    private var drain: (since: Date, percent: Int)?
    private var notified = false

    /// Returns true once for a confirmed power issue. Starting on battery
    /// counts as intentional unless the user explicitly expects AC power.
    mutating func update(external: Bool, batteryWatts: Double, percent: Int,
                         now: Date, expectAC: Bool = false) -> Bool {
        if let lastSample, !(0...15).contains(now.timeIntervalSince(lastSample)) {
            // A sample gap or clock jump cannot confirm a pending transition.
            lostSince = nil
            connectedSince = nil
            healthySince = nil
            drain = nil
        }
        lastSample = now
        if state == .unknown { state = external ? .external : .battery }

        if !external {
            connectedSince = nil
            healthySince = nil
            drain = nil
            let start = lostSince ?? now
            lostSince = start
            guard now.timeIntervalSince(start) >= 10 else { return false }
            let shouldWarn = state != .battery || expectAC
            state = .battery
            guard shouldWarn else { return false }
        } else {
            lostSince = nil
            let start = connectedSince ?? now
            connectedSince = start
            if state == .battery, now.timeIntervalSince(start) >= 10 { state = .external }

            // Idle at a charge limit and short load spikes are normal.
            // Confirm sustained discharge with a measured drop in charge.
            if batteryWatts < -0.5 {
                healthySince = nil
                if let drain, percent <= drain.percent {
                    guard now.timeIntervalSince(drain.since) >= 120,
                          percent < drain.percent else { return false }
                    state = .draining
                } else {
                    drain = (now, percent)
                    return false
                }
            } else {
                drain = nil
                let recovery = healthySince ?? now
                healthySince = recovery
                if now.timeIntervalSince(recovery) >= 10 {
                    state = .external
                    notified = false
                }
                return false
            }
        }

        guard !notified else { return false }
        notified = true
        return true
    }
}
