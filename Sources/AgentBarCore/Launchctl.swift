import Foundation

public enum LastExit: Equatable, Sendable {
    case never
    case code(Int)
    case signal(Int)
}

/// One `StartCalendarInterval` entry. A nil field matches every value, as in launchd.
public struct CalendarSlot: Equatable, Sendable {
    public var minute: Int?
    public var hour: Int?
    public var weekday: Int?
    public var day: Int?
    public var month: Int?

    public init(minute: Int? = nil, hour: Int? = nil, weekday: Int? = nil, day: Int? = nil, month: Int? = nil) {
        self.minute = minute
        self.hour = hour
        self.weekday = weekday
        self.day = day
        self.month = month
    }
}

/// What `launchctl print gui/<uid>/<label>` reports about a loaded agent.
public struct ServiceInfo: Equatable, Sendable {
    public var state: String
    public var pid: Int?
    /// Launches since the agent was loaded, so a reload resets it.
    public var runs: Int
    public var lastExit: LastExit
    /// launchd's "last exit reason", e.g. OS_REASON_CODESIGNING when macOS killed the program at launch.
    /// launchd drops the line once the job exits normally again.
    public var lastExitReason: String?
    /// launchd's "job state", e.g. "exited" or "spawn failed".
    public var jobState: String?
    public var plistPath: String?
    public var program: String?
    public var arguments: [String]
    public var stdoutPath: String?
    public var stderrPath: String?
    public var calendar: [CalendarSlot]

    public init(state: String, pid: Int? = nil, runs: Int = 0, lastExit: LastExit = .never, plistPath: String? = nil,
                program: String? = nil, arguments: [String] = [], stdoutPath: String? = nil, stderrPath: String? = nil,
                calendar: [CalendarSlot] = []) {
        self.state = state
        self.pid = pid
        self.runs = runs
        self.lastExit = lastExit
        self.plistPath = plistPath
        self.program = program
        self.arguments = arguments
        self.stdoutPath = stdoutPath
        self.stderrPath = stderrPath
        self.calendar = calendar
    }

    public var running: Bool { state == "running" }

    /// macOS refused to start the program (code signing / launch constraints), so the job never ran.
    public var killedAtLaunch: Bool { lastExitReason == "OS_REASON_CODESIGNING" }

    /// launchd can't start the job at all until it is reloaded: "spawn failed" with exit 78 (EX_CONFIG).
    /// Seen 2026-11-18 on four jobs after their program was replaced; later fires and kickstarts
    /// fail the same way, and bootout + bootstrap clears it. A kill at launch also leaves
    /// "spawn failed", but with OS_REASON_CODESIGNING and no exit code, and that one passes.
    public var stuck: Bool { jobState == "spawn failed" && lastExit == .code(78) }
}

public enum LaunchctlParser {
    /// Parses `launchctl print` output; nil when launchd has no such service loaded.
    public static func parse(_ text: String) -> ServiceInfo? {
        guard text.contains(" = {"), !text.contains("Could not find service") else { return nil }
        var info = ServiceInfo(state: "unknown", pid: nil, runs: 0, lastExit: .never, plistPath: nil,
                               program: nil, arguments: [], stdoutPath: nil, stderrPath: nil, calendar: [])
        var block: [String] = []
        var slot: CalendarSlot?

        for raw in text.split(separator: "\n", omittingEmptySubsequences: false) {
            let depth = raw.prefix(while: { $0 == "\t" }).count
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line == "}" {
                if block.last == "descriptor", let s = slot { info.calendar.append(s); slot = nil }
                if depth > 0, !block.isEmpty { block.removeLast() }
                continue
            }
            if line.hasSuffix("=> {") || line.hasSuffix("= {") {
                let key = line.components(separatedBy: " =")[0].trimmingCharacters(in: .whitespaces)
                if depth > 0 { block.append(key) }
                if key == "descriptor", block.contains("event triggers") { slot = CalendarSlot() }
                continue
            }
            if block == ["arguments"] {
                info.arguments.append(line)
                continue
            }
            if block.last == "descriptor", slot != nil, let (k, v) = pair(line, separator: "=>") {
                let n = Int(v)
                switch k.trimmingCharacters(in: CharacterSet(charactersIn: "\"")) {
                case "Minute": slot?.minute = n
                case "Hour": slot?.hour = n
                case "Weekday": slot?.weekday = n
                case "Day": slot?.day = n
                case "Month": slot?.month = n
                default: break
                }
                continue
            }
            guard depth == 1, block.isEmpty, let (k, v) = pair(line, separator: "=") else { continue }
            switch k {
            case "state": info.state = v
            case "pid": info.pid = Int(v)
            case "runs": info.runs = Int(v) ?? 0
            case "path": info.plistPath = v
            case "program": info.program = v
            case "stdout path": info.stdoutPath = v
            case "stderr path": info.stderrPath = v
            case "last exit reason": info.lastExitReason = v
            case "job state": info.jobState = v
            case "last exit code":
                // "0", "(never exited)", or a code with its name: "78: EX_CONFIG".
                if let n = Int(v.prefix { $0 != ":" }) { info.lastExit = .code(n) }
            case "last terminating signal":
                // "Terminated: 15"
                if let n = v.split(separator: ":").last.flatMap({ Int($0.trimmingCharacters(in: .whitespaces)) }) {
                    info.lastExit = .signal(n)
                }
            default: break
            }
        }
        return info
    }

    /// The labels `launchctl print-disabled` lists as disabled.
    public static func disabled(_ text: String) -> Set<String> {
        Set(text.split(separator: "\n").compactMap { line in
            guard let (k, v) = pair(line.trimmingCharacters(in: .whitespaces), separator: "=>"), v == "disabled" else { return nil }
            return k.trimmingCharacters(in: CharacterSet(charactersIn: "\""))
        })
    }

    private static func pair(_ line: String, separator: String) -> (String, String)? {
        guard let r = line.range(of: " \(separator) ") else { return nil }
        return (String(line[..<r.lowerBound]), String(line[r.upperBound...]))
    }
}

public protocol LaunchctlRunning: Sendable {
    func print(label: String) -> String
    func printDisabled() -> String
}

extension LaunchctlRunning {
    public func printDisabled() -> String { "" }
}

public struct SystemLaunchctl: LaunchctlRunning {
    public init() {}

    public func print(label: String) -> String {
        run(["print", "gui/\(getuid())/\(label)"])
    }

    public func printDisabled() -> String {
        run(["print-disabled", "gui/\(getuid())"])
    }

    private func run(_ args: [String]) -> String {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/launchctl")
        p.arguments = args
        let out = Pipe()
        p.standardOutput = out
        p.standardError = out
        do { try p.run() } catch { return "" }
        let data = out.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return String(decoding: data, as: UTF8.self)
    }
}
