import Foundation

enum Backpack {
    static let service = "local.powerwatch.backpack"
    static let executable = "/Library/PrivilegedHelperTools/" + service
    static let job = "/Library/LaunchDaemons/" + service + ".plist"
    static let marker = executable + ".active"
}

// The daemon accepts only an initial lease and renewals. Invalidate the connection
// to stop. No client-supplied strings, paths, scripts, pid or executable names.
@objc(PowerWatchBackpack)
protocol BackpackProtocol {
    func start(minimum: Int, deadline: Double, reply: @escaping (String?) -> Void)
    func renew(minimum: Int, deadline: Double, reply: @escaping (String?) -> Void)
}
