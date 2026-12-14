// Sandbox probe: tries, from inside the App Sandbox, each thing AgentBar does to watch and
// control LaunchAgents, and writes what happened to report.txt in its container.
//
//   SandboxProbe checks <label> [port]       read-only checks against one loaded agent
//   SandboxProbe control <launchctl args>    one launchctl control call, e.g. kickstart gui/501/x
//
// Not part of AgentBar: a throwaway to answer "can AgentBar work as a Mac App Store app?".

import Foundation
import ServiceManagement

let uid = getuid()
/// The real home folder. Inside the sandbox NSHomeDirectory() is the app's container.
let realHome = String(cString: getpwuid(uid)!.pointee.pw_dir)
let cli = Array(CommandLine.arguments.dropFirst())
/// A loaded agent to read, and a port to try: `checks <label> [port]`.
let watchedLabel = cli.count > 1 ? cli[1] : ""
let watchedPort = cli.count > 2 ? Int(cli[2]) ?? 0 : 0

var lines: [String] = []
func report(_ name: String, _ ok: Bool, _ detail: String) {
    let clean = detail.replacingOccurrences(of: "\n", with: " | ").prefix(220)
    lines.append("\(ok ? "PASS" : "FAIL")  \(name): \(clean)")
}

func run(_ path: String, _ args: [String]) -> (status: Int32, output: String) {
    let p = Process()
    p.executableURL = URL(fileURLWithPath: path)
    p.arguments = args
    let out = Pipe()
    p.standardOutput = out
    p.standardError = out
    do { try p.run() } catch { return (-1, "could not start: \(error.localizedDescription)") }
    let data = out.fileHandleForReading.readDataToEndOfFile()
    p.waitUntilExit()
    return (p.terminationStatus, String(decoding: data, as: UTF8.self))
}

func firstLines(_ s: String, _ n: Int = 3) -> String {
    s.split(separator: "\n").prefix(n).joined(separator: "\n")
}

func connects(_ host: String, _ port: Int) -> (Bool, String) {
    var hints = addrinfo(ai_flags: AI_NUMERICHOST, ai_family: AF_UNSPEC, ai_socktype: SOCK_STREAM,
                         ai_protocol: 0, ai_addrlen: 0, ai_canonname: nil, ai_addr: nil, ai_next: nil)
    var res: UnsafeMutablePointer<addrinfo>?
    guard getaddrinfo(host, String(port), &hints, &res) == 0, let ai = res else { return (false, "getaddrinfo failed") }
    defer { freeaddrinfo(res) }
    let fd = socket(ai.pointee.ai_family, ai.pointee.ai_socktype, ai.pointee.ai_protocol)
    guard fd >= 0 else { return (false, "socket: \(String(cString: strerror(errno)))") }
    defer { close(fd) }
    if connect(fd, ai.pointee.ai_addr, ai.pointee.ai_addrlen) == 0 { return (true, "connected") }
    return (false, "connect: \(String(cString: strerror(errno)))")
}

func checks() {
    lines.append("container home (NSHomeDirectory): \(NSHomeDirectory())")
    lines.append("real home: \(realHome)")
    lines.append("")

    // 1. launchd state, the way AgentBar reads it now.
    let one = run("/bin/launchctl", ["print", "gui/\(uid)/\(watchedLabel)"])
    report("launchctl print <label>", one.status == 0 && one.output.contains(" = {"),
           "exit \(one.status): \(firstLines(one.output))")
    let all = run("/bin/launchctl", ["print", "gui/\(uid)"])
    report("launchctl print gui/<uid> (all services)", all.status == 0 && all.output.contains("services = {"),
           "exit \(all.status), \(all.output.count) bytes: \(firstLines(all.output, 2))")
    let dis = run("/bin/launchctl", ["print-disabled", "gui/\(uid)"])
    report("launchctl print-disabled", dis.status == 0 && dis.output.contains("=>"),
           "exit \(dis.status): \(firstLines(dis.output, 2))")
    let list = run("/bin/launchctl", ["list"])
    report("launchctl list", list.status == 0 && list.output.contains(watchedLabel),
           "exit \(list.status), lists the watched label: \(list.output.contains(watchedLabel))")

    // 1b. The old ServiceManagement API, in case launchctl itself is blocked.
    if let d = SMJobCopyDictionary(kSMDomainUserLaunchd, watchedLabel as CFString)?.takeRetainedValue() as? [String: Any] {
        report("SMJobCopyDictionary (deprecated)", true, "keys: \(d.keys.sorted().joined(separator: ","))")
    } else {
        report("SMJobCopyDictionary (deprecated)", false, "returned nil")
    }

    // 2. Discovery: list ~/Library/LaunchAgents and read one plist.
    let agentsDir = "\(realHome)/Library/LaunchAgents"
    do {
        let names = try FileManager.default.contentsOfDirectory(atPath: agentsDir).filter { $0.hasSuffix(".plist") }
        report("list ~/Library/LaunchAgents", !names.isEmpty, "\(names.count) plists")
    } catch {
        report("list ~/Library/LaunchAgents", false, error.localizedDescription)
    }
    let plist = "\(agentsDir)/\(watchedLabel).plist"
    do {
        let data = try Data(contentsOf: URL(fileURLWithPath: plist))
        let obj = try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any]
        report("read one plist", obj?["Label"] as? String == watchedLabel, "Label = \(obj?["Label"] ?? "none")")
    } catch {
        report("read one plist", false, error.localizedDescription)
    }

    // 3. Run history the agentbar-run wrapper writes.
    let state = "\(realHome)/.local/state/agentbar"
    do {
        let logs = try FileManager.default.contentsOfDirectory(atPath: state).filter { $0.hasSuffix(".jsonl") }
        if let first = logs.first {
            let text = try String(contentsOfFile: "\(state)/\(first)", encoding: .utf8)
            report("read run logs (~/.local/state/agentbar)", true, "\(logs.count) logs, \(first): \(text.count) chars")
        } else {
            report("read run logs (~/.local/state/agentbar)", false, "listed, but no .jsonl files")
        }
    } catch {
        report("read run logs (~/.local/state/agentbar)", false, error.localizedDescription)
    }

    // 4. Health checks: does a program or log path exist, and when did it change.
    for path in ["\(realHome)/Library/Logs", "\(realHome)/src", "/opt/homebrew/bin/brew", "/usr/bin/true"] {
        let exists = FileManager.default.fileExists(atPath: path)
        let date = (try? FileManager.default.attributesOfItem(atPath: path))?[.modificationDate] as? Date
        report("stat \(path.replacingOccurrences(of: realHome, with: "~"))", exists && date != nil,
               "exists=\(exists) modified=\(date.map { "\($0)" } ?? "unreadable")")
    }

    // 5. Uptime of a running service, via /bin/ps.
    let ps = run("/bin/ps", ["-o", "etime=", "-p", "1"])
    report("/bin/ps etime", ps.status == 0 && !ps.output.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
           "exit \(ps.status): \(ps.output.trimmingCharacters(in: .whitespacesAndNewlines))")

    // 5b. The same uptime without ps: sysctl KERN_PROC_PID for the service's pid.
    if let pidText = one.output.split(separator: "\n").first(where: { $0.hasPrefix("\tpid = ") }),
       let pid = Int32(pidText.dropFirst("\tpid = ".count)) {
        var info = kinfo_proc()
        var size = MemoryLayout<kinfo_proc>.stride
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, pid]
        let rc = sysctl(&mib, 4, &info, &size, nil, 0)
        let start = info.kp_proc.p_un.__p_starttime.tv_sec
        report("sysctl start time of pid \(pid)", rc == 0 && start > 0,
               rc == 0 ? "up \(Int(Date().timeIntervalSince1970) - start)s" : "sysctl: \(String(cString: strerror(errno)))")
    } else {
        report("sysctl start time", false, "no pid in launchctl print")
    }

    // 6. Port check on a local service.
    if watchedPort > 0 {
        let (open, why) = connects("127.0.0.1", watchedPort)
        report("TCP connect 127.0.0.1:\(watchedPort)", open, why)
    }
}

let args = cli
lines.append("SandboxProbe \(Date())  args: \(args.joined(separator: " "))")
if args.first == "control" {
    let r = run("/bin/launchctl", Array(args.dropFirst()))
    report("launchctl \(args.dropFirst().joined(separator: " "))", r.status == 0,
           "exit \(r.status): \(r.output.trimmingCharacters(in: .whitespacesAndNewlines))")
} else if watchedLabel.isEmpty {
    lines.append("usage: SandboxProbe checks <label> [port]")
} else {
    checks()
}

let text = lines.joined(separator: "\n") + "\n"
print(text, terminator: "")
try? text.write(toFile: NSHomeDirectory() + "/report.txt", atomically: true, encoding: .utf8)
