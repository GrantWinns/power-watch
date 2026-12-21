// Run via Tests/backpack.sh after building the app. No launchd installation,
// password prompt, power assertions or privileged commands are performed.
import AppKit
import Security

@main
struct BackpackTests {
    @MainActor
    static func main() throws {
        let session = Lease(minimum: 15, deadline: 1_000, refreshed: 100)
        func failure(_ lease: Lease = session, now: Double = 900, uptime: Double = 110,
                     ac: Bool? = false, battery: Int? = 80, hot: Bool = false) -> Bool {
            lease.failure(now: now, uptime: uptime, onAC: ac, charge: battery, hot: hot) != nil
        }
        precondition(!failure())
        precondition(!failure(ac: true, battery: 10))
        precondition(!failure(battery: 16))
        precondition(failure(battery: 15))
        precondition(failure(battery: nil))
        precondition(failure(ac: nil))
        precondition(failure(ac: true, hot: true))
        precondition(failure(now: 1_000))
        precondition(failure(uptime: 160))
        precondition(!failure(uptime: 159))
        precondition(failure(Lease(minimum: 0, deadline: 1_000, refreshed: 100)))
        precondition(failure(Lease(minimum: 15, deadline: .infinity, refreshed: 100)))

        // Synthetic routing snapshots only. Never issue a real Wi-Fi request.
        var refresh = WiFiRefresh()
        precondition(refresh.begin(at: 10))
        precondition(!refresh.begin(at: 11))
        refresh.finish(at: 12)
        precondition(!refresh.begin(at: 9))
        precondition(!refresh.begin(at: 911))
        precondition(refresh.begin(at: 912))
        let wifi = ["PrimaryInterface": "en0"]
        precondition(WiFiRefresh.primary([:]) == nil)
        precondition(WiFiRefresh.primary(["IPv4": wifi]) == "en0")
        precondition(WiFiRefresh.primary(["IPv6": wifi]) == "en0")
        precondition(WiFiRefresh.primary(["IPv4": wifi, "IPv6": wifi]) == "en0")
        precondition(WiFiRefresh.primary(["IPv4": wifi, "IPv6": ["PrimaryInterface": "utun2"]]) == nil)
        precondition(WiFiRefresh.primary(["IPv4": wifi, "IPv6": [:]]) == nil)
        precondition(WiFiRefresh.primary(["IPv4": ["PrimaryInterface": ""]]) == nil)

        guard let client = BackpackInstaller.clientRequirement, let install = BackpackInstaller.installScript
        else { fatalError("Missing signed test binary or matching bundled helper") }
        for rule in [client, BackpackInstaller.daemonRequirement] {
            var requirement: SecRequirement?
            precondition(SecRequirementCreateWithString(rule as CFString, [], &requirement) == errSecSuccess)
        }
        let oddPath = BackpackInstaller.installScript(binary: "/tmp/Joe's \"Mac\" $PATH/Backpack",
                                                       plist: Data("fixture".utf8))
        var probeError: NSDictionary?
        let probe = NSAppleScript(source: "do shell script \"true\"")
        let additions = probe?.compileAndReturnError(&probeError) == true
        if !additions {
            precondition(probeError?[NSAppleScript.errorNumber] as? Int == -2740,
                         "Unexpected scripting error: \(String(describing: probeError))")
            print("Skipped AppleScript command compilation. Standard Additions unavailable in this sandbox.")
        }
        for script in [install, oddPath, BackpackInstaller.removeScript] {
            // Compile only. Never execute the generated AppleScript or shell code.
            let source = BackpackInstaller.authorizationSource(script, prompt: "Power Watch")
            var error: NSDictionary?
            let prefix = "do shell script ", suffix = " with prompt \"Power Watch\" with administrator privileges"
            precondition(source.hasPrefix(prefix) && source.hasSuffix(suffix))
            let literal = source.dropFirst(prefix.count).dropLast(suffix.count)
            let parsed = additions ? source : "return " + literal
            let compiled = NSAppleScript(source: parsed)?.compileAndReturnError(&error)
            precondition(compiled == true, "Invalid AppleScript: \(String(describing: error))")
            let parser = Process()
            parser.executableURL = URL(fileURLWithPath: "/bin/sh")
            parser.arguments = ["-n", "-c", script]
            try parser.run()
            parser.waitUntilExit()
            precondition(parser.terminationStatus == 0)
        }
        // Inspect the generated plist, including the approved UID and signed client.
        let encoded = install.components(separatedBy: "/usr/bin/printf '%s' '")[1].prefix { $0 != "'" }
        let data = Data(base64Encoded: String(encoded))!
        let job = try PropertyListSerialization.propertyList(from: data, format: nil) as! [String: Any]
        precondition(job["ProgramArguments"] as? [String] == [Backpack.executable, String(getuid()), client])
        precondition(job["MachServices"] as? [String: Bool] == [Backpack.service: true])
        precondition(job["KeepAlive"] as? [String: Bool] == ["SuccessfulExit": false])
        print("Backpack lease, Wi-Fi refresh policy, signing, launchd and installer syntax passed.")
    }
}
