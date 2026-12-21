import AppKit
import CryptoKit
import Security

/// The open-source build uses ad hoc signatures. Bind approval to the running
/// executable's exact code hash and local account, not a spoofable bundle ID.
/// Changed ad hoc builds need fresh approval, normal restarts and toggles do not.
enum BackpackInstaller {
    static var clientRequirement: String? {
        var code: SecCode?
        var signed: SecStaticCode?
        var info: CFDictionary?
        guard SecCodeCopySelf([], &code) == errSecSuccess, let code,
              SecCodeCheckValidity(code, [], nil) == errSecSuccess,
              SecCodeCopyStaticCode(code, [], &signed) == errSecSuccess, let signed,
              SecCodeCopySigningInformation(signed, SecCSFlags(rawValue: kSecCSSigningInformation), &info) == errSecSuccess,
              let fields = info as? [String: Any],
              let hash = fields[kSecCodeInfoUnique as String] as? Data, hash.count == 20 else { return nil }
        return "cdhash H\"\(hex(hash))\""
    }

    static let daemonRequirement = BackpackDigest.hashes.map { "cdhash H\"\($0)\"" }.joined(separator: " or ")

    private static func hex(_ bytes: some Sequence<UInt8>) -> String {
        bytes.map { String(format: "%02x", $0) }.joined()
    }

    private static var job: [String: Any]? {
        guard let clientRequirement, getuid() != 0 else { return nil }
        return [
            "Label": Backpack.service,
            "ProgramArguments": [Backpack.executable, String(getuid()), clientRequirement],
            "MachServices": [Backpack.service: true],
            "KeepAlive": ["SuccessfulExit": false],
            "RunAtLoad": true,
        ]
    }

    private static func protectedFile(_ path: String) -> Bool {
        guard let a = try? FileManager.default.attributesOfItem(atPath: path),
              a[.type] as? FileAttributeType == .typeRegular,
              a[.ownerAccountID] as? Int == 0, let mode = a[.posixPermissions] as? Int else { return false }
        return mode & 0o022 == 0
    }

    static var present: Bool {
        protectedFile(Backpack.job) || protectedFile(Backpack.executable)
    }

    static var installed: Bool {
        guard protectedFile(Backpack.job), protectedFile(Backpack.executable), let job,
              let plist = try? Data(contentsOf: URL(fileURLWithPath: Backpack.job)),
              let dict = try? PropertyListSerialization.propertyList(from: plist, format: nil) as? NSDictionary,
              dict.isEqual(to: job),
              let bytes = try? Data(contentsOf: URL(fileURLWithPath: Backpack.executable)) else { return false }
        return hex(SHA256.hash(data: bytes)) == BackpackDigest.sha256
    }

    // Fixed root paths only. No scripts, aliases or account configuration are
    // left behind. Do not replace a helper that owns an outstanding session.
    private static let preflight = """
    set -eu
    umask 077
    cd /
    for dir in /Library/PrivilegedHelperTools /Library/LaunchDaemons; do
        if [ ! -e "$dir" ]; then /bin/mkdir -m 755 "$dir"; fi
        [ ! -L "$dir" ] && [ -d "$dir" ] || exit 1
        [ "$(/usr/bin/stat -f '%u:%g:%OLp' "$dir")" = '0:0:755' ] || exit 1
    done
    [ ! -e \(Backpack.marker) ] || exit 1
    """

    private static let unload = """
    if /bin/launchctl print system/\(Backpack.service) >/dev/null 2>&1; then
        /bin/launchctl bootout system/\(Backpack.service)
    fi
    [ ! -e \(Backpack.marker) ] || exit 1
    """

    static var installScript: String? {
        guard let job, let bytes = try? PropertyListSerialization.data(fromPropertyList: job, format: .xml, options: 0)
        else { return nil }
        let binary = Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/" + Backpack.service)
        guard let data = try? Data(contentsOf: binary), hex(SHA256.hash(data: data)) == BackpackDigest.sha256
        else { return nil }
        return installScript(binary: binary.path, plist: bytes)
    }

    static func installScript(binary: String, plist: Data) -> String {
        // Copy only bytes to new, private root-owned files. Verify in the
        // protected staging directory before making anything executable.
        let quoted = "'" + binary.replacingOccurrences(of: "'", with: "'\\''") + "'"
        return """
        \(preflight)
        stage=$(/usr/bin/mktemp -d /Library/PrivilegedHelperTools/.powerwatch.XXXXXXXX)
        trap '/bin/rm -f "$stage/tool" "$stage/job"; /bin/rmdir "$stage"' EXIT
        /bin/dd if=\(quoted) of="$stage/tool" bs=1048576 count=2 2>/dev/null
        digest=$(/usr/bin/openssl dgst -sha256 -r "$stage/tool")
        [ "${digest%% *}" = '\(BackpackDigest.sha256)' ] || exit 1
        /usr/bin/printf '%s' '\(plist.base64EncodedString())' | /usr/bin/base64 -D > "$stage/job"
        /usr/bin/plutil -lint "$stage/job" >/dev/null
        /usr/sbin/chown root:wheel "$stage/tool" "$stage/job"
        /bin/chmod 755 "$stage/tool"
        /bin/chmod 644 "$stage/job"
        \(unload)
        /bin/mv -f "$stage/tool" \(Backpack.executable)
        /bin/mv -f "$stage/job" \(Backpack.job)
        if ! /bin/launchctl bootstrap system \(Backpack.job); then
            /bin/rm -f \(Backpack.job) \(Backpack.executable)
            exit 1
        fi
        """
    }

    static let removeScript = """
    \(preflight)
    \(unload)
    /bin/rm -f \(Backpack.job) \(Backpack.executable)
    """

    static func authorizationSource(_ script: String, prompt: String) -> String {
        let escaped = script.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
        return "do shell script \"\(escaped)\" with prompt \"\(prompt)\" with administrator privileges"
    }

    @MainActor
    static func authorize(_ script: String, prompt: String) -> Bool {
        let source = authorizationSource(script, prompt: prompt)
        NSApp.activate(ignoringOtherApps: true)
        var error: NSDictionary?
        return NSAppleScript(source: source)?.executeAndReturnError(&error) != nil && error == nil
    }
}
