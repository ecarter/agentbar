import Foundation
import Testing
@testable import AgentBarCore

func run(_ h: Int, _ m: Int, daysAgo: Int = 0, minutes: Double? = 14, exit: LastExit? = .code(0),
         result: String? = nil, warn: Bool = false) -> JobRun {
    let start = at(h, m, daysAgo: daysAgo)
    return JobRun(start: start, end: minutes.map { start.addingTimeInterval($0 * 60) }, exit: minutes == nil ? nil : exit,
                  result: result, warn: warn)
}

@Suite struct RunLogTests {
    let t0 = Date(timeIntervalSince1970: 1_800_000_000)

    @Test func resultFile() {
        #expect(RunResult.parse("6 frames · 2.1 GB\n") == RunResult(text: "6 frames · 2.1 GB", warn: false))
        #expect(RunResult.parse("0 kept\nwarn\nhttp://localhost:8081/x\n")
                == RunResult(text: "0 kept", warn: true, link: "http://localhost:8081/x"))
        #expect(RunResult.parse("\n  \n") == nil)
        #expect(RunResult.parse(String(repeating: "x", count: 500))?.text.count == 200)
    }

    @Test func pairsStartsWithEnds() {
        let runs = RunLog.pair([
            RunRecord(event: .start, at: t0, pid: 10),
            RunRecord(event: .end, at: t0 + 60, pid: 10, exit: 0, result: "ok run", level: "ok"),
            RunRecord(event: .start, at: t0 + 100, pid: 11),
            RunRecord(event: .end, at: t0 + 160, pid: 11, signal: 15),
        ])
        #expect(runs == [JobRun(start: t0, end: t0 + 60, exit: .code(0), result: "ok run"),
                         JobRun(start: t0 + 100, end: t0 + 160, exit: .signal(15))])
    }

    /// A start followed by another start lost its end: the wrapper was killed or the Mac went down.
    @Test func startWithoutEndIsCutOff() {
        let runs = RunLog.pair([
            RunRecord(event: .start, at: t0, pid: 10),
            RunRecord(event: .start, at: t0 + 100, pid: 11),
            RunRecord(event: .end, at: t0 + 50, pid: 99, exit: 0),
            RunRecord(event: .end, at: t0 + 160, pid: 11, exit: 2, level: "warn"),
            RunRecord(event: .start, at: t0 + 200, pid: 12),
        ])
        #expect(runs.map(\.exit) == [nil, .code(2), nil])
        #expect(runs.map { $0.level(running: false) } == [.bad, .bad, .bad])
        #expect(runs[2].level(running: true) == .idle)
    }

    @Test func barLevels() {
        #expect(run(1, 30).level(running: false) == .ok)
        #expect(run(1, 30, warn: true).level(running: false) == .warn)
        #expect(run(1, 30, exit: .signal(9)).level(running: false) == .bad)
    }

    @Test func appendReadAndTrim() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        try RunLog.append(RunRecord(event: .start, at: t0, pid: 1), label: "j", in: dir)
        try RunLog.append(RunRecord(event: .end, at: t0 + 5, pid: 1, exit: 3), label: "j", in: dir)
        #expect(RunLog.read(label: "j", in: dir) == [JobRun(start: t0, end: t0 + 5, exit: .code(3))])
        #expect(RunLog.read(label: "none", in: dir).isEmpty)

        for i in 0..<1000 {
            try RunLog.append(RunRecord(event: .start, at: t0 + Double(i), pid: Int32(i), result: String(repeating: "r", count: 60)),
                              label: "big", in: dir)
        }
        let size = try #require(FileManager.default.attributesOfItem(atPath: RunLog.url("big", in: dir).path)[.size] as? Int)
        #expect(size <= RunLog.trimBytes + 200)
        #expect(RunLog.read(label: "big", in: dir).last?.start == t0 + 999)
    }

    @Test func skipsABadLine() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        try RunLog.append(RunRecord(event: .start, at: t0, pid: 1), label: "j", in: dir)
        let h = try FileHandle(forWritingTo: RunLog.url("j", in: dir))
        try h.seekToEnd()
        try h.write(contentsOf: Data("{half a line\n".utf8))
        try h.close()
        try RunLog.append(RunRecord(event: .end, at: t0 + 5, pid: 1, exit: 0), label: "j", in: dir)
        #expect(RunLog.read(label: "j", in: dir).map(\.exit) == [.code(0)])
    }
}
