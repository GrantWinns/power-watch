// Only synthetic operational events under a private temporary directory.
import Foundation

@main
struct AgentConnectionsTests {
    static func main() async throws {
        let root = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
            .appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let reader = AgentLogReader(root: root)
        let now = Date(timeIntervalSince1970: 1_704_067_198) // Dec 31 2023, 23:59:58 UTC
        let codex = root.appendingPathComponent("com.openai.codex/2023/12/31/codex-desktop-test-t0-i1-000000-0.log")
        let claude = root.appendingPathComponent("Claude/remote-control.log")
        let opened = "2024-01-01T00:00:00.000Z info [electron-message-handler] chatgpt_pubsub_transport_opened topicCount=2\n"
        let closed = "2024-01-01T00:00:00.001Z warning [electron-message-handler] chatgpt_pubsub_transport_closed topicCount=2\n"
        let connected = "2024-01-01 00:00:00.002 [info] watch: connecting → connected\n"
        let lost = "2024-01-01 00:00:00.003 [info] watch: connected → backoff\n"
        precondition(AgentLogReader.parse(String(connected.dropLast()), codex: false) == .connected)
        precondition(AgentLogReader.parse(String(lost.dropLast()), codex: false) == .disconnected)
        precondition(AgentLogReader.parse(opened.replacingOccurrences(of: "2024", with: "202?"), codex: true) == nil)
        let failure = closed.replacingOccurrences(of: "transport_closed", with: "connection_failed")
        precondition(AgentLogReader.parse(failure, codex: true) == .disconnected)
        let fm = FileManager.default
        for file in [codex, claude] {
            try fm.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        }
        func append(_ line: String, to url: URL) throws {
            let file = try FileHandle(forWritingTo: url)
            defer { try? file.close() }
            try file.seekToEnd()
            try file.write(contentsOf: Data(line.utf8))
        }
        try Data(closed.utf8).write(to: codex)
        try Data(lost.utf8).write(to: claude)
        var result = await reader.poll(now: now)
        precondition(result == (.unknown, .unknown), "Opt-in cannot replay previous disconnections")
        try append("unrelated " + opened + String(opened.dropLast()), to: codex)
        try append("2024-01-01 00:00:00.000 [info] watch: backoff → connecting\n", to: claude)
        let nextDay = now.addingTimeInterval(5)
        result = await reader.poll(now: nextDay)
        precondition(result == (.unknown, .unknown), "Ignore partial records, embedded text and retries")
        try append("\n", to: codex)
        try append(connected, to: claude)
        result = await reader.poll(now: nextDay)
        precondition(result == (.connected, .connected), "Read completed records across midnight")
        try append(closed, to: codex)
        try append(lost, to: claude)
        result = await reader.poll(now: nextDay)
        precondition(result == (.disconnected, .disconnected))
        try append(opened.replacingOccurrences(of: "transport_opened", with: "reconnect_scheduled"), to: codex)
        try append("2024-01-01 00:00:00.000 [info] watch: backoff → connecting\n", to: claude)
        result = await reader.poll(now: nextDay)
        precondition(result == (.disconnected, .disconnected))
        let rotated = root.appendingPathComponent("com.openai.codex/2024/01/01/codex-desktop-test-t0-i1-000000-1.log")
        try fm.createDirectory(at: rotated.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data((String(repeating: "x", count: 100_000) + "\n" + closed + opened).utf8).write(to: rotated)
        try Data(connected.utf8).write(to: claude, options: .atomic)
        result = await reader.poll(now: nextDay)
        precondition(result == (.connected, .connected), "Use newest transition after rotation and large bursts")
        try Data(closed.utf8).write(to: rotated)
        try append("2024-01-01 00:00:00.000 [info] watch: connected → off\n", to: claude)
        result = await reader.poll(now: nextDay)
        precondition(result == (.disconnected, .unknown), "Handle truncation and intentional shutdown")
        try fm.removeItem(at: claude)
        let other = root.appendingPathComponent("other.log")
        try Data(connected.utf8).write(to: other)
        try fm.createSymbolicLink(at: claude, withDestinationURL: other)
        try fm.removeItem(at: root.appendingPathComponent("com.openai.codex"))
        result = await reader.poll(now: nextDay)
        precondition(result == (.unknown, .unknown), "Missing logs must not imply connectivity")
        print("Agent connection tests passed")
    }
}
