import Foundation
import Observation
import Darwin

/// Last observed desktop connection signals, never a claim about task progress.
/// The caller must pass enabled only for an opted-in, armed Backpack session.
@MainActor @Observable
final class AgentConnections {
    enum State: String, Codable { case unknown, connected, disconnected }
    private(set) var codex: State = .unknown
    private(set) var claude: State = .unknown
    @ObservationIgnored private var reader: AgentLogReader?
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var lastPoll = Date.distantPast

    func update(enabled: Bool, now: Date) {
        guard enabled else {
            guard reader != nil else { return }
            task?.cancel()
            task = nil
            reader = nil
            lastPoll = .distantPast
            codex = .unknown
            claude = .unknown
            return
        }
        guard task == nil, now < lastPoll || now.timeIntervalSince(lastPoll) >= 5 else { return }
        lastPoll = now
        let reader = self.reader ?? AgentLogReader()
        self.reader = reader
        task = Task { [weak self] in
            let result = await reader.poll(now: now)
            guard let self, !Task.isCancelled, self.reader === reader else { return }
            if self.codex != result.codex { self.codex = result.codex }
            if self.claude != result.claude { self.claude = result.claude }
            self.task = nil
        }
    }
}

/// Only read new bytes in the two operational logs. No session files, shell
/// commands, saved log excerpts or stored cursors outside the current session.
actor AgentLogReader {
    typealias State = AgentConnections.State
    private let root: URL
    private var started: Date?
    private var offsets: [ino_t: Int64] = [:]
    private var codex: State = .unknown
    private var claude: State = .unknown

    init(root: URL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs")) {
        self.root = root
    }

    func poll(now: Date) -> (codex: State, claude: State) {
        guard !Task.isCancelled else { return (.unknown, .unknown) }
        var next: [ino_t: Int64] = [:]
        let remote = root.appendingPathComponent("Claude/remote-control.log")
        claude = sample([remote], codex: false, previous: claude, next: &next)
        codex = sample(codexLogs(now), codex: true, previous: codex, next: &next)
        started = started ?? now
        offsets = next
        return (codex, claude)
    }

    private func codexLogs(_ now: Date) -> [URL] {
        // Desktop logs rotate in UTC. Include the previous day across midnight.
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        var logs: [(URL, Date)] = []
        for date in [now, now.addingTimeInterval(-86_400)] {
            let parts = calendar.dateComponents([.year, .month, .day], from: date)
            let folder = String(format: "com.openai.codex/%04d/%02d/%02d", parts.year!, parts.month!, parts.day!)
            let urls = try? FileManager.default.contentsOfDirectory(at: root.appendingPathComponent(folder),
                includingPropertiesForKeys: [.contentModificationDateKey])
            for url in urls ?? [] {
                let name = url.lastPathComponent
                guard name.hasPrefix("codex-desktop-"), name.contains("-t0-"), name.hasSuffix(".log"),
                      let modified = try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
                else { continue }
                logs.append((url, modified))
            }
        }
        return logs.sorted { $0.1 < $1.1 }.suffix(8).map(\.0)
    }

    private func sample(_ files: [URL], codex: Bool, previous: State, next: inout [ino_t: Int64]) -> State {
        var signal: State?
        var continued = false
        for file in files {
            guard !Task.isCancelled else { return .unknown }
            let fd = open(file.path, O_RDONLY | O_CLOEXEC | O_NOFOLLOW_ANY | O_NONBLOCK)
            guard fd >= 0 else { continue }
            defer { close(fd) }
            var info = stat()
            guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFREG, info.st_uid == getuid() else { continue }
            let size = info.st_size
            let created = Double(info.st_birthtimespec.tv_sec) + Double(info.st_birthtimespec.tv_nsec) / 1e9
            let start: Int64
            if let cursor = offsets[info.st_ino], cursor <= size {
                start = cursor
                continued = true
            } else if let started, offsets[info.st_ino] != nil || created >= started.timeIntervalSince1970 {
                start = 0 // Truncated or freshly rotated file.
            } else {
                next[info.st_ino] = size // Existing log on opt-in. Never replay its history.
                continue
            }
            next[info.st_ino] = start
            guard size > start else { continue }
            let from = max(start, size - 65_536)
            var bytes = [UInt8](repeating: 0, count: Int(size - from))
            let count = bytes.withUnsafeMutableBytes { pread(fd, $0.baseAddress, $0.count, from) }
            guard count > 0 else { continue }
            let data = bytes.prefix(count)
            guard let end = data.lastIndex(of: 10) else { continue }
            // Leave an incomplete line for the next pass without retaining its contents.
            next[info.st_ino] = from + Int64(end) + 1
            let lines = data[...end].split(separator: 10, omittingEmptySubsequences: false)
            for line in lines.dropFirst(from > start ? 1 : 0).reversed() {
                if let state = Self.parse(String(decoding: line.prefix(110), as: UTF8.self), codex: codex) {
                    signal = state
                    break
                }
            }
        }
        return signal ?? (continued ? previous : .unknown)
    }

    // Accept only exact protocol events at the start of a record. Retries,
    // generic error messages and mentions embedded in other records do not count.
    static func parse(_ line: String, codex: Bool) -> State? {
        let stamp = line.utf8.prefix(23)
        let mask = codex ? "####-##-##T##:##:##.###" : "####-##-## ##:##:##.###"
        guard stamp.count == 23,
              zip(stamp, mask.utf8).allSatisfy({ $1 == 35 ? (48...57).contains($0) : $0 == $1 })
        else { return nil }
        let event = line.dropFirst(23)
        if codex {
            if event.hasPrefix("Z info [electron-message-handler] chatgpt_pubsub_transport_opened ") { return .connected }
            if event.hasPrefix("Z warning [electron-message-handler] chatgpt_pubsub_transport_closed ") ||
                event.hasPrefix("Z warning [electron-message-handler] chatgpt_pubsub_connection_failed ") {
                return .disconnected
            }
        } else {
            switch event {
            case " [info] watch: connecting → connected": return .connected
            case " [info] watch: connected → backoff", " [info] watch: connected → connecting",
                 " [info] watch: connecting → backoff": return .disconnected
            case " [info] watch: connected → off", " [info] watch: connecting → off",
                 " [info] watch: backoff → off": return .unknown
            default: break
            }
        }
        return nil
    }
}
