import Foundation
import Darwin

// MARK: - AI agent tracking
//
// Finds AI agent processes (Claude Code, Codex, Gemini CLI, local model servers, …),
// adds the processes they start (shells, tools, MCP servers) and measures their power.
// Power comes from the per-process energy counter of macOS (Apple silicon). It counts the
// processor; GPU work of local models is only partly included.

struct AgentGroup: Identifiable, Equatable {
    var id: String { name }
    var name: String
    var processes: Int
    var watts: Double
    var cpu: Double          // percent of one core
    var working: Bool        // used the processor during the last scan
}

private struct AgentRule {
    let name: String
    let names: Set<String>          // executable names
    let args: [String]              // matched in the arguments of node / bun / python
}

private let rules: [AgentRule] = [
    AgentRule(name: "Claude Code", names: ["claude"], args: ["@anthropic-ai/claude-code", "claude-code/cli"]),
    AgentRule(name: "Codex", names: ["codex"], args: ["@openai/codex"]),
    AgentRule(name: "Gemini CLI", names: ["gemini"], args: ["@google/gemini-cli"]),
    AgentRule(name: "Cursor Agent", names: ["cursor-agent"], args: []),
    AgentRule(name: "OpenCode", names: ["opencode"], args: ["opencode-ai"]),
    AgentRule(name: "Aider", names: ["aider"], args: ["aider"]),
    AgentRule(name: "Goose", names: ["goose", "goosed"], args: []),
    AgentRule(name: "Ollama", names: ["ollama"], args: []),
    AgentRule(name: "LM Studio", names: ["lms", "LM Studio"], args: []),
    AgentRule(name: "llama.cpp", names: ["llama-server", "llama-cli"], args: []),
    AgentRule(name: "MLX", names: [], args: ["mlx_lm"]),
]
private let interpreters: Set<String> = ["node", "bun", "deno", "python", "python3", "Python"]

final class AgentScanner {
    private var pathCache: [pid_t: String] = [:]
    private var ruleCache: [pid_t: Int] = [:]          // -1 = no match
    private var last: [pid_t: (energy: UInt64, cpu: UInt64)] = [:]
    private var lastScan: Date?
    private let timebase: Double = {
        var tb = mach_timebase_info_data_t()
        mach_timebase_info(&tb)
        return Double(tb.numer) / Double(tb.denom)
    }()

    func scan() -> [AgentGroup] {
        let now = Date.now
        let dt = lastScan.map { now.timeIntervalSince($0) } ?? 0
        lastScan = now

        // All pids and parents.
        let n = proc_listallpids(nil, 0)
        guard n > 0 else { return [] }
        var pids = [pid_t](repeating: 0, count: Int(n) + 64)
        let count = Int(proc_listallpids(&pids, Int32(pids.count * MemoryLayout<pid_t>.size)))
        pids = Array(pids.prefix(max(0, count))).filter { $0 > 0 }

        var parent: [pid_t: pid_t] = [:]
        parent.reserveCapacity(pids.count)
        for pid in pids {
            var info = proc_bsdinfo()
            let size = Int32(MemoryLayout<proc_bsdinfo>.size)
            if proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size {
                parent[pid] = pid_t(info.pbi_ppid)
            }
        }
        // Forget processes that ended.
        let alive = Set(parent.keys)
        pathCache = pathCache.filter { alive.contains($0.key) }
        ruleCache = ruleCache.filter { alive.contains($0.key) }
        last = last.filter { alive.contains($0.key) }

        // Which rule (if any) owns each process: itself or its nearest matching ancestor.
        var owner: [pid_t: Int] = [:]
        func ownerOf(_ pid: pid_t, depth: Int = 0) -> Int {
            if let o = owner[pid] { return o }
            var o = rule(for: pid)
            if o < 0, depth < 40, let p = parent[pid], p > 1, p != pid {
                o = ownerOf(p, depth: depth + 1)
            }
            owner[pid] = o
            return o
        }

        var groups: [Int: AgentGroup] = [:]
        for pid in parent.keys {
            let o = ownerOf(pid)
            guard o >= 0 else { continue }
            var g = groups[o] ?? AgentGroup(name: rules[o].name, processes: 0, watts: 0, cpu: 0, working: false)
            g.processes += 1
            if let u = usage(pid) {
                if let prev = last[pid], dt > 0 {
                    let de = u.energy >= prev.energy ? Double(u.energy - prev.energy) : 0
                    let dc = u.cpu >= prev.cpu ? Double(u.cpu - prev.cpu) * timebase : 0
                    g.watts += de / 1e9 / dt
                    g.cpu += dc / 1e9 / dt * 100
                }
                last[pid] = u
            }
            groups[o] = g
        }
        return groups.values
            .map { var g = $0; g.working = g.cpu >= 2 || g.watts >= 0.2; return g }
            .sorted { $0.watts == $1.watts ? $0.name < $1.name : $0.watts > $1.watts }
    }

    private func rule(for pid: pid_t) -> Int {
        if let r = ruleCache[pid] { return r }
        let path = self.path(pid)
        let base = (path as NSString).lastPathComponent
        var r = rules.firstIndex { $0.names.contains(base) } ?? -1
        // Apps such as "LM Studio.app" run helpers inside their bundle.
        if r < 0, path.contains("/LM Studio.app/") { r = rules.firstIndex { $0.name == "LM Studio" } ?? -1 }
        if r < 0, interpreters.contains(base) || base.hasPrefix("python") {
            let args = arguments(pid)
            r = rules.firstIndex { rule in rule.args.contains { args.contains($0) } } ?? -1
        }
        ruleCache[pid] = r
        return r
    }

    private func path(_ pid: pid_t) -> String {
        if let p = pathCache[pid] { return p }
        var buf = [CChar](repeating: 0, count: 4 * Int(MAXPATHLEN))
        let p = proc_pidpath(pid, &buf, UInt32(buf.count)) > 0 ? String(cString: buf) : ""
        pathCache[pid] = p
        return p
    }

    /// The command line of a process (same user only), joined by spaces.
    private func arguments(_ pid: pid_t) -> String {
        var mib: [Int32] = [CTL_KERN, KERN_PROCARGS2, pid]
        var size = 0
        guard sysctl(&mib, 3, nil, &size, nil, 0) == 0, size > 0 else { return "" }
        var buf = [UInt8](repeating: 0, count: size)
        guard sysctl(&mib, 3, &buf, &size, nil, 0) == 0 else { return "" }
        // Layout: argc (Int32), exec path, NULs, argv[0..argc-1], env…
        let bytes = buf.prefix(min(size, 8192)).dropFirst(MemoryLayout<Int32>.size)
        return String(decoding: bytes.map { $0 == 0 ? 32 : $0 }, as: UTF8.self)
    }

    private func usage(_ pid: pid_t) -> (energy: UInt64, cpu: UInt64)? {
        var info = rusage_info_v6()
        let ok = withUnsafeMutablePointer(to: &info) { ptr in
            ptr.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) {
                proc_pid_rusage(pid, RUSAGE_INFO_V6, $0)
            }
        }
        guard ok == 0 else { return nil }
        return (info.ri_energy_nj, info.ri_user_time + info.ri_system_time)
    }
}
