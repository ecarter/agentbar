import Foundation
import Testing
@testable import AgentBarCore

func fixture(_ name: String) throws -> String {
    let url = try #require(Bundle.module.url(forResource: name, withExtension: "txt", subdirectory: "Fixtures"))
    return try String(contentsOf: url, encoding: .utf8)
}

func at(_ h: Int, _ m: Int, daysAgo: Int = 0) -> Date {
    let cal = Calendar.current
    let day = cal.date(byAdding: .day, value: -daysAgo, to: cal.startOfDay(for: Date()))!
    return cal.date(bySettingHour: h, minute: m, second: 0, of: day)!
}

func probe(now: Date = at(16, 21), missing: Set<String> = [], modified: [String: Date] = [:],
           openPorts: Set<Int> = [], elapsed: TimeInterval? = 3600, runs: [JobRun] = []) -> Probe {
    Probe(now: { now }, fileExists: { !missing.contains($0) }, modified: { modified[$0] },
          portOpen: { openPorts.contains($0) }, elapsed: { _ in elapsed }, runs: { _ in runs })
}

func info(state: String = "running", runs: Int = 1, lastExit: LastExit = .code(0), program: String = "/bin/bash",
          arguments: [String] = [], stdout: String? = "/logs/out.log", calendar: [CalendarSlot] = []) -> ServiceInfo {
    ServiceInfo(state: state, pid: state == "running" ? 42 : nil, runs: runs, lastExit: lastExit, plistPath: nil,
                program: program, arguments: arguments, stdoutPath: stdout, stderrPath: stdout, calendar: calendar)
}

let review = AgentEntry(label: "render-review", name: "Render review", kind: .service, port: 8080)
let nightly = AgentEntry(label: "nightly", name: "Nightly render", kind: .job)
let mediaServer = AgentEntry(label: "media-server", name: "Media server", kind: .service,
                             waitsFor: "/Volumes/Media/Library", waitLabel: "Media drive")

@Suite struct ParserTests {
    @Test func runningService() throws {
        let i = try #require(LaunchctlParser.parse(fixture("print-com.example.nightly-render-review")))
        #expect(i.running)
        #expect(i.pid == 20797)
        #expect(i.runs == 2)
        #expect(i.lastExit == .code(0))
        #expect(i.arguments.count == 2)
        #expect(i.stdoutPath?.hasSuffix("nightly-render/review.log") == true)
        #expect(i.calendar.isEmpty)
    }

    @Test func scheduledJob() throws {
        let i = try #require(LaunchctlParser.parse(fixture("print-com.example.nightly-render")))
        #expect(!i.running)
        #expect(i.lastExit == .never)
        #expect(i.calendar == [CalendarSlot(minute: 30, hour: 1)])
    }

    @Test func weeklyJob() throws {
        let i = try #require(LaunchctlParser.parse(fixture("print-local.reports.weekly-summary")))
        #expect(i.calendar == [CalendarSlot(minute: 30, hour: 10, weekday: 1)])
    }

    @Test func killedBySignal() throws {
        let i = try #require(LaunchctlParser.parse(fixture("print-com.example.photo-backup-review")))
        #expect(i.lastExit == .signal(15))
        #expect(i.runs == 21)
    }

    /// 2026-11-17: the wrapper was reinstalled the afternoon before and macOS killed its next launch.
    @Test func killedAtLaunch() throws {
        let i = try #require(LaunchctlParser.parse(fixture("print-com.example.photo-backup-killed")))
        #expect(i.lastExitReason == "OS_REASON_CODESIGNING" && i.killedAtLaunch)
        #expect(i.lastExit == .never)
        #expect(i.calendar == [CalendarSlot(minute: 0, hour: 4)])
    }

    @Test func normalExitHasNoReason() throws {
        let i = try #require(LaunchctlParser.parse(fixture("print-com.example.nightly-render")))
        #expect(i.lastExitReason == nil && !i.killedAtLaunch)
    }

    @Test func notLoaded() throws {
        #expect(LaunchctlParser.parse(try fixture("print-missing")) == nil)
    }
}

@Suite struct ServiceRuleTests {
    @Test func notLoadedIsRed() {
        let s = Rules.evaluate(review, info: nil, restarts: (0, 0), probe: probe())
        #expect(s.level == .bad)
    }

    @Test func runningWithPortUp() {
        let s = Rules.evaluate(review, info: info(), restarts: (0, 0), probe: probe(openPorts: [8080]))
        #expect(s.level == .ok)
        #expect(s.detail == "running · :8080")
        #expect(s.meta == "1h")
    }

    @Test func portDownIsRed() {
        let s = Rules.evaluate(review, info: info(), restarts: (0, 0), probe: probe())
        #expect(s.level == .bad)
    }

    @Test func crashLoopIsRedEvenWithAPid() {
        var h = RunHistory()
        _ = h.record(label: "x", runs: 5, at: at(16, 0))
        let r = h.record(label: "x", runs: 9, at: at(16, 2))
        #expect(r.restarts == 4)
        let s = Rules.evaluate(review, info: info(runs: 9, lastExit: .code(1)), restarts: r, probe: probe(openPorts: [8080]))
        #expect(s.level == .bad)
        #expect(s.detail.hasPrefix("restarted 4×"))
    }

    @Test func oldRestartsAgeOut() {
        var h = RunHistory()
        _ = h.record(label: "x", runs: 5, at: at(15, 0))
        #expect(h.record(label: "x", runs: 9, at: at(16, 0)).restarts == 0)
    }

    @Test func reloadResetsHistory() {
        var h = RunHistory()
        _ = h.record(label: "x", runs: 21, at: at(16, 0))
        #expect(h.record(label: "x", runs: 1, at: at(16, 1)).restarts == 0)
    }

    @Test func stoppedKeepAliveIsRed() {
        let s = Rules.evaluate(review, info: info(state: "not running", lastExit: .code(1)), restarts: (0, 0), probe: probe())
        #expect(s.level == .bad)
        #expect(s.detail == "stopped · exit 1")
    }

    @Test func waitingForDriveIsGrey() {
        let s = Rules.evaluate(mediaServer, info: info(state: "not running"), restarts: (0, 0),
                               probe: probe(missing: ["/Volumes/Media/Library"]))
        #expect(s.level == .idle)
        #expect(s.detail == "waiting for Media drive")
    }
}

@Suite struct JobRuleTests {
    let daily4 = [CalendarSlot(minute: 0, hour: 4)]

    @Test func ranTodayIsGreen() {
        let s = Rules.evaluate(nightly, info: info(state: "not running", calendar: daily4), restarts: (0, 0),
                               probe: probe(modified: ["/logs/out.log": at(4, 21)]))
        #expect(s.level == .ok)
        #expect(s.meta == "04:21")
    }

    @Test func overdueIsRed() {
        let s = Rules.evaluate(nightly, info: info(state: "not running", calendar: daily4), restarts: (0, 0),
                               probe: probe(modified: ["/logs/out.log": at(4, 21, daysAgo: 1)]))
        #expect(s.level == .bad)
        #expect(s.detail == "due 04:00 · no run yet · 12h late")
    }

    @Test func installedAfterItsLastFireIsNotLate() {
        var i = info(state: "not running", lastExit: .never, calendar: daily4)
        i.plistPath = "/agents/nightly.plist"
        let s = Rules.evaluate(nightly, info: i, restarts: (0, 0),
                               probe: probe(modified: ["/agents/nightly.plist": at(15, 11)]))
        #expect(s.level == .ok)
        #expect(s.detail == "no runs yet")
    }

    @Test func installedBeforeItsLastFireWithNoRunIsRed() {
        var i = info(state: "not running", lastExit: .never, calendar: daily4)
        i.plistPath = "/agents/nightly.plist"
        let s = Rules.evaluate(nightly, info: i, restarts: (0, 0),
                               probe: probe(modified: ["/agents/nightly.plist": at(3, 0)]))
        #expect(s.level == .bad)
        #expect(s.detail == "due 04:00 · no run yet · 12h late")
    }

    @Test func insideGraceIsGrey() {
        let s = Rules.evaluate(nightly, info: info(state: "not running", calendar: daily4), restarts: (0, 0),
                               probe: probe(now: at(5, 0), modified: ["/logs/out.log": at(4, 21, daysAgo: 1)]))
        #expect(s.level == .idle)
    }

    @Test func runWithoutExitCodeIsGreyNotGreen() {
        // A job scheduled 01:30 ran until 02:10, then a restart dropped its exit code.
        let slot = [CalendarSlot(minute: 30, hour: 1)]
        let s = Rules.evaluate(nightly, info: info(state: "not running", lastExit: .never, calendar: slot),
                               restarts: (0, 0), probe: probe(modified: ["/logs/out.log": at(2, 10)]))
        #expect(s.level == .idle)
        #expect(s.detail == "result unknown since reload")
        #expect(s.meta == "02:10")
    }

    @Test func nonzeroExitIsRed() {
        let s = Rules.evaluate(nightly, info: info(state: "not running", lastExit: .code(2), calendar: daily4),
                               restarts: (0, 0), probe: probe(modified: ["/logs/out.log": at(4, 21)]))
        #expect(s.level == .bad)
        #expect(s.detail == "last run exit 2")
    }

    @Test func killedIsRed() {
        let s = Rules.evaluate(nightly, info: info(state: "not running", lastExit: .signal(15), calendar: daily4),
                               restarts: (0, 0), probe: probe(modified: ["/logs/out.log": at(4, 21)]))
        #expect(s.level == .bad)
    }

    @Test func sundayIsWeekdayZeroOrSeven() {
        let cal = Calendar.current
        let now = Date()
        for w in [0, 7] {
            let fire = Schedule.lastFire([CalendarSlot(minute: 0, hour: 0, weekday: w)], before: now)
            #expect(fire.map { cal.component(.weekday, from: $0) } == 1)
        }
    }
}

@Suite struct SetupCheckTests {
    @Test func missingScriptIsRed() {
        let i = info(arguments: ["/bin/bash", "/gone/nightly.sh"])
        let p = SetupChecks.check(i, probe: probe(missing: ["/gone/nightly.sh"]))
        #expect(p.map(\.level) == [.bad])
    }

    @Test func tmpLogsAndNvmPin() {
        let i = info(program: "/Users/x/.nvm/versions/node/v20.19.4/bin/node", stdout: "/tmp/x.log")
        let p = SetupChecks.check(i, probe: probe())
        #expect(p.map(\.text) == ["logs to /tmp, cleared on restart", "pins nvm node v20.19.4"])
    }

    @Test func documentsPathWarns() {
        let i = info(arguments: ["/bin/bash", "/Users/x/Documents/job.sh"])
        #expect(SetupChecks.check(i, probe: probe()).map(\.level) == [.warn])
    }

    @Test func cleanPlistHasNoProblems() throws {
        let i = try #require(LaunchctlParser.parse(fixture("print-com.example.nightly-render-review")))
        #expect(SetupChecks.check(i, probe: probe()).isEmpty)
    }
}

@Suite struct SnapshotTests {
    func status(_ level: Level, _ kind: AgentKind = .service, setup: [SetupProblem] = []) -> AgentStatus {
        AgentStatus(entry: AgentEntry(label: UUID().uuidString, name: "x", kind: kind), level: level,
                    detail: "", meta: "", info: nil, setup: setup)
    }

    @Test func summaries() {
        #expect(Snapshot(statuses: [status(.ok), status(.ok)], at: Date()).summary == "2 agents · all good")
        #expect(Snapshot(statuses: [status(.ok), status(.idle)], at: Date()).summary == "all good · 1 waiting")
        let mixed = Snapshot(statuses: [status(.bad), status(.ok, setup: [SetupProblem(level: .warn, text: "")])], at: Date())
        #expect(mixed.summary == "1 failing · 1 setup warning")
        #expect(mixed.level == .bad)
    }

    @Test func setupWarningRaisesGlyph() {
        let s = Snapshot(statuses: [status(.ok, setup: [SetupProblem(level: .warn, text: "")])], at: Date())
        #expect(s.level == .warn)
    }

    @Test func problemsLeaveTheirSections() {
        let s = Snapshot(statuses: [status(.bad, .job), status(.ok, .job), status(.warn), status(.ok)], at: Date())
        #expect(s.attention.count == 2)
        #expect(s.jobs.count == 1)
        #expect(s.services.count == 1)
    }

    @Test func elapsedParsing() {
        #expect(Probe.parseElapsed("05:07") == 307)
        #expect(Probe.parseElapsed("01:00:00") == 3600)
        #expect(Probe.parseElapsed("2-00:00:01") == 172801)
        #expect(Probe.parseElapsed("") == nil)
    }
}
