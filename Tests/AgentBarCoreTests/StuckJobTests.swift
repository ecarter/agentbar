import Foundation
import Testing
@testable import AgentBarCore

/// 2026-11-18: four jobs whose program had been replaced stayed at "spawn failed", exit 78, through
/// every later fire, and the menu said "no run yet". Only bootout + bootstrap cleared it.
@Suite struct StuckJobTests {
    func stuckInfo(running: Bool = false, calendar: [CalendarSlot] = [CalendarSlot(minute: 0, hour: 4)]) -> ServiceInfo {
        var i = info(state: running ? "running" : "not running", runs: 5, lastExit: .code(78), calendar: calendar)
        i.jobState = "spawn failed"
        return i
    }

    @Test func parsesTheStuckState() throws {
        let i = try #require(LaunchctlParser.parse(fixture("print-com.example.photo-backup-stuck")))
        #expect(i.jobState == "spawn failed")
        #expect(i.lastExit == .code(78))
        #expect(i.stuck)
        #expect(!i.killedAtLaunch)
    }

    /// A kill at launch also leaves "spawn failed", and so does nothing else: it clears on its own.
    @Test func aKillAtLaunchIsNotStuck() throws {
        let killed = try #require(LaunchctlParser.parse(fixture("print-com.example.photo-backup-killed")))
        #expect(killed.jobState == "spawn failed" && !killed.stuck)
        // "needs LWCR update" shows on healthy jobs too, so it is not a sign.
        let fine = try #require(LaunchctlParser.parse(fixture("print-com.example.nightly-render")))
        #expect(!fine.stuck)
    }

    @Test func exitCodesWithNames() {
        #expect(LaunchctlParser.parse("x = {\n\tlast exit code = 78: EX_CONFIG\n}")?.lastExit == .code(78))
        #expect(LaunchctlParser.parse("x = {\n\tlast exit code = 1\n}")?.lastExit == .code(1))
        #expect(LaunchctlParser.parse("x = {\n\tlast exit code = (never exited)\n}")?.lastExit == LastExit.never)
    }

    @Test func menuSaysWhatIsWrong() {
        for entry in [nightly, mediaServer] {
            let s = Rules.evaluate(entry, info: stuckInfo(), restarts: (0, 0), probe: probe(now: at(10, 0)))
            #expect(s.level == .bad)
            #expect(s.detail.contains("spawn failed") && s.detail.contains("reloaded"), "\(entry.label): \(s.detail)")
        }
        let running = Rules.evaluate(nightly, info: stuckInfo(running: true), restarts: (0, 0), probe: probe(now: at(10, 0)))
        #expect(!running.detail.contains("spawn failed"))
    }

    @Test func offersReloadInsteadOfRun() {
        let s = Rules.evaluate(nightly, info: stuckInfo(), restarts: (0, 0), probe: probe(now: at(10, 0)))
        #expect(Control.available(for: s) == [.reload, .disable])
        let viewOnly = AgentEntry(label: "shared", name: "Shared", kind: .job, viewOnly: true)
        #expect(Control.available(for: Rules.evaluate(viewOnly, info: stuckInfo(), restarts: (0, 0), probe: probe())).isEmpty)
    }

    @Test func reloadIsBootoutThenBootstrap() {
        let t = "gui/502/com.x.agent"
        #expect(Control.commands(.reload, label: "com.x.agent", plist: "/p", uid: 502) == [["bootout", t], ["bootstrap", "gui/502", "/p"]])
        let s = Rules.evaluate(nightly, info: stuckInfo(), restarts: (0, 0), probe: probe(now: at(10, 0)))
        let fake = FakeLaunchctl()
        #expect(Control.perform(.reload, on: s, launchctl: fake).ok)
        #expect(fake.calls.map(\.first) == ["bootout", "bootstrap"])
    }

    /// Bootstrapping a job that is still loaded fails anyway; stop rather than report half a reload.
    @Test func failedBootoutStops() {
        let s = Rules.evaluate(nightly, info: stuckInfo(), restarts: (0, 0), probe: probe(now: at(10, 0)))
        let fake = FakeLaunchctl()
        fake.failing = ["bootout"]
        let r = Control.perform(.reload, on: s, launchctl: fake)
        #expect(!r.ok && r.message.contains("bootout"))
        #expect(fake.calls.count == 1)
    }

    @Test func notOfferedWhenHealthy() {
        let s = Rules.evaluate(nightly, info: info(state: "not running", calendar: []), restarts: (0, 0), probe: probe())
        #expect(!Control.available(for: s).contains(.reload))
        #expect(!Control.perform(.reload, on: s, launchctl: FakeLaunchctl()).ok)
    }

    /// Running a stuck job again fails the same way, so the relaunch leaves it for Reload.
    @Test func relaunchSkipsAStuckJob() {
        var i = stuckInfo()
        i.lastExitReason = "OS_REASON_CODESIGNING"
        let now = at(4, 1)
        let s = Rules.evaluate(nightly, info: i, restarts: (0, 0), probe: probe(now: now, runs: [run(4, 0, daysAgo: 1)]))
        var r = Relaunch()
        #expect(r.pick([s], now: now).isEmpty)
        i.jobState = "exited"
        i.lastExit = .never
        let killed = Rules.evaluate(nightly, info: i, restarts: (0, 0), probe: probe(now: now, runs: [run(4, 0, daysAgo: 1)]))
        #expect(r.pick([killed], now: now).count == 1)
    }
}
