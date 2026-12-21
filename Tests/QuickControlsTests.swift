@testable import PowerWatch

@main
struct QuickControlsTests {
    static func main() {
        var r = PowerReading(wall: 0, battery: -23.3, mac: 24.6, telemetry: true, external: false,
                             charging: false, fullyCharged: false, percent: 74)
        precondition(MenuBarStyle.power.label(for: r) == "23 W")
        precondition(MenuBarStyle.mac.label(for: r) == "25 W")
        precondition(MenuBarStyle.both.label(for: r) == "23 W · 74%")
        precondition(MenuBarStyle.percent.label(for: r) == "74%")
        precondition(MenuBarStyle.icon.label(for: r) == "")
        r.external = true
        r.wall = 58.6
        r.battery = 34.0
        precondition(MenuBarStyle.power.label(for: r) == "59 W")
        precondition(MenuBarStyle.mac.label(for: r) == "25 W")
        precondition(MenuBarStyle.both.label(for: r) == "59 W · 74%")
        r.telemetry = false
        for style in MenuBarStyle.allCases where style != .icon {
            precondition(style.label(for: r) == "74%")
        }
        precondition(MenuBarStyle.icon.label(for: r) == "")
        for mode in AwakeMode.allCases where mode != .always {
            precondition(mode.togglingPersistent(backpack: false) == .always)
            precondition(mode.togglingPersistent(backpack: true) == .always)
        }
        precondition(AwakeMode.always.togglingPersistent(backpack: true) == .agents)
        precondition(AwakeMode.always.togglingPersistent(backpack: false) == .off)
        print("Quick Controls tests passed")
    }
}
