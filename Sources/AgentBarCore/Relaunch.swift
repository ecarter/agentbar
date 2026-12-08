import Foundation

/// After `agentbar-run` is replaced, macOS kills the next launch of a job that runs it
/// (OS_REASON_CODESIGNING), and the launch after that usually works. Not always: a job can stay
/// stuck ("spawn failed", exit 78) until it is reloaded, and running it again can't help. A stuck
/// job offers Reload in place of Run now, so the check below leaves it alone. The kill lands before the job starts,
/// so launching it again at once is the same scheduled run, a poll late. Only a fire from the last
/// `window` counts: a kill found later stays red rather than running a nightly at midday.
public struct Relaunch: Sendable {
    public static let window: TimeInterval = 15 * 60
    private var tried: Set<String> = []

    public init() {}

    /// The jobs to run now, each fire at most once.
    public mutating func pick(_ statuses: [AgentStatus], now: Date) -> [AgentStatus] {
        statuses.filter { s in
            guard s.entry.kind == .job, Control.available(for: s).contains(.runNow),
                  let info = s.info, info.killedAtLaunch, !info.running,
                  let fire = Schedule.lastFire(info.calendar, before: now),
                  now.timeIntervalSince(fire) <= Self.window,
                  s.lastRun.map({ $0 < fire }) ?? true
            else { return false }
            return tried.insert("\(s.entry.label)@\(fire.timeIntervalSince1970)").inserted
        }
    }
}
