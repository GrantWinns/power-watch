import AppKit
import IOKit
import IOKit.pwr_mgt
import Network
import Observation

// MARK: - Keep awake
//
// Lid open: an IOKit power assertion stops idle sleep (on charger and on battery).
// Lid closed: once the user approves a narrowly scoped helper, its signed
// XPC session holds a short, renewable lease. The helper restores sleep on
// disconnect, a missed heartbeat, battery or heat limits, or the deadline.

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
    /// The separate Off button ends both modes. Tapping Persistent again
    /// should leave an armed Backpack session running under its default rule.
    func togglingPersistent(backpack: Bool) -> AwakeMode {
        if self != .always { return .always }
        return backpack ? .agents : .off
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
    let backpack = BackpackMonitor()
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
        didSet {
            Prefs.set(minBattery, Prefs.minBattery)
            if lidArmed, let connection { requestLease(on: connection, initial: false) }
        }
    }

    @ObservationIgnored private var assertion: IOPMAssertionID = 0
    @ObservationIgnored private var assertionDisplay = false
    @ObservationIgnored private var pathMonitor = NWPathMonitor()
    @ObservationIgnored private var root: io_service_t = 0
    @ObservationIgnored private var agentsLastActive: Date?

    private(set) var helperPresent = BackpackInstaller.present
    private(set) var helperInstalled = BackpackInstaller.installed
    private(set) var lidBusy = false
    @ObservationIgnored private var connection: NSXPCConnection?
    @ObservationIgnored private var nextRenewal: TimeInterval = 0
    @ObservationIgnored private var pendingStart = false

    init() {
        let d = UserDefaults.standard
        keepDisplayOn = d.bool(forKey: Prefs.keepDisplay)
        minBattery = d.object(forKey: Prefs.minBattery) as? Int ?? 15
        requireHotspot = d.object(forKey: Prefs.requireHotspot) as? Bool ?? false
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
        if m == .off, lidArmed || pendingStart { disarmLid(reason: nil) }
        if lidArmed, let connection { requestLease(on: connection, initial: false) }
        refreshAssertion()
    }

    func setupHelper() {
        guard !lidBusy, !lidArmed else { return }
        lidBusy = true
        defer {
            helperPresent = BackpackInstaller.present
            helperInstalled = BackpackInstaller.installed
            lidBusy = false
        }
        guard let script = BackpackInstaller.installScript else {
            stopReason = "Backpack helper unavailable. Reinstall Power Watch."
            return
        }
        let ok = BackpackInstaller.authorize(script, prompt:
            "Install the Backpack helper for this account. It manages lid sleep and can request a Wi-Fi refresh during Backpack mode if enabled in Settings.")
        stopReason = ok ? nil : "Backpack setup was canceled or could not finish."
    }

    func removeHelper() {
        guard !lidBusy, !lidArmed else { return }
        lidBusy = true
        let ok = BackpackInstaller.authorize(BackpackInstaller.removeScript, prompt:
            "Remove the Power Watch Backpack helper from this Mac.")
        helperPresent = BackpackInstaller.present
        helperInstalled = BackpackInstaller.installed
        stopReason = ok ? nil : "Could not remove the Backpack helper."
        lidBusy = false
    }

    func setLidMode(_ on: Bool, allowSetup: Bool = true) {
        if !on { disarmLid(reason: nil); return }
        guard !lidArmed, !lidBusy else { return }
        readSystem()
        guard !sleepDisabled else {
            stopReason = "Another tool has disabled lid sleep."
            return
        }
        helperPresent = BackpackInstaller.present
        helperInstalled = BackpackInstaller.installed
        if !helperInstalled {
            guard allowSetup else { return }
            setupHelper()
        }
        guard helperInstalled else { return }
        armLid()
    }

    /// Success means macOS accepted the request. Only an internet check can
    /// confirm recovery. A delayed result must belong to this same session.
    func refreshWiFi(completion: @escaping (Bool) -> Void) {
        guard lidArmed, !lidBusy, let session = connection else { completion(false); return }
        var pending = true
        let reply: (Bool) -> Void = { [weak self, weak session] sent in
            DispatchQueue.main.async {
                guard pending else { return }
                pending = false
                completion(sent && session != nil && self?.connection === session && self?.lidArmed == true)
            }
        }
        guard let proxy = session.remoteObjectProxyWithErrorHandler({ _ in reply(false) }) as? BackpackProtocol
        else { reply(false); return }
        proxy.refreshWiFi(reply: reply)
        DispatchQueue.main.asyncAfter(deadline: .now() + 15) { reply(false) }
    }

    /// Explicit manual recovery only, e.g. from older Power Watch versions.
    /// Normal sessions and their cleanup never invoke an admin dialog here.
    func restoreSleep() {
        guard !lidArmed, !lidBusy, sleepDisabled else { return }
        if !BackpackInstaller.authorize("/usr/bin/pmset -a disablesleep 0",
            prompt: "Restore normal sleep when the lid closes.") {
            stopReason = "Could not restore sleep."
        }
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
            disarmLid(reason: "Lid-closed mode stopped")
        }
        if lidArmed, let connection, ProcessInfo.processInfo.systemUptime >= nextRenewal {
            requestLease(on: connection, initial: false)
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
        if let r { backpack.sample(r, awake: self, now: now) }
        refreshAssertion()
        Remote.writeStatus()
    }

    func agentsActive(_ now: Date = .now) -> Bool {
        guard let t = agentsLastActive else { return false }
        return now.timeIntervalSince(t) < agentGrace
    }

    var isAwake: Bool { holding || lidArmed }

    var statusText: String {
        if lidBusy { return "Updating Backpack mode…" }
        if lidArmed {
            if lidClosed { return "Awake with lid closed" }
            return "Lid sleep disabled"
        }
        switch mode {
        case .off: return sleepDisabled ? "Lid-close sleep is off" : "Normal sleep"
        case .agents: return holding ? "Awake" : "Waiting for agents"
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
        if lidArmed || pendingStart { disarmLid(reason: reason) }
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
        lidBusy = true
        pendingStart = true
        stopReason = nil
        let session = NSXPCConnection(machServiceName: Backpack.service, options: .privileged)
        session.setCodeSigningRequirement(BackpackInstaller.daemonRequirement)
        session.remoteObjectInterface = NSXPCInterface(with: BackpackProtocol.self)
        session.invalidationHandler = { [weak self, weak session] in
            DispatchQueue.main.async {
                guard let self, let session, self.connection === session else { return }
                self.disarmLid(reason: "Backpack helper disconnected. Check Settings.")
            }
        }
        session.interruptionHandler = session.invalidationHandler
        connection = session
        session.resume()
        requestLease(on: session, initial: true)
        DispatchQueue.main.asyncAfter(deadline: .now() + 12) { [weak self, weak session] in
            guard let self, let session, self.connection === session, self.pendingStart else { return }
            self.disarmLid(reason: "Backpack helper did not respond. Check Settings.")
        }
    }

    private func requestLease(on session: NSXPCConnection, initial: Bool) {
        nextRenewal = ProcessInfo.processInfo.systemUptime + 10
        let reply: (String?) -> Void = { [weak self, weak session] error in
            DispatchQueue.main.async {
                guard let self, let session, self.connection === session else { return }
                if let error {
                    self.disarmLid(reason: error)
                } else if initial {
                    if self.mode == .off { self.setMode(.agents) }
                    if self.mode == .agents { self.agentsLastActive = .now }
                    self.pendingStart = false
                    self.lidBusy = false
                    self.lidArmed = true
                    self.readSystem()
                    self.refreshAssertion()
                }
                Remote.writeStatus()
            }
        }
        let unavailable = "Backpack helper unavailable. Check Login Items or reinstall the helper in Settings."
        guard let proxy = session.remoteObjectProxyWithErrorHandler({ _ in reply(unavailable) }) as? BackpackProtocol
        else { reply(unavailable); return }
        let deadline = (until ?? .distantFuture).timeIntervalSince1970
        if initial { proxy.start(minimum: minBattery, deadline: deadline, reply: reply) }
        else { proxy.renew(minimum: minBattery, deadline: deadline, reply: reply) }
    }

    private func disarmLid(reason: String?) {
        guard lidArmed || pendingStart else { return }
        let session = connection
        connection = nil
        session?.invalidate()
        if lidArmed { backpack.end() }
        lidArmed = false
        pendingStart = false
        lidBusy = true
        stopReason = reason
        refreshAssertion()
        Remote.writeStatus()
        // Invalidating the XPC channel wakes the watchdog asynchronously.
        // Keep the switch and manual recovery inactive until it has restored sleep.
        waitForRestore(remaining: 50)
    }

    private func waitForRestore(remaining: Int) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { [weak self] in
            guard let self else { return }
            self.readSystem()
            if remaining > 0 && (self.sleepDisabled || FileManager.default.fileExists(atPath: Backpack.marker)) {
                self.waitForRestore(remaining: remaining - 1)
                return
            }
            self.lidBusy = false
            Remote.writeStatus()
        }
    }

    private func releaseAll() {
        if lidArmed { backpack.end() }
        connection?.invalidate()
        connection = nil
        if assertion != 0 { IOPMAssertionRelease(assertion); assertion = 0 }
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
