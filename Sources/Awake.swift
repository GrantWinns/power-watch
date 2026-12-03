import AppKit
import IOKit
import IOKit.pwr_mgt
import Network
import Observation

// MARK: - Keep awake
//
// Lid open: an IOKit power assertion stops idle sleep (on charger and on battery).
// Lid closed ("Backpack mode"): macOS always sleeps when the lid closes, unless
// `pmset disablesleep 1` is set. That needs an administrator password. Power Watch starts
// a small root watchdog that turns sleep back on when:
//   - Power Watch asks (stop file), quits or crashes
//   - the battery charge falls to the minimum on battery power
//   - the time limit ends
// If the lid is closed at that moment, the watchdog puts the Mac to sleep at once.
// So sleep never stays off by accident.

enum AwakeMode: String, CaseIterable, Identifiable {
    case off, agents, h1, h3, h8, always
    var id: String { rawValue }
    var title: String {
        switch self {
        case .off: "Off"
        case .agents: "While AI agents work"
        case .h1: "For 1 hour"
        case .h3: "For 3 hours"
        case .h8: "For 8 hours"
        case .always: "Until I turn it off"
        }
    }
    var duration: TimeInterval? {
        switch self {
        case .h1: 3600
        case .h3: 10800
        case .h8: 28800
        default: nil
        }
    }
}

struct NetworkState: Equatable {
    var online = false
    var kind = "Offline"       // Wi-Fi, Ethernet, iPhone hotspot, …
    var symbol = "network.slash"
    var hotspot = false        // phone hotspot (iPhone or Android)
}

@Observable
@MainActor
final class AwakeController {
    private(set) var mode: AwakeMode = .off
    private(set) var until: Date?
    /// The user turned on Backpack mode and the watchdog runs.
    private(set) var lidArmed = false
    /// macOS reports that lid-close sleep is off (from Power Watch or from another tool).
    private(set) var sleepDisabled = false
    private(set) var lidClosed = false
    private(set) var holding = false
    private(set) var stopReason: String?
    private(set) var network = NetworkState()
    /// Agents count as working until this many seconds after their last activity.
    @ObservationIgnored var agentGrace: TimeInterval = 600
    @ObservationIgnored private var hotspotNotified = false

    /// Warn while Backpack mode is on and the Mac is not on a phone hotspot.
    var requireHotspot: Bool {
        didSet { Prefs.set(requireHotspot, Prefs.requireHotspot) }
    }

    /// Backpack mode is on, but the Mac is not on a phone hotspot: it goes offline when you leave this network.
    var hotspotWarning: Bool { lidArmed && requireHotspot && !network.hotspot }

    var keepDisplayOn: Bool {
        didSet { Prefs.set(keepDisplayOn, Prefs.keepDisplay); refreshAssertion(force: true) }
    }
    var minBattery: Int {
        didSet { Prefs.set(minBattery, Prefs.minBattery) }
    }

    @ObservationIgnored private var assertion: IOPMAssertionID = 0
    @ObservationIgnored private var assertionDisplay = false
    @ObservationIgnored private var pathMonitor = NWPathMonitor()
    @ObservationIgnored private var root: io_service_t = 0
    @ObservationIgnored private var agentsLastActive: Date?

    static var stopFile: URL { History.url.deletingLastPathComponent().appendingPathComponent("backpack.stop") }

    init() {
        let d = UserDefaults.standard
        keepDisplayOn = d.bool(forKey: Prefs.keepDisplay)
        minBattery = d.object(forKey: Prefs.minBattery) as? Int ?? 15
        requireHotspot = d.object(forKey: Prefs.requireHotspot) as? Bool ?? true
        root = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOPMrootDomain"))
        readSystem()

        pathMonitor.pathUpdateHandler = { [weak self] path in
            let state = NetworkState(path)
            DispatchQueue.main.async { self?.network = state }
        }
        pathMonitor.start(queue: DispatchQueue(label: "PowerWatch.network", qos: .utility))

        // Release everything at quit. The watchdog also sees the app exit.
        NotificationCenter.default.addObserver(forName: NSApplication.willTerminateNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.releaseAll() }
        }
        Remote.attach(self)
    }

    // MARK: User actions

    func setMode(_ m: AwakeMode) {
        mode = m
        until = m.duration.map { Date.now.addingTimeInterval($0) }
        stopReason = nil
        if m == .agents { agentsLastActive = .now }
        if m == .off, lidArmed { disarmLid(reason: nil) }
        refreshAssertion()
    }

    /// Turns Backpack mode on or off. Turning it on asks for the administrator password.
    func setLidMode(_ on: Bool) {
        if !on { disarmLid(reason: nil); return }
        if mode == .off { setMode(.agents) }
        armLid()
    }

    /// For a Mac that still has lid-close sleep off from an earlier run or another tool.
    func restoreSleep() {
        _ = runAsAdmin("/usr/bin/pmset -a disablesleep 0")
        readSystem()
    }

    // MARK: Tick (called by PowerMonitor every sample)

    func update(reading r: PowerReading?, agentsWorking: Bool) {
        readSystem()
        let now = Date.now
        if agentsWorking { agentsLastActive = now }

        if let until, now >= until { stop("The time ended") }

        if mode != .off, let r, !r.external, r.percent <= minBattery {
            stop("The battery charge is at \(r.percent)%")
        }
        if lidArmed, ProcessInfo.processInfo.thermalState.rawValue >= ProcessInfo.ThermalState.serious.rawValue {
            disarmLid(reason: "The Mac is too hot")
        }
        if mode == .agents, !agentsActive(now) {
            if lidArmed { disarmLid(reason: "The AI agents stopped working") }
        }
        // The watchdog stopped by itself (battery, time) or was killed.
        if lidArmed, !sleepDisabled {
            lidArmed = false
            if stopReason == nil { stopReason = "Lid-closed mode stopped" }
        }
        // One notification each time Backpack mode is on without a hotspot. The banner and the
        // menu bar badge stay until this is corrected.
        if hotspotWarning, !hotspotNotified {
            hotspotNotified = true
            Notifier.post(id: "hotspot", title: "Backpack mode: no phone hotspot",
                          body: network.online
                            ? "The Mac is on \(network.kind). It goes offline when you leave. Connect to your phone hotspot before you close the lid."
                            : "The Mac is offline. Connect to your phone hotspot before you close the lid.")
        } else if !hotspotWarning {
            hotspotNotified = false
        }
        refreshAssertion()
        Remote.writeStatus()
    }

    func agentsActive(_ now: Date = .now) -> Bool {
        guard let t = agentsLastActive else { return false }
        return now.timeIntervalSince(t) < agentGrace
    }

    var isAwake: Bool { holding || lidArmed }

    var statusText: String {
        if lidArmed { return lidClosed ? "Running with the lid closed" : "Ready for the lid to close" }
        switch mode {
        case .off: return sleepDisabled ? "Lid-close sleep is off" : "Normal sleep"
        case .agents: return holding ? "Awake while AI agents work" : "Waiting for AI agents"
        case .always: return "Awake until you turn it off"
        default:
            if let until { return "Awake until \(until.formatted(date: .omitted, time: .shortened))" }
            return "Awake"
        }
    }

    // MARK: Internals

    private func stop(_ reason: String) {
        stopReason = reason
        mode = .off
        until = nil
        if lidArmed { disarmLid(reason: reason) }
        refreshAssertion()
        Notifier.post(id: "awake", title: "Keep awake stopped", body: "\(reason). The Mac can sleep again.")
    }

    private func refreshAssertion(force: Bool = false) {
        let want = (mode == .agents ? agentsActive() : mode != .off) || lidArmed
        if want, assertion != 0, assertionDisplay == keepDisplayOn, !force { holding = true; return }
        if assertion != 0 { IOPMAssertionRelease(assertion); assertion = 0 }
        if want {
            let type = keepDisplayOn ? kIOPMAssertPreventUserIdleDisplaySleep : kIOPMAssertPreventUserIdleSystemSleep
            IOPMAssertionCreateWithName(type as CFString, IOPMAssertionLevel(kIOPMAssertionLevelOn),
                                        "Power Watch: keep awake" as CFString, &assertion)
            assertionDisplay = keepDisplayOn
        }
        let h = assertion != 0
        if h != holding { holding = h }
    }

    private func readSystem() {
        guard root != 0 else { return }
        func flag(_ key: String) -> Bool {
            (IORegistryEntryCreateCFProperty(root, key as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? Bool) ?? false
        }
        let s = flag("SleepDisabled"), l = flag("AppleClamshellState")
        if s != sleepDisabled { sleepDisabled = s }
        if l != lidClosed { lidClosed = l }
    }

    private func armLid() {
        let dir = Self.stopFile.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try? FileManager.default.removeItem(at: Self.stopFile)

        let pid = ProcessInfo.processInfo.processIdentifier
        let deadline = Int((until ?? .distantFuture).timeIntervalSince1970.clamped(to: 0...4_000_000_000))
        let stop = Self.stopFile.path.replacingOccurrences(of: "'", with: "")
        // Root watchdog. It is passed inline (no script file on disk that someone could change).
        let script = """
        /usr/bin/pmset -a disablesleep 1
        (
          while /bin/kill -0 \(pid) 2>/dev/null && [ ! -e '\(stop)' ] && [ $(/bin/date +%s) -lt \(deadline) ]; do
            b=$(/usr/bin/pmset -g batt)
            p=$(echo "$b" | /usr/bin/grep -Eo '[0-9]+%' | /usr/bin/head -1 | /usr/bin/tr -d '%')
            if echo "$b" | /usr/bin/grep -q 'Battery Power' && [ -n "$p" ] && [ "$p" -le \(minBattery) ]; then break; fi
            /bin/sleep 5
          done
          /usr/bin/pmset -a disablesleep 0
          # macOS sleeps only when the lid closes. If it is already closed, sleep now,
          # so the Mac does not stay awake in a bag.
          if /usr/sbin/ioreg -r -k AppleClamshellState -d 1 | /usr/bin/grep -q 'AppleClamshellState. = Yes'; then
            /bin/sleep 2
            /usr/bin/pmset sleepnow
          fi
        ) >/dev/null 2>&1 &
        """
        if runAsAdmin(script) {
            lidArmed = true
            stopReason = nil
        }
        readSystem()
        refreshAssertion()
    }

    private func disarmLid(reason: String?) {
        guard lidArmed || sleepDisabled else { return }
        FileManager.default.createFile(atPath: Self.stopFile.path, contents: Data())
        lidArmed = false
        if let reason { stopReason = reason }
        refreshAssertion()
    }

    private func releaseAll() {
        if lidArmed { FileManager.default.createFile(atPath: Self.stopFile.path, contents: Data()) }
        if assertion != 0 { IOPMAssertionRelease(assertion); assertion = 0 }
    }

    /// Runs a shell script as root. macOS shows its own password (or Touch ID) dialog.
    private func runAsAdmin(_ script: String) -> Bool {
        let escaped = script.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
        let source = "do shell script \"/bin/bash -c \" & quoted form of \"\(escaped)\" with prompt \"Power Watch needs your password to keep the Mac awake with the lid closed.\" with administrator privileges"
        NSApp.activate(ignoringOtherApps: true)
        var error: NSDictionary?
        NSAppleScript(source: source)?.executeAndReturnError(&error)
        if let error {
            // -128 = the user clicked Cancel.
            if (error[NSAppleScript.errorNumber] as? Int) != -128 {
                stopReason = "Could not change the sleep setting"
                NSLog("Power Watch: admin script failed: \(error)")
            }
            return false
        }
        return true
    }
}

extension NetworkState {
    init(_ path: NWPath) {
        guard path.status == .satisfied else { self.init(); return }
        if path.usesInterfaceType(.wifi) {
            // macOS marks iPhone and Android hotspots as "expensive". An iPhone hotspot also gives
            // the Mac an address in 172.20.10.0/28.
            let wifi = path.availableInterfaces.first { $0.type == .wifi }?.name
            if path.isExpensive || wifi.map(isIPhoneHotspotAddress) == true {
                self.init(online: true, kind: "Phone hotspot", symbol: "personalhotspot", hotspot: true)
            } else {
                self.init(online: true, kind: "Wi-Fi", symbol: "wifi")
            }
        } else if path.usesInterfaceType(.wiredEthernet) {
            self.init(online: true, kind: "Ethernet", symbol: "cable.connector")
        } else if path.usesInterfaceType(.cellular) || path.isExpensive {
            self.init(online: true, kind: "Phone hotspot", symbol: "personalhotspot", hotspot: true)
        } else {
            self.init(online: true, kind: "Online", symbol: "network")
        }
    }
}

/// True if the interface has an IPv4 address in 172.20.10.0/28 (the iPhone Personal Hotspot network).
func isIPhoneHotspotAddress(_ interface: String) -> Bool {
    var list: UnsafeMutablePointer<ifaddrs>?
    guard getifaddrs(&list) == 0, let first = list else { return false }
    defer { freeifaddrs(list) }
    for p in sequence(first: first, next: { $0.pointee.ifa_next }) {
        let a = p.pointee
        guard let addr = a.ifa_addr, addr.pointee.sa_family == UInt8(AF_INET),
              String(cString: a.ifa_name) == interface else { continue }
        let ip = addr.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { UInt32(bigEndian: $0.pointee.sin_addr.s_addr) }
        if ip & 0xFFFF_FFF0 == 0xAC14_0A00 { return true }   // 172.20.10.0/28
    }
    return false
}

private extension Double {
    func clamped(to r: ClosedRange<Double>) -> Double { Swift.min(Swift.max(self, r.lowerBound), r.upperBound) }
}
