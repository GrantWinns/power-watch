import Foundation

enum Backpack {
    static let service = "local.powerwatch.backpack"
    static let executable = "/Library/PrivilegedHelperTools/" + service
    static let job = "/Library/LaunchDaemons/" + service + ".plist"
    static let marker = executable + ".active"
}

// Only the active lease holder can request a Wi-Fi refresh. The helper chooses
// the interface. No client-supplied strings, paths, scripts or process names.
// Invalidate the connection to stop.
@objc(PowerWatchBackpack)
protocol BackpackProtocol {
    func start(minimum: Int, deadline: Double, reply: @escaping (String?) -> Void)
    func renew(minimum: Int, deadline: Double, reply: @escaping (String?) -> Void)
    func refreshWiFi(reply: @escaping (Bool) -> Void)
}
