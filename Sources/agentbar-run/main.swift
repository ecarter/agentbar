import AgentBarRunLog
import Darwin
import Foundation

// agentbar-run <label> -- <command> [args...]
//
// Goes in front of a scheduled job's ProgramArguments. Records the start and the end of each run in
// ~/.local/state/agentbar/<label>.jsonl, which launchd forgets on every reload, and then exits the way
// the job did, so launchd sees the same result. A run whose end never lands was killed. The job can
// leave a summary in the file named by $AGENTBAR_RESULT: one line, then optional `warn` and a link.
// A failure to write the log never stops the job.

var args = Array(CommandLine.arguments.dropFirst())
guard args.count >= 2 else {
    FileHandle.standardError.write(Data("usage: agentbar-run <label> -- <command> [args...]\n".utf8))
    exit(64)
}
let label = args.removeFirst()
if args.first == "--" { args.removeFirst() }
guard !args.isEmpty else {
    FileHandle.standardError.write(Data("agentbar-run: no command\n".utf8))
    exit(64)
}

let me = getpid()
let resultPath = RunLog.directory.appendingPathComponent("\(label).result").path

func note(_ r: RunRecord) {
    do {
        try RunLog.append(r, label: label)
    } catch {
        FileHandle.standardError.write(Data("agentbar-run: could not write the run log: \(error.localizedDescription)\n".utf8))
    }
}

try? FileManager.default.createDirectory(at: RunLog.directory, withIntermediateDirectories: true)
try? FileManager.default.removeItem(atPath: resultPath)
note(RunRecord(event: .start, at: Date(), pid: me))

// launchd stops a job with SIGTERM to this process. Pass that and its kin on to the job, which
// gets them at their defaults however this process handles them.
let forwarded = [SIGTERM, SIGINT, SIGHUP, SIGQUIT]
nonisolated(unsafe) var child: pid_t = 0

/// Top-level closures belong to the main actor; the signal handlers run on a dispatch queue.
nonisolated func forwarder(_ s: Int32) -> @Sendable () -> Void {
    { if child > 0 { kill(child, s) } }
}

for s in forwarded { signal(s, SIG_IGN) }
let sources = forwarded.map { s in
    let src = DispatchSource.makeSignalSource(signal: s, queue: .global())
    src.setEventHandler(handler: forwarder(s))
    src.resume()
    return src
}

var attr = posix_spawnattr_t(nil as OpaquePointer?)
posix_spawnattr_init(&attr)
var defaults = sigset_t()
sigemptyset(&defaults)
for s in forwarded { sigaddset(&defaults, s) }
var noMask = sigset_t()
sigemptyset(&noMask)
posix_spawnattr_setsigdefault(&attr, &defaults)
posix_spawnattr_setsigmask(&attr, &noMask)
posix_spawnattr_setflags(&attr, Int16(POSIX_SPAWN_SETSIGDEF | POSIX_SPAWN_SETSIGMASK))

var env = ProcessInfo.processInfo.environment
env["AGENTBAR_RESULT"] = resultPath
env["AGENTBAR_LABEL"] = label
let cArgs = args.map { strdup($0) } + [nil]
let cEnv = env.map { strdup("\($0.key)=\($0.value)") } + [nil]
let spawned = posix_spawnp(&child, args[0], nil, &attr, cArgs, cEnv)
posix_spawnattr_destroy(&attr)

guard spawned == 0 else {
    let why = String(cString: strerror(spawned))
    FileHandle.standardError.write(Data("agentbar-run: could not start \(args[0]): \(why)\n".utf8))
    note(RunRecord(event: .end, at: Date(), pid: me, exit: 127, result: "could not start \(args[0]): \(why)"))
    exit(127)
}

var status: Int32 = 0
while waitpid(child, &status, 0) == -1 && errno == EINTR {}
child = 0
for src in sources { src.cancel() }

// The wait status, decoded as the WIFEXITED / WTERMSIG macros do.
let sig = status & 0x7F
let code = (status >> 8) & 0xFF
let result = (try? String(contentsOfFile: resultPath, encoding: .utf8)).flatMap(RunResult.parse)
try? FileManager.default.removeItem(atPath: resultPath)
note(RunRecord(event: .end, at: Date(), pid: me, exit: sig == 0 ? Int(code) : nil, signal: sig == 0 ? nil : Int(sig),
               result: result?.text, level: result.map { $0.warn ? "warn" : "ok" }, link: result?.link))

guard sig != 0 else { exit(code) }
// Die of the same signal, so launchd records it as the job's.
signal(sig, SIG_DFL)
var unblock = sigset_t()
sigemptyset(&unblock)
sigaddset(&unblock, sig)
sigprocmask(SIG_UNBLOCK, &unblock, nil)
kill(me, sig)
exit(128 + sig)
