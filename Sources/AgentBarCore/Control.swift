import Foundation

public enum AgentAction: String, Sendable, CaseIterable {
    case runNow, restart, reload, disable, enable

    /// A stopped service is started; a job is run.
    public func title(for kind: AgentKind) -> String {
        switch self {
        case .runNow: kind == .service ? "Start" : "Run now"
        case .restart: "Restart"
        case .reload: "Reload"
        case .disable: "Disable"
        case .enable: "Enable"
        }
    }

    /// Past tense for the result line: "Restarted".
    public var done: String {
        switch self {
        case .runNow: "Started"
        case .restart: "Restarted"
        case .reload: "Reloaded"
        case .disable: "Disabled"
        case .enable: "Enabled"
        }
    }
}

public struct ActionResult: Equatable, Sendable {
    public var ok: Bool
    public var message: String

    public init(ok: Bool, message: String) {
        self.ok = ok
        self.message = message
    }
}

public protocol LaunchctlControlling: Sendable {
    func run(_ args: [String]) -> (status: Int32, output: String)
}

public struct SystemLaunchctlControl: LaunchctlControlling {
    public init() {}

    public func run(_ args: [String]) -> (status: Int32, output: String) {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/launchctl")
        p.arguments = args
        let out = Pipe()
        p.standardOutput = out
        p.standardError = out
        do { try p.run() } catch { return (-1, error.localizedDescription) }
        let data = out.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return (p.terminationStatus, String(decoding: data, as: UTF8.self))
    }
}

public enum Control {
    /// The actions the menu offers for an agent in its current state.
    public static func available(for s: AgentStatus) -> [AgentAction] {
        guard !s.entry.viewOnly else { return [] }
        guard let info = s.info else { return [.enable] }
        // Run now and Start fail the same way until launchd reloads the job.
        if info.stuck, !info.running { return [.reload, .disable] }
        switch s.entry.kind {
        case .job: return info.running ? [.disable] : [.runNow, .disable]
        case .service: return info.running ? [.restart, .disable] : [.runNow, .disable]
        }
    }

    /// Where an agent's plist lives when launchd has none loaded to tell us.
    public static func plistPath(_ s: AgentStatus) -> String {
        s.info?.plistPath ?? "\(NSHomeDirectory())/Library/LaunchAgents/\(s.entry.label).plist"
    }

    /// Each action as the launchctl calls it takes, run in order.
    /// Disable unloads now and keeps it off at login; Enable reverses both. Not `unload -w`.
    /// Reload unloads and loads the same plist, which clears a stuck "spawn failed"; it runs nothing.
    public static func commands(_ action: AgentAction, label: String, plist: String,
                                uid: uid_t = getuid()) -> [[String]] {
        let target = "gui/\(uid)/\(label)"
        switch action {
        case .runNow: return [["kickstart", target]]
        case .restart: return [["kickstart", "-k", target]]
        case .reload: return [["bootout", target], ["bootstrap", "gui/\(uid)", plist]]
        case .disable: return [["bootout", target], ["disable", target]]
        case .enable: return [["enable", target], ["bootstrap", "gui/\(uid)", plist]]
        }
    }

    public static func perform(_ action: AgentAction, on s: AgentStatus,
                               launchctl: LaunchctlControlling = SystemLaunchctlControl()) -> ActionResult {
        guard Control.available(for: s).contains(action) else {
            return ActionResult(ok: false, message: "\(action.title(for: s.entry.kind)) isn't available for \(s.entry.name)")
        }
        for args in commands(action, label: s.entry.label, plist: plistPath(s)) {
            let r = launchctl.run(args)
            // Booting out an agent that is already unloaded is fine when the goal is "off".
            if r.status != 0 && !(action == .disable && args[0] == "bootout") {
                let why = r.output.trimmingCharacters(in: .whitespacesAndNewlines)
                return ActionResult(ok: false, message: "\(args[0]) failed (\(r.status))\(why.isEmpty ? "" : ": \(why)")")
            }
        }
        return ActionResult(ok: true, message: action.done)
    }
}
