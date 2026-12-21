import Foundation

@main
struct BackpackPowerTests {
    static func main() {
        var power = BackpackPower()
        func sample(_ seconds: Int, ac: Bool, watts: Double = 0, percent: Int = 80,
                    expectAC: Bool = false, alert: Bool = false) {
            let warned = power.update(external: ac, batteryWatts: watts, percent: percent,
                                      now: Date(timeIntervalSince1970: Double(seconds)), expectAC: expectAC)
            precondition(warned == alert, "Unexpected alert behavior at \(seconds)s")
        }

        precondition(power.state == .unknown)
        sample(0, ac: false)
        precondition(power.state == .battery)
        sample(10, ac: false)
        sample(15, ac: true)
        sample(20, ac: false)
        sample(30, ac: false)
        precondition(power.state == .battery)
        sample(35, ac: true)
        sample(45, ac: true)
        precondition(power.state == .external)
        sample(50, ac: false)
        sample(59, ac: false)
        precondition(power.state == .external)
        sample(60, ac: true)
        sample(65, ac: false)
        sample(75, ac: false, alert: true)
        precondition(power.state == .battery)
        sample(80, ac: true)
        sample(85, ac: false)
        sample(95, ac: false)
        sample(100, ac: true)
        sample(110, ac: true)
        sample(115, ac: false)
        sample(125, ac: false, alert: true)

        // Starting on battery with an explicit AC requirement.
        power = BackpackPower()
        sample(0, ac: false, expectAC: true)
        sample(10, ac: false, expectAC: true, alert: true)
        sample(20, ac: false, expectAC: true)

        // A gap and a backward clock jump both restart the debounce.
        power = BackpackPower()
        sample(0, ac: true)
        precondition(power.state == .external)
        sample(5, ac: false)
        sample(180, ac: false)
        sample(160, ac: false)
        sample(170, ac: false, alert: true)
        sample(400, ac: false)

        // Full battery, optimized charging and stale negative telemetry.
        power = BackpackPower()
        for t in stride(from: 0, through: 150, by: 5) { sample(t, ac: true, watts: -1, percent: 100) }
        for t in stride(from: 155, through: 300, by: 5) { sample(t, ac: true, watts: -0.2) }
        for t in stride(from: 305, through: 455, by: 5) { sample(t, ac: true, watts: -2) }
        precondition(power.state == .external)
        sample(460, ac: true, watts: -2, percent: 79, alert: true)
        precondition(power.state == .draining)
        sample(465, ac: true, watts: -2, percent: 79)
        sample(470, ac: false)
        sample(480, ac: false)
        precondition(power.state == .battery)
        sample(485, ac: true)
        sample(495, ac: true)
        precondition(power.state == .external)
        for t in stride(from: 500, through: 615, by: 5) {
            sample(t, ac: true, watts: -4, percent: t == 500 ? 80 : 79)
        }
        precondition(power.state == .external)
        sample(620, ac: true, watts: -4, percent: 79, alert: true)
        precondition(power.state == .draining)
        sample(625, ac: true)
        sample(635, ac: true)
        precondition(power.state == .external)
        print("Backpack power source, sustained discharge, recovery and notification tests passed.")
    }
}
