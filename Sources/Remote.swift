import AppKit

// MARK: - Remote control
//
// Other tools (a script, Shortcuts, an AI agent in a terminal) can control Keep awake:
//
//   powerwatch://awake/8h        off | agents | 1h | 3h | 8h | always
//   powerwatch://backpack/on     on | off
//
// The app writes its state to status.json after each change, so a tool can read the result:
//   ~/Library/Application Support/Power Watch/status.json
//
// Backpack mode still shows the macOS password dialog. A URL cannot skip it.

@MainActor
enum Remote {
    static weak var awake: AwakeController?
    /// URLs that came before the controller was ready.
    private static var pending: [URL] = []
    private static var lastStatus = Data()

    static var statusFile: URL { History.url.deletingLastPathComponent().appendingPathComponent("status.json") }

    static func attach(_ controller: AwakeController) {
        awake = controller
        let urls = pending
        pending = []
        urls.forEach(handle)
        writeStatus()
    }

    static func handle(_ url: URL) {
        guard url.scheme?.lowercased() == "powerwatch" else { return }
        guard let awake else { pending.append(url); return }
        let command = (url.host ?? "").lowercased()
        let value = url.pathComponents.dropFirst().first?.lowercased() ?? ""
        switch command {
        case "awake":
            guard let mode = mode(value) else { return reject(url) }
            awake.setMode(mode)
        case "backpack":
            switch value {
            case "on", "1", "true": awake.setLidMode(true)
            case "off", "0", "false": awake.setLidMode(false)
            default: return reject(url)
            }
        case "off":
            awake.setMode(.off)
        case "status":
            break
        default:
            return reject(url)
        }
        writeStatus(force: true)
    }

    private static func mode(_ value: String) -> AwakeMode? {
        switch value {
        case "off": .off
        case "agents": .agents
        case "1h": .h1
        case "3h": .h3
        case "8h": .h8
        case "always", "on": .always
        default: AwakeMode(rawValue: value)
        }
    }

    private static func reject(_ url: URL) {
        NSLog("Power Watch: unknown command \(url.absoluteString)")
    }

    /// Writes status.json when the state changed.
    static func writeStatus(force: Bool = false) {
        guard let awake else { return }
        var s: [String: Any] = [
            "mode": awake.mode.rawValue,
            "awake": awake.isAwake,
            "backpack": awake.lidArmed,
            "lidClosed": awake.lidClosed,
            "status": awake.statusText,
            "network": awake.network.kind,
            "hotspot": awake.network.hotspot,
        ]
        if let until = awake.until { s["until"] = ISO8601DateFormatter().string(from: until) }
        if let reason = awake.stopReason { s["stopReason"] = reason }
        guard let body = try? JSONSerialization.data(withJSONObject: s, options: [.sortedKeys]) else { return }
        if body == lastStatus, !force { return }
        lastStatus = body
        s["updated"] = ISO8601DateFormatter().string(from: .now)
        guard let data = try? JSONSerialization.data(withJSONObject: s, options: [.prettyPrinted, .sortedKeys]) else { return }
        try? FileManager.default.createDirectory(at: statusFile.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: statusFile, options: .atomic)
    }
}
