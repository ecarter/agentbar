import Foundation
import Testing
@testable import AgentBarCore

/// 2026-11-17: reinstalling the wrapper made macOS kill the next launch of each wrapped job; the
/// launch after that worked, so a job killed at its fire can be run again at once.
@Suite struct RelaunchTests {
    let daily4 = [CalendarSlot(minute: 0, hour: 4)]

    func status(killed: Bool = true, running: Bool = false, entry: AgentEntry = nightly,
                runs: [JobRun] = [run(4, 0, daysAgo: 1)], now: Date) -> AgentStatus {
        var i = info(state: running ? "running" : "not running", lastExit: .never, calendar: daily4)
        i.lastExitReason = killed ? "OS_REASON_CODESIGNING" : nil
        return Rules.evaluate(entry, info: i, restarts: (0, 0), probe: probe(now: now, runs: runs))
    }

    @Test func killedAtItsFireIsRunAgainOnce() {
        var r = Relaunch()
        let now = at(4, 1)
        #expect(r.pick([status(now: now)], now: now).map(\.entry.label) == ["nightly"])
        #expect(r.pick([status(now: at(4, 2))], now: at(4, 2)).isEmpty)
    }

    @Test func theNextFireGetsItsOwnTry() {
        var r = Relaunch()
        let yesterday = at(4, 1, daysAgo: 1)
        #expect(r.pick([status(runs: [run(4, 0, daysAgo: 3)], now: yesterday)], now: yesterday).count == 1)
        #expect(r.pick([status(runs: [run(4, 0, daysAgo: 2)], now: at(4, 1))], now: at(4, 1)).count == 1)
    }

    /// This morning's case: the kill was found at 10:54, far too late to run a nightly.
    @Test func anOldKillIsLeftAlone() {
        var r = Relaunch()
        #expect(r.pick([status(now: at(4, 16))], now: at(4, 16)).isEmpty)
        #expect(r.pick([status(now: at(10, 54))], now: at(10, 54)).isEmpty)
    }

    @Test func onlyKilledStoppedJobs() {
        var r = Relaunch()
        let now = at(4, 1)
        #expect(r.pick([status(killed: false, now: now)], now: now).isEmpty)
        #expect(r.pick([status(running: true, now: now)], now: now).isEmpty)
        #expect(r.pick([status(runs: [run(4, 0)], now: now)], now: now).isEmpty)
        let viewOnly = AgentEntry(label: "shared", name: "Shared job", kind: .job, viewOnly: true)
        #expect(r.pick([status(entry: viewOnly, now: now)], now: now).isEmpty)
    }
}
