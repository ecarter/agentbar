// The writing half of the run log, kept apart so agentbar-run links only this. macOS kills the
// next launch of every LaunchAgent whose program file is replaced, so the wrapper binary should
// change only when this code or the wrapper itself does, not with every change to the menu bar app.
import Foundation

/// One line of a job's run log, written by `agentbar-run`: a start, then an end once the job exits.
public struct RunRecord: Codable, Equatable, Sendable {
    public enum Event: String, Codable, Sendable {
        case start, end
    }

    public var event: Event
    public var at: Date
    /// The wrapper's pid, which pairs an end with its start.
    public var pid: Int32
    public var exit: Int?
    public var signal: Int?
    /// The job's own summary, from the file at `$AGENTBAR_RESULT`.
    public var result: String?
    /// "warn" when the job ran but wants a look.
    public var level: String?
    public var link: String?

    public init(event: Event, at: Date, pid: Int32, exit: Int? = nil, signal: Int? = nil, result: String? = nil,
                level: String? = nil, link: String? = nil) {
        self.event = event
        self.at = at
        self.pid = pid
        self.exit = exit
        self.signal = signal
        self.result = result
        self.level = level
        self.link = link
    }
}

/// What a job wrote to `$AGENTBAR_RESULT`: a summary line, then optional lines of `ok` or `warn` and a link.
public struct RunResult: Equatable, Sendable {
    public var text: String
    public var warn: Bool
    public var link: String?

    package init(text: String, warn: Bool = false, link: String? = nil) {
        self.text = text
        self.warn = warn
        self.link = link
    }

    public static func parse(_ s: String) -> RunResult? {
        let lines = s.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        guard let text = lines.first else { return nil }
        let rest = lines.dropFirst()
        return RunResult(text: String(text.prefix(200)),
                         warn: rest.contains { $0.lowercased() == "warn" },
                         link: rest.first { $0.hasPrefix("http://") || $0.hasPrefix("https://") })
    }
}

public enum RunLog {
    /// `~/.local/state/agentbar`, or `$AGENTBAR_STATE` when set (the tests use it).
    public static var directory: URL {
        if let dir = ProcessInfo.processInfo.environment["AGENTBAR_STATE"], !dir.isEmpty {
            return URL(fileURLWithPath: dir)
        }
        return URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent(".local/state/agentbar")
    }

    /// Past this size a log is cut back to its newest lines.
    package static let trimBytes = 64 * 1024
    package static let keepLines = 200

    public static func url(_ label: String, in dir: URL = directory) -> URL {
        dir.appendingPathComponent("\(label).jsonl")
    }

    package static let encoder: JSONEncoder = {
        let e = JSONEncoder()
        e.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        e.dateEncodingStrategy = .iso8601
        return e
    }()

    package static let decoder: JSONDecoder = {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }()

    /// Appends one line. Each line is a single small write to a file opened for appending.
    public static func append(_ r: RunRecord, label: String, in dir: URL = directory) throws {
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = url(label, in: dir)
        try trimIfLarge(url)
        var line = try encoder.encode(r)
        line.append(0x0A)
        if !FileManager.default.fileExists(atPath: url.path) {
            FileManager.default.createFile(atPath: url.path, contents: nil)
        }
        let h = try FileHandle(forWritingTo: url)
        defer { try? h.close() }
        try h.seekToEnd()
        try h.write(contentsOf: line)
    }

    package static func trimIfLarge(_ url: URL) throws {
        guard let size = (try? FileManager.default.attributesOfItem(atPath: url.path))?[.size] as? Int,
              size > trimBytes else { return }
        let lines = String(decoding: try Data(contentsOf: url), as: UTF8.self).split(separator: "\n")
        try (lines.suffix(keepLines).joined(separator: "\n") + "\n").write(to: url, atomically: true, encoding: .utf8)
    }
}
