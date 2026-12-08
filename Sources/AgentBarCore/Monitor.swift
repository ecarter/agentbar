import Darwin
import Foundation

public struct Snapshot: Sendable {
    public var statuses: [AgentStatus]
    public var at: Date

    public init(statuses: [AgentStatus], at: Date) {
        self.statuses = statuses
        self.at = at
    }

    public var level: Level {
        let setup = statuses.flatMap(\.setup).filter { !$0.ignored }.map(\.level)
        return (statuses.map(\.level) + setup).max() ?? .ok
    }

    public var attention: [AgentStatus] { statuses.filter { $0.level >= .warn } }
    public var jobs: [AgentStatus] { statuses.filter { $0.entry.kind == .job && $0.level < .warn } }
    public var services: [AgentStatus] { statuses.filter { $0.entry.kind == .service && $0.level < .warn } }
    /// Setup problems not ignored, for the Setup section and the summary.
    public var setup: [(AgentStatus, SetupProblem)] {
        statuses.flatMap { s in s.setup.filter { !$0.ignored }.map { (s, $0) } }
    }

    /// The header line: "1 failing · 1 setup warning", "all good · 1 waiting · 2 paused", "11 agents · all good".
    public var summary: String {
        let bad = statuses.filter { $0.level == .bad }.count
        let warn = statuses.filter { $0.level == .warn }.count
        let paused = statuses.filter { $0.level == .idle && $0.paused }.count
        let idle = statuses.filter { $0.level == .idle && !$0.paused }.count
        let setupCount = setup.count
        var parts: [String] = []
        if bad > 0 { parts.append("\(bad) failing") }
        if warn > 0 { parts.append("\(warn) \(warn == 1 ? "needs" : "need") a look") }
        if setupCount > 0 { parts.append("\(setupCount) setup warning\(setupCount == 1 ? "" : "s")") }
        if parts.isEmpty {
            let quiet = [idle > 0 ? "\(idle) waiting" : nil, paused > 0 ? "\(paused) paused" : nil].compactMap { $0 }
            return quiet.isEmpty ? "\(statuses.count) agent\(statuses.count == 1 ? "" : "s") · all good"
                : (["all good"] + quiet).joined(separator: " · ")
        }
        return parts.joined(separator: " · ")
    }
}

/// Polls launchd for every watched agent and applies the rules.
public final class Monitor: @unchecked Sendable {
    private let launchctl: LaunchctlRunning
    private let probe: Probe
    private var history = RunHistory()
    private let lock = NSLock()

    public init(launchctl: LaunchctlRunning = SystemLaunchctl(), probe: Probe = .system) {
        self.launchctl = launchctl
        self.probe = probe
    }

    public func poll(_ agents: [AgentEntry]) -> Snapshot {
        lock.lock()
        defer { lock.unlock() }
        let now = probe.now()
        let disabled = LaunchctlParser.disabled(launchctl.printDisabled())
        let statuses = agents.map { entry in
            let info = LaunchctlParser.parse(launchctl.print(label: entry.label))
            let r = info.map { history.record(label: entry.label, runs: $0.runs, at: now) } ?? (0, 0)
            return Rules.evaluate(entry, info: info, restarts: r, disabled: disabled.contains(entry.label), probe: probe)
        }
        return Snapshot(statuses: statuses, at: now)
    }
}

extension Probe {
    public static let system = Probe(
        now: { Date() },
        fileExists: { FileManager.default.fileExists(atPath: $0) },
        modified: { (try? FileManager.default.attributesOfItem(atPath: $0))?[.modificationDate] as? Date },
        portOpen: { port in connects("127.0.0.1", port) || connects("::1", port) },
        elapsed: { pid in
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/bin/ps")
            p.arguments = ["-o", "etime=", "-p", String(pid)]
            let out = Pipe()
            p.standardOutput = out
            p.standardError = FileHandle.nullDevice
            guard (try? p.run()) != nil else { return nil }
            let text = String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            p.waitUntilExit()
            return parseElapsed(text.trimmingCharacters(in: .whitespacesAndNewlines))
        },
        runs: { RunLog.read(label: $0) }
    )

    /// `ps` etime: [[dd-]hh:]mm:ss
    public static func parseElapsed(_ s: String) -> TimeInterval? {
        guard !s.isEmpty else { return nil }
        let dayParts = s.split(separator: "-")
        let days = dayParts.count == 2 ? Double(dayParts[0]) ?? 0 : 0
        let clock = (dayParts.last ?? "").split(separator: ":").compactMap { Double($0) }
        guard !clock.isEmpty else { return nil }
        let secs = clock.reversed().enumerated().reduce(0.0) { $0 + $1.element * pow(60, Double($1.offset)) }
        return days * 86400 + secs
    }

    /// A TCP connect with a short timeout; review servers may listen on IPv4 or IPv6 only.
    static func connects(_ host: String, _ port: Int, timeoutMs: Int32 = 300) -> Bool {
        var hints = addrinfo(ai_flags: AI_NUMERICHOST, ai_family: AF_UNSPEC, ai_socktype: SOCK_STREAM,
                             ai_protocol: 0, ai_addrlen: 0, ai_canonname: nil, ai_addr: nil, ai_next: nil)
        var res: UnsafeMutablePointer<addrinfo>?
        guard getaddrinfo(host, String(port), &hints, &res) == 0, let ai = res else { return false }
        defer { freeaddrinfo(res) }
        let fd = socket(ai.pointee.ai_family, ai.pointee.ai_socktype, ai.pointee.ai_protocol)
        guard fd >= 0 else { return false }
        defer { close(fd) }
        _ = fcntl(fd, F_SETFL, fcntl(fd, F_GETFL) | O_NONBLOCK)
        if connect(fd, ai.pointee.ai_addr, ai.pointee.ai_addrlen) == 0 { return true }
        guard errno == EINPROGRESS else { return false }
        var pfd = pollfd(fd: fd, events: Int16(POLLOUT), revents: 0)
        guard poll(&pfd, 1, timeoutMs) == 1 else { return false }
        var err: Int32 = 0
        var len = socklen_t(MemoryLayout<Int32>.size)
        getsockopt(fd, SOL_SOCKET, SO_ERROR, &err, &len)
        return err == 0
    }
}
