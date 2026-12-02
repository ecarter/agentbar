import Foundation
import Testing
@testable import AgentBarCore

@Suite struct WrappedJobRuleTests {
    let daily4 = [CalendarSlot(minute: 0, hour: 4)]

    func evaluate(_ runs: [JobRun], lastExit: LastExit = .never, running: Bool = false, now: Date = at(16, 21)) -> AgentStatus {
        Rules.evaluate(nightly, info: info(state: running ? "running" : "not running", lastExit: lastExit, calendar: daily4),
                       restarts: (0, 0), probe: probe(now: now, runs: runs))
    }

    @Test func resultLineIsTheDetail() {
        let s = evaluate([run(4, 0, result: "scene-12 · checks 9/9")])
        #expect(s.level == .ok && s.detail == "scene-12 · checks 9/9")
        #expect(s.meta == "04:14")
        #expect(s.runs.count == 1)
    }

    @Test func plainExitZero() {
        #expect(evaluate([run(4, 0)]).detail == "last run exited 0")
    }

    @Test func warnResultIsAmber() {
        #expect(evaluate([run(4, 0, result: "0 kept", warn: true)]).level == .warn)
    }

    /// The 2026-10-30 case: a restart reloads the agent and launchd forgets the failed night.
    @Test func failureSurvivesARestart() {
        let s = evaluate([run(4, 0, exit: .code(1))], lastExit: .never)
        #expect(s.level == .bad && s.detail == "last run exit 1")
    }

    @Test func failureKeepsItsResult() {
        #expect(evaluate([run(4, 0, exit: .code(142), result: "8 breeders timed out")]).detail
                == "last run exit 142 · 8 breeders timed out")
    }

    @Test func cutOffIsRed() {
        let s = evaluate([run(4, 0, minutes: nil)])
        #expect(s.level == .bad && s.detail == "last run cut off · no exit recorded")
        #expect(s.meta == "04:00")
    }

    @Test func overdueStillCounts() {
        let s = evaluate([run(4, 0, daysAgo: 1)])
        #expect(s.level == .bad && s.detail.hasPrefix("due 04:00 · no run yet"))
    }

    /// 2026-11-17: macOS killed the 04:00 launch (a reinstalled wrapper), so the wrapper logged nothing
    /// and the row read "no run yet" as if the job had simply not fired.
    func killed(now: Date) -> AgentStatus {
        var i = info(state: "not running", lastExit: .never, calendar: daily4)
        i.lastExitReason = "OS_REASON_CODESIGNING"
        return Rules.evaluate(nightly, info: i, restarts: (0, 0),
                              probe: probe(now: now, runs: [run(4, 0, daysAgo: 1)]))
    }

    @Test func killedAtLaunchSaysSo() {
        let s = killed(now: at(10, 54))
        #expect(s.level == .bad && s.detail == "due 04:00 · killed by macOS at launch")
    }

    @Test func killedAtLaunchIsRedInsideTheGrace() {
        let s = killed(now: at(4, 1))
        #expect(s.level == .bad && s.detail == "due 04:00 · killed by macOS at launch")
    }

    /// 2026-11-16: the Cronometer check moved from 19:30 to 23:00 the next afternoon and read
    /// "due Sun · no run yet · 15h late" for a 23:00 fire that had never been scheduled.
    func moved(plistWritten: Date) -> AgentStatus {
        var i = info(state: "not running", lastExit: .never, calendar: daily4)
        i.plistPath = "/agents/nightly.plist"
        return Rules.evaluate(nightly, info: i, restarts: (0, 0),
                              probe: probe(modified: ["/agents/nightly.plist": plistWritten],
                                           runs: [run(4, 0, daysAgo: 1, result: "nothing logged")]))
    }

    @Test func scheduleMovedAfterItsLastFireShowsTheLastRun() {
        let s = moved(plistWritten: at(10, 0))
        #expect(s.level == .ok && s.detail == "nothing logged")
    }

    @Test func plistWrittenBeforeTheMissedFireIsStillLate() {
        let s = moved(plistWritten: at(3, 0))
        #expect(s.level == .bad && s.detail.hasPrefix("due 04:00 · no run yet"))
    }

    @Test func longRunIsAmber() {
        let week = (1...5).map { run(4, 0, daysAgo: $0, minutes: 20) }
        let normal = evaluate(week + [run(4, 0, minutes: nil)], running: true, now: at(4, 30))
        #expect(normal.level == .ok && normal.detail == "running now")
        let stuck = evaluate(week + [run(4, 0, minutes: nil)], running: true, now: at(6, 0))
        #expect(stuck.level == .warn && stuck.detail == "running 2h · usually 20m")
    }

    @Test func usualNeedsThreeRuns() {
        #expect(Rules.usualDuration([run(4, 0), run(4, 0)]) == nil)
        #expect(Rules.usualDuration([run(4, 0, minutes: 10), run(4, 0, minutes: 30), run(4, 0, minutes: 20)]) == 1200)
    }
}
