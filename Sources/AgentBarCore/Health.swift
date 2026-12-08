import Foundation

/// Severity, ordered so the worst state wins the menu bar glyph.
public enum Level: Int, Comparable, Sendable {
    case ok, idle, warn, bad

    public static func < (a: Level, b: Level) -> Bool { a.rawValue < b.rawValue }
}

/// The facts about the machine that the rules read, swappable in tests.
public struct Probe: Sendable {
    public var now: @Sendable () -> Date
    public var fileExists: @Sendable (String) -> Bool
    public var modified: @Sendable (String) -> Date?
    public var portOpen: @Sendable (Int) -> Bool
    /// Seconds a process has been running.
    public var elapsed: @Sendable (Int) -> TimeInterval?
    /// A job's runs from the `agentbar-run` log, oldest first.
    public var runs: @Sendable (String) -> [JobRun]

    public init(now: @escaping @Sendable () -> Date, fileExists: @escaping @Sendable (String) -> Bool,
                modified: @escaping @Sendable (String) -> Date?, portOpen: @escaping @Sendable (Int) -> Bool,
                elapsed: @escaping @Sendable (Int) -> TimeInterval?,
                runs: @escaping @Sendable (String) -> [JobRun] = { _ in [] }) {
        self.now = now
        self.fileExists = fileExists
        self.modified = modified
        self.portOpen = portOpen
        self.elapsed = elapsed
        self.runs = runs
    }
}

public struct SetupProblem: Equatable, Sendable {
    public var level: Level
    public var text: String
    /// Listed in the agent's `ignoreSetup`: still shown in its submenu, but it no longer colors the glyph.
    public var ignored: Bool

    public init(level: Level, text: String, ignored: Bool = false) {
        self.level = level
        self.text = text
        self.ignored = ignored
    }
}

public struct AgentStatus: Identifiable, Sendable {
    public var entry: AgentEntry
    public var level: Level
    public var detail: String
    public var meta: String
    public var info: ServiceInfo?
    public var setup: [SetupProblem]
    public var lastRun: Date?
    /// A job's runs from the wrapper's log, oldest first; empty without the wrapper.
    public var runs: [JobRun]
    /// A job whose last run said "paused:": grey, and counted apart from the ones waiting.
    public var paused = false

    public var id: String { entry.label }

    public init(entry: AgentEntry, level: Level, detail: String, meta: String, info: ServiceInfo?,
                setup: [SetupProblem], lastRun: Date? = nil, runs: [JobRun] = []) {
        self.entry = entry
        self.level = level
        self.detail = detail
        self.meta = meta
        self.info = info
        self.setup = setup
        self.lastRun = lastRun
        self.runs = runs
    }
}

/// Launch counts seen on earlier polls, so a crash loop shows even while a pid is up.
public struct RunHistory: Sendable {
    public static let window: TimeInterval = 10 * 60
    private var samples: [String: [(Date, Int)]] = [:]

    public init() {}

    /// Records this poll's count and returns the launches seen inside the window.
    public mutating func record(label: String, runs: Int, at now: Date) -> (restarts: Int, minutes: Int) {
        var s = samples[label, default: []].filter { now.timeIntervalSince($0.0) <= Self.window }
        // A reload resets launchd's count; start over rather than report a negative.
        if let last = s.last, runs < last.1 { s = [] }
        s.append((now, runs))
        samples[label] = s
        guard let first = s.first else { return (0, 0) }
        return (runs - first.1, max(1, Int((now.timeIntervalSince(first.0) / 60).rounded(.up))))
    }
}

public enum Rules {
    public static let crashLoopRestarts = 3

    /// `disabled`: launchd keeps the agent off at login, so its being unloaded is on purpose.
    public static func evaluate(_ entry: AgentEntry, info: ServiceInfo?, restarts: (restarts: Int, minutes: Int),
                                disabled: Bool = false, probe: Probe) -> AgentStatus {
        let setup = (info.map { SetupChecks.check($0, probe: probe) } ?? []).map {
            SetupProblem(level: $0.level, text: $0.text, ignored: entry.ignoredSetup.contains($0.text))
        }
        var s = AgentStatus(entry: entry, level: .bad, detail: "not loaded", meta: "", info: info, setup: setup)
        guard let info else {
            if disabled { (s.level, s.detail) = (.idle, "disabled") }
            return s
        }
        switch entry.kind {
        case .service: service(&s, info, restarts, probe)
        case .job: job(&s, info, probe)
        }
        // Not a failure of the job's own code, which never started: say so, since the fix is a reload.
        if info.stuck, !info.running {
            (s.level, s.detail) = (.bad, "spawn failed · stuck until reloaded")
        }
        return s
    }

    private static func service(_ s: inout AgentStatus, _ info: ServiceInfo, _ r: (restarts: Int, minutes: Int),
                                _ probe: Probe) {
        let entry = s.entry
        if let path = entry.waitsFor, !probe.fileExists(path) {
            (s.level, s.detail) = (.idle, "waiting for \(entry.waitLabel ?? path)")
            return
        }
        if r.restarts >= crashLoopRestarts {
            (s.level, s.detail) = (.bad, "restarted \(r.restarts)× in \(r.minutes) min · \(describe(info.lastExit))")
            s.meta = "now"
            return
        }
        if info.running {
            if let port = entry.port, !probe.portOpen(port) {
                (s.level, s.detail) = (.bad, "running, but :\(port) not answering")
            } else {
                var parts = ["running"]
                if let port = entry.port { parts.append(":\(port)") }
                if entry.waitsFor != nil, let w = entry.waitLabel { parts.append("\(w) mounted") }
                if entry.viewOnly { parts.append("view only") }
                (s.level, s.detail) = (.ok, parts.joined(separator: " · "))
            }
            s.meta = info.pid.flatMap(probe.elapsed).map(Format.duration) ?? ""
            return
        }
        switch info.lastExit {
        case .code(0): (s.level, s.detail) = (.ok, "started at login")
        case .never: (s.level, s.detail) = (.bad, "loaded, never started")
        default: (s.level, s.detail) = (.bad, "stopped · \(describe(info.lastExit))")
        }
    }

    private static func job(_ s: inout AgentStatus, _ info: ServiceInfo, _ probe: Probe) {
        let now = probe.now()
        let runs = probe.runs(s.entry.label)
        s.runs = runs
        if info.running {
            (s.level, s.detail, s.meta) = (.ok, "running now", "now")
            if let open = runs.last, open.end == nil, let usual = usualDuration(runs) {
                let so = now.timeIntervalSince(open.start)
                if so > max(3 * usual, usual + 3600) {
                    (s.level, s.detail) = (.warn, "running \(Format.duration(so)) · usually \(Format.duration(usual))")
                }
            }
            return
        }
        // The wrapper's log has the last run. Without it, the job's log file's last write stands in.
        let last = runs.last
        let lastRun = last?.start ?? (info.stdoutPath ?? info.stderrPath).flatMap(probe.modified)
        s.lastRun = lastRun
        s.meta = (last.map { $0.end ?? $0.start } ?? lastRun).map { Format.when($0, now: now) } ?? "—"
        // A fire from before the plist was last written belongs to an older schedule (or to before the job
        // existed), so the job cannot have missed it: a new job reads "no runs yet", a moved one its last run.
        let writtenSince = { (due: Date) in
            info.plistPath.flatMap(probe.modified).map { $0 >= due } ?? false
        }
        if let due = Schedule.lastFire(info.calendar, before: now), lastRun.map({ $0 < due }) ?? true,
           !writtenSince(due) {
            let late = now.timeIntervalSince(due)
            if info.killedAtLaunch {
                // A changed program file (a reinstalled wrapper, say) can make macOS kill its next launch.
                (s.level, s.detail) = (.bad, "due \(Format.when(due, now: now)) · killed by macOS at launch")
            } else if late > s.entry.graceHours * 3600 {
                (s.level, s.detail) = (.bad, "due \(Format.when(due, now: now)) · no run yet · \(Format.duration(late)) late")
            } else {
                (s.level, s.detail) = (.idle, "due \(Format.when(due, now: now)) · waiting to run")
            }
            return
        }
        if let last {
            switch last.exit {
            case nil: (s.level, s.detail) = (.bad, "last run cut off · no exit recorded")
            case .code(0)?:
                (s.level, s.detail) = (last.level(running: false), last.result ?? "last run exited 0")
                s.paused = last.paused
            case let exit?:
                (s.level, s.detail) = (.bad, ["last run \(describe(exit))", last.result].compactMap { $0 }.joined(separator: " · "))
            }
            return
        }
        switch info.lastExit {
        case .code(0): (s.level, s.detail) = (.ok, "last run exited 0")
        case .never:
            // launchd drops exit codes when an agent is reloaded (a restart reloads them all), so a
            // logged run with no code may have failed. Grey, not green: the result is unknown.
            if lastRun == nil {
                (s.level, s.detail) = (.ok, "no runs yet")
            } else {
                (s.level, s.detail) = (.idle, "result unknown since reload")
            }
        default: (s.level, s.detail) = (.bad, "last run \(describe(info.lastExit))")
        }
    }

    /// The median length of the last seven finished runs, once there are three.
    static func usualDuration(_ runs: [JobRun]) -> TimeInterval? {
        let d = runs.compactMap(\.duration).suffix(7).sorted()
        return d.count >= 3 ? d[d.count / 2] : nil
    }

    public static func describe(_ e: LastExit) -> String {
        switch e {
        case .never: "never exited"
        case .code(let n): "exit \(n)"
        case .signal(let n): "signal \(n)"
        }
    }
}

public enum Schedule {
    /// The most recent time at or before `now` that any slot fires.
    public static func lastFire(_ slots: [CalendarSlot], before now: Date, calendar cal: Calendar = .current) -> Date? {
        var best: Date?
        let today = cal.startOfDay(for: now)
        for back in 0...8 {
            guard let day = cal.date(byAdding: .day, value: -back, to: today) else { continue }
            let c = cal.dateComponents([.weekday, .day, .month], from: day)
            for slot in slots {
                // launchd counts Sunday as 0 or 7; Foundation counts it as 1.
                if let w = slot.weekday, (w % 7) + 1 != c.weekday { continue }
                if let d = slot.day, d != c.day { continue }
                if let m = slot.month, m != c.month { continue }
                for h in slot.hour.map({ [$0] }) ?? Array(0..<24) {
                    let date = cal.date(bySettingHour: h, minute: slot.minute ?? 0, second: 0, of: day)
                    if let date, date <= now, best.map({ date > $0 }) ?? true { best = date }
                }
            }
            if best != nil { return best }
        }
        return best
    }
}

public enum SetupChecks {
    public static func check(_ info: ServiceInfo, probe: Probe) -> [SetupProblem] {
        var out: [SetupProblem] = []
        let exe = info.program ?? info.arguments.first
        let scripts = info.arguments.dropFirst().filter {
            $0.hasPrefix("/") && [".sh", ".py", ".js", ".mjs"].contains(where: $0.hasSuffix)
        }
        for path in [exe].compactMap({ $0 }) + scripts where path.hasPrefix("/") && !probe.fileExists(path) {
            out.append(SetupProblem(level: .bad, text: "missing \(Format.home(path))"))
        }
        let all = [exe, info.stdoutPath, info.stderrPath].compactMap { $0 } + info.arguments
        if all.contains(where: { $0.contains("/Documents/") }) {
            out.append(SetupProblem(level: .warn, text: "runs from ~/Documents, which macOS blocks"))
        }
        if [info.stdoutPath, info.stderrPath].compactMap({ $0 }).contains(where: { $0.hasPrefix("/tmp/") || $0.hasPrefix("/private/tmp/") }) {
            out.append(SetupProblem(level: .warn, text: "logs to /tmp, cleared on restart"))
        }
        if let pinned = all.first(where: { $0.contains("/.nvm/versions/node/") }),
           let v = pinned.components(separatedBy: "/.nvm/versions/node/").last?.split(separator: "/").first {
            out.append(SetupProblem(level: .warn, text: "pins nvm node \(v)"))
        }
        return out
    }
}

public enum Format {
    public static func duration(_ t: TimeInterval) -> String {
        let m = Int(t / 60)
        if m < 60 { return "\(max(m, 0))m" }
        if m < 48 * 60 { return "\(m / 60)h" }
        return "\(m / 1440)d"
    }

    /// "04:21" today, "Mon" within the week, "Oct 3" before that.
    public static func when(_ d: Date, now: Date, calendar cal: Calendar = .current) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        if cal.isDate(d, inSameDayAs: now) {
            f.dateFormat = "HH:mm"
        } else if now.timeIntervalSince(d) < 6 * 86400 {
            f.dateFormat = "EEE"
        } else {
            f.dateFormat = "MMM d"
        }
        return f.string(from: d)
    }

    public static func home(_ path: String) -> String {
        path.hasPrefix(NSHomeDirectory()) ? "~" + path.dropFirst(NSHomeDirectory().count) : path
    }
}
