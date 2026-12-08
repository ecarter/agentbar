import Foundation
import Testing
@testable import AgentBarCore

/// A job paused on purpose reports "paused: <reason>" and exits 0. Two such pauses kept the menu
/// bar amber for weeks in late 2026, where a real problem couldn't stand out; now they read grey.
@Suite struct PausedTests {
    let daily6 = [CalendarSlot(minute: 0, hour: 6)]

    func evaluate(_ runs: [JobRun], now: Date = at(10, 0)) -> AgentStatus {
        Rules.evaluate(nightly, info: info(state: "not running", lastExit: .never, calendar: daily6),
                       restarts: (0, 0), probe: probe(now: now, runs: runs))
    }

    @Test func onlyThePrefixCounts() {
        #expect(run(6, 0, result: "paused: catching up on reviews").paused)
        #expect(run(6, 0, result: "paused:").paused)
        #expect(!run(6, 0, result: "Paused: by hand").paused)
        #expect(!run(6, 0, result: "not paused: 4 renders").paused)
        #expect(!run(6, 0).paused)
    }

    @Test func pausedRunsAreGreyEvenWhenTheyWarn() {
        #expect(run(6, 0, result: "paused: x", warn: true).level(running: false) == .idle)
        #expect(run(6, 0, result: "paused: x").level(running: false) == .idle)
        #expect(run(6, 0, result: "0 frames", warn: true).level(running: false) == .warn)
        // A failed run is still a failure, whatever it says.
        #expect(run(6, 0, exit: .code(1), result: "paused: x").level(running: false) == .bad)
    }

    @Test func aPausedJobIsGreyAndSaysWhy() {
        let s = evaluate([run(6, 0, result: "paused: catching up on reviews", warn: true)])
        #expect(s.level == .idle)
        #expect(s.paused)
        #expect(s.detail == "paused: catching up on reviews")
        let snap = Snapshot(statuses: [s], at: at(10, 0))
        #expect(snap.level < .warn)
        #expect(snap.attention.isEmpty)
        #expect(snap.jobs.map(\.entry.label) == ["nightly"])
    }

    /// A pause still has to run: a paused job that misses its fire is overdue like any other.
    @Test func aMissedFireIsStillRed() {
        let s = evaluate([run(6, 0, daysAgo: 1, result: "paused: x")], now: at(16, 0))
        #expect(s.level == .bad)
        #expect(!s.paused)
    }

    @Test func theNextRealResultClearsIt() {
        let s = evaluate([run(6, 0, daysAgo: 1, result: "paused: x"), run(6, 0, result: "4 renders")])
        #expect(s.level == .ok && !s.paused)
    }

    @Test func headerCountsPausedApart() {
        let paused = evaluate([run(6, 0, result: "paused: x")])
        let waiting = AgentStatus(entry: AgentEntry(label: "w", name: "w", kind: .service), level: .idle,
                                  detail: "", meta: "", info: nil, setup: [])
        let ok = AgentStatus(entry: AgentEntry(label: "o", name: "o", kind: .service), level: .ok,
                             detail: "", meta: "", info: nil, setup: [])
        #expect(Snapshot(statuses: [ok, paused], at: Date()).summary == "all good · 1 paused")
        #expect(Snapshot(statuses: [ok, waiting, paused, paused], at: Date()).summary == "all good · 1 waiting · 2 paused")
        let bad = AgentStatus(entry: AgentEntry(label: "b", name: "b", kind: .service), level: .bad,
                              detail: "", meta: "", info: nil, setup: [])
        #expect(Snapshot(statuses: [bad, paused], at: Date()).summary == "1 failing")
    }
}
