import Foundation
import IOKit

// MARK: - Reading the battery
//
// Efficiency notes:
// - Reads only the registry keys it needs (not the whole battery dictionary).
// - Health / cycles / capacity change slowly, so they are read once a minute.
// - The monitor samples every 1 s while a window or the menu bar panel is open, every 5 s otherwise.

struct ChargerInfo: Equatable {
    var watts: Int            // rated power of the charger
    var volts: Double?        // negotiated USB-PD contract
    var amps: Double?
    var name: String?
    var wireless: Bool
}

struct PowerReading: Equatable {
    var wall: Double          // W coming in from the charger
    var battery: Double       // W into (+) or out of (-) the battery
    var mac: Double           // W the Mac itself is using
    var telemetry: Bool       // false on Macs that do not report charger power (most Intel Macs)
    var external: Bool
    var charging: Bool
    var fullyCharged: Bool
    var percent: Int
    var minutesToFull: Int?
    var minutesToEmpty: Int?
    var charger: ChargerInfo?
}

struct BatteryInfo: Equatable {
    var health: Double?       // 0...1 of design capacity
    var cycles: Int?
    var designCycles: Int?
    var maxCapacity: Int?     // mAh
    var designCapacity: Int?  // mAh
    var temperatureC: Double?
}

final class PowerReader {
    private var service: io_service_t = 0

    init() {
        service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSmartBattery"))
    }

    deinit { if service != 0 { IOObjectRelease(service) } }

    var available: Bool { service != 0 }

    private func prop(_ key: String) -> Any? {
        guard service != 0 else { return nil }
        return IORegistryEntryCreateCFProperty(service, key as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue()
    }

    private func number(_ key: String) -> NSNumber? { prop(key) as? NSNumber }

    func read() -> PowerReading? {
        guard service != 0 else { return nil }
        let telemetry = prop("PowerTelemetryData") as? [String: Any]
        let t = telemetry ?? [:]

        let volts = (number("Voltage")?.doubleValue ?? 0) / 1000
        let amps = Double(number("Amperage")?.int64Value ?? 0) / 1000
        let battery = volts * amps
        let external = (prop("ExternalConnected") as? Bool) ?? false
        let wall = external ? ((t["SystemPowerIn"] as? NSNumber)?.doubleValue ?? 0) / 1000 : 0
        // SystemLoad is a signed value. With a weak or low-voltage source (for example a 5 V "usb host" port)
        // macOS can report a negative or impossible load. Then use power in minus battery power.
        let load = ((t["SystemLoad"] as? NSNumber)?.doubleValue ?? 0) / 1000
        let mac = (load > 0 && load < 500) ? load : max(wall - battery, 0)

        func minutes(_ key: String) -> Int? {
            guard let v = number(key)?.intValue, v > 0, v < 65535 else { return nil }
            return v
        }

        var charger: ChargerInfo?
        if external, let a = prop("AdapterDetails") as? [String: Any] {
            func n(_ k: String) -> Double? { (a[k] as? NSNumber)?.doubleValue }
            let name = (a["Name"] as? String) ?? (a["Description"] as? String)
            charger = ChargerInfo(
                watts: (a["Watts"] as? NSNumber)?.intValue ?? 0,
                volts: n("AdapterVoltage").flatMap { $0 > 0 ? $0 / 1000 : nil },
                amps: n("Current").flatMap { $0 > 0 ? $0 / 1000 : nil },
                name: name?.isEmpty == false ? name : nil,
                wireless: (a["IsWireless"] as? Bool) ?? false
            )
        }

        return PowerReading(
            wall: wall,
            battery: battery,
            mac: mac,
            telemetry: telemetry != nil,
            external: external,
            charging: (prop("IsCharging") as? Bool) ?? false,
            fullyCharged: (prop("FullyCharged") as? Bool) ?? false,
            percent: number("CurrentCapacity")?.intValue ?? 0,
            minutesToFull: minutes("AvgTimeToFull"),
            minutesToEmpty: minutes("AvgTimeToEmpty"),
            charger: charger
        )
    }

    func readInfo() -> BatteryInfo {
        let data = prop("BatteryData") as? [String: Any] ?? [:]
        func num(_ key: String) -> NSNumber? { number(key) ?? (data[key] as? NSNumber) }
        let raw = num("AppleRawMaxCapacity")?.intValue
        let design = num("DesignCapacity")?.intValue
        var health: Double?
        if let raw, let design, design > 0 { health = Double(raw) / Double(design) }
        let temp = num("Temperature").map { $0.doubleValue / 100 }
        return BatteryInfo(
            health: health,
            cycles: num("CycleCount")?.intValue,
            designCycles: num("DesignCycleCount9C").map { $0.intValue }.flatMap { $0 > 0 ? $0 : nil },
            maxCapacity: raw,
            designCapacity: design,
            temperatureC: temp.flatMap { $0 > 0 ? $0 : nil }
        )
    }
}
