import Foundation
import IOKit

// All state and pmset calls are serialized on the main queue. One connected
// Power Watch instance owns the lease. A heartbeat can never start a session.
private final class Watchdog {
    private let domain = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOPMrootDomain"))
    private let battery = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSmartBattery"))
    private var owner: UUID?
    private var lease: Lease?
    private var timer: DispatchSourceTimer?
    private var ownsSleep = FileManager.default.fileExists(atPath: Backpack.marker)

    private func value(_ service: io_service_t, _ key: String) -> NSNumber? {
        guard service != 0 else { return nil }
        return IORegistryEntryCreateCFProperty(service, key as CFString, kCFAllocatorDefault, 0)?
            .takeRetainedValue() as? NSNumber
    }

    private var disabled: Bool { value(domain, "SleepDisabled")?.boolValue == true }

    private func failure(_ lease: Lease) -> String? {
        lease.failure(now: Date().timeIntervalSince1970, uptime: ProcessInfo.processInfo.systemUptime,
                      onAC: value(battery, "ExternalConnected")?.boolValue,
                      charge: value(battery, "CurrentCapacity")?.intValue,
                      hot: ProcessInfo.processInfo.thermalState.rawValue >= ProcessInfo.ThermalState.serious.rawValue)
    }

    private func pmset(_ args: [String]) -> Bool {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/pmset")
        p.arguments = args
        let done = DispatchSemaphore(value: 0)
        p.terminationHandler = { _ in done.signal() }
        do { try p.run() } catch { return false }
        guard done.wait(timeout: .now() + 5) == .success else {
            p.terminate()
            // The ownership marker keeps recovery active if pmset gets stuck.
            if done.wait(timeout: .now() + 1) == .timedOut { exit(1) }
            return false
        }
        return p.terminationStatus == 0
    }

    func start(_ id: UUID, _ new: Lease) -> String? {
        guard domain != 0 else { return "Mac sleep state unavailable" }
        guard !ownsSleep, !disabled else { return "Lid sleep is already disabled" }
        if let reason = failure(new) { return reason }

        // Persist ownership before changing anything. If the process dies,
        // launchd restarts it, including at boot, to undo only our change.
        do {
            try Data().write(to: URL(fileURLWithPath: Backpack.marker), options: .withoutOverwriting)
        } catch { return "Could not record the Backpack session" }
        ownsSleep = true
        guard pmset(["-a", "disablesleep", "1"]), disabled else {
            restore()
            return "macOS could not start Backpack mode"
        }
        owner = id
        lease = new
        let source = DispatchSource.makeTimerSource(queue: .main)
        source.schedule(deadline: .now() + 5, repeating: 5)
        source.setEventHandler { [weak self] in
            guard let self, let lease else { return }
            if !disabled || failure(lease) != nil { restore() }
        }
        timer = source
        source.resume()
        return nil
    }

    func renew(_ id: UUID, _ new: Lease) -> String? {
        guard id == owner, let lease else { return "Backpack session ended" }
        // Never bring a timed-out session back to life with a late heartbeat.
        if let reason = failure(lease) ?? failure(new) {
            restore()
            return reason
        }
        self.lease = new
        return nil
    }

    func disconnect(_ id: UUID) {
        if owner == id { restore() }
    }

    func restore() {
        guard ownsSleep else { return }
        timer?.cancel()
        timer = nil
        owner = nil
        lease = nil
        // On failure retain the marker and let launchd retry.
        guard pmset(["-a", "disablesleep", "0"]), !disabled else { exit(1) }
        do { try FileManager.default.removeItem(atPath: Backpack.marker) } catch { exit(1) }
        ownsSleep = false
        if value(domain, "AppleClamshellState")?.boolValue == true {
            _ = pmset(["sleepnow"])
        }
    }
}

private final class Session: NSObject, BackpackProtocol {
    let id = UUID()
    let watchdog: Watchdog

    init(_ watchdog: Watchdog) { self.watchdog = watchdog }

    func start(minimum: Int, deadline: Double, reply: @escaping (String?) -> Void) {
        DispatchQueue.main.async { [self] in
            reply(watchdog.start(id, Lease(minimum: minimum, deadline: deadline,
                                           refreshed: ProcessInfo.processInfo.systemUptime)))
        }
    }

    func renew(minimum: Int, deadline: Double, reply: @escaping (String?) -> Void) {
        DispatchQueue.main.async { [self] in
            reply(watchdog.renew(id, Lease(minimum: minimum, deadline: deadline,
                                           refreshed: ProcessInfo.processInfo.systemUptime)))
        }
    }

    func disconnect() { DispatchQueue.main.async { [self] in watchdog.disconnect(id) } }
}

@main
private final class Service: NSObject, NSXPCListenerDelegate {
    let watchdog = Watchdog()
    let user: uid_t
    let requirement: String

    init(user: uid_t, requirement: String) {
        self.user = user
        self.requirement = requirement
    }

    func listener(_ listener: NSXPCListener, shouldAcceptNewConnection connection: NSXPCConnection) -> Bool {
        guard connection.effectiveUserIdentifier == user else { return false }
        // Verify the signature on every message, not by a reusable client PID.
        connection.setCodeSigningRequirement(requirement)
        let session = Session(watchdog)
        connection.exportedInterface = NSXPCInterface(with: BackpackProtocol.self)
        connection.exportedObject = session
        connection.invalidationHandler = { session.disconnect() }
        connection.interruptionHandler = { session.disconnect() }
        connection.resume()
        return true
    }

    static func main() {
        // Arguments come only from the root-owned launchd job.
        guard geteuid() == 0, CommandLine.arguments.count == 3,
              let user = uid_t(CommandLine.arguments[1]), user > 0 else { exit(1) }
        let service = Service(user: user, requirement: CommandLine.arguments[2])
        let listener = NSXPCListener(machServiceName: Backpack.service)
        listener.delegate = service
        signal(SIGTERM, SIG_IGN)
        let term = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .main)
        term.setEventHandler { service.watchdog.restore(); exit(0) }
        term.resume()
        service.watchdog.restore()
        listener.resume()
        withExtendedLifetime((term, service, listener)) { dispatchMain() }
    }
}
