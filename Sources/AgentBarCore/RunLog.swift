@_exported import AgentBarRunLog
import Foundation

/// A start paired with its end.
public struct JobRun: Equatable, Sendable {
    public var start: Date
    /// Nil while the job runs, or when the wrapper died before writing the end (killed, or the Mac lost power).
    public var end: Date?
    public var exit: LastExit?
    public var result: String?
    public var warn: Bool
    public var link: String?

    public init(start: Date, end: Date? = nil, exit: LastExit? = nil, result: String? = nil, warn: Bool = false,
                link: String? = nil) {
        self.start = start
        self.end = end
        self.exit = exit
        self.result = result
        self.warn = warn
        self.link = link
    }

    /// A job that is switched off on purpose says so with a result line that starts "paused:".
    public var paused: Bool { result?.hasPrefix("paused:") ?? false }

    /// How the run reads as a bar: a run with no end is bad unless it is the one running now.
    /// A paused run is grey, even when it also warns: a pause left on for weeks shouldn't keep the
    /// menu bar amber and bury a real problem.
    public func level(running: Bool) -> Level {
        guard let exit else { return running ? .idle : .bad }
        if exit != .code(0) { return .bad }
        if paused { return .idle }
        return warn ? .warn : .ok
    }

    public var duration: TimeInterval? { end.map { $0.timeIntervalSince(start) } }
}

extension RunLog {
    /// The job's runs, oldest first; empty when the job has never run under the wrapper.
    public static func read(label: String, in dir: URL = directory) -> [JobRun] {
        guard let data = try? Data(contentsOf: url(label, in: dir)) else { return [] }
        let records = data.split(separator: 0x0A).compactMap { try? decoder.decode(RunRecord.self, from: Data($0)) }
        return pair(records)
    }

    /// Pairs each end with the open start of the same pid. A start that meets another start first
    /// never got its end.
    public static func pair(_ records: [RunRecord]) -> [JobRun] {
        var runs: [JobRun] = []
        var open: (pid: Int32, run: JobRun)?
        for r in records {
            switch r.event {
            case .start:
                if let o = open { runs.append(o.run) }
                open = (r.pid, JobRun(start: r.at))
            case .end:
                guard var o = open, o.pid == r.pid else { continue }
                o.run.end = r.at
                o.run.exit = r.signal.map(LastExit.signal) ?? r.exit.map(LastExit.code) ?? .never
                o.run.result = r.result
                o.run.warn = r.level == "warn"
                o.run.link = r.link
                runs.append(o.run)
                open = nil
            }
        }
        if let o = open { runs.append(o.run) }
        return runs
    }
}
