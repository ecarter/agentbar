import AgentBarCore
import Foundation

/// The design's five menu states as fixed snapshots, for `--render`.
enum Demo {
    static func status(_ level: Level, _ name: String, _ kind: AgentKind, _ detail: String, _ meta: String = "",
                       setup: [SetupProblem] = [], url: String? = nil, runs: [JobRun] = []) -> AgentStatus {
        let label = "com.example." + name.lowercased().replacingOccurrences(of: " ", with: "-")
        let info = ServiceInfo(state: kind == .service && level == .ok ? "running" : "not running",
                               plistPath: "/Users/demo/Library/LaunchAgents/\(label).plist",
                               stdoutPath: "/Users/demo/Library/Logs/\(label).log",
                               calendar: kind == .job ? [CalendarSlot(minute: 30, hour: 1)] : [])
        return AgentStatus(entry: AgentEntry(label: label, name: name, kind: kind, url: url), level: level,
                           detail: detail, meta: meta, info: info, setup: setup, runs: runs)
    }

    /// A week of 01:30 runs as in the design: one amber night, one failure.
    static var week: [JobRun] {
        let cal = Calendar.current
        let today = cal.startOfDay(for: Date())
        let outcomes: [(LastExit, Bool, String?)] = [
            (.code(0), false, "4 frames · 1.8 GB"), (.code(0), false, "5 frames · 2.0 GB"),
            (.code(0), true, "0 frames · upload failed"), (.code(0), false, "3 frames · 1.2 GB"),
            (.code(1), false, nil), (.code(0), false, "7 frames · 2.6 GB"), (.code(0), false, "6 frames · 2.1 GB"),
        ]
        return outcomes.enumerated().map { i, o in
            let start = cal.date(bySettingHour: 1, minute: 30, second: 0, of: cal.date(byAdding: .day, value: i - 6, to: today)!)!
            return JobRun(start: start, end: start.addingTimeInterval(14 * 60), exit: o.0, result: o.2, warn: o.1)
        }
    }

    /// Submenus to render on their own: a nightly job and a failing service.
    static var details: [(String, AgentStatus)] {
        [("detail-job", status(.ok, "Timelapse", .job, "6 frames · 2.1 GB", "01:44", url: "http://localhost:8080/frames",
                               runs: week)),
         ("detail-job-cut-off", status(.bad, "Timelapse", .job, "last run cut off · no exit recorded", "01:30",
                                       runs: Array(week.dropLast()) + [JobRun(start: week.last!.start)])),
         ("detail-ignored", status(.ok, "Shared router", .service, "running · view only", "5h",
                                   setup: [SetupProblem(level: .warn, text: "pins nvm node v20.19.4", ignored: true)])),
         ("detail-service", status(.bad, "Chat bridge", .service, "restarted 14× in 10 min · exit 1", "now")),
         ("detail-job-stuck", stuck)]
    }

    /// A job launchd won't start until it is reloaded: the submenu offers Reload, not Run now.
    static var stuck: AgentStatus {
        var s = status(.bad, "Timelapse", .job, "spawn failed · stuck until reloaded", "01:30",
                       runs: Array(week.dropLast()))
        s.info?.jobState = "spawn failed"
        s.info?.lastExit = .code(78)
        return s
    }

    static let jobs = [
        status(.ok, "Timelapse", .job, "6 frames · 2.1 GB", "01:44"),
        status(.ok, "Photo backup", .job, "1,204 files · 3.4 GB", "04:11"),
        status(.ok, "Site build", .job, "42 pages · checks 9/9", "04:21"),
        status(.ok, "Weekly summary", .job, "summary written", "Mon"),
    ]

    static let services = [
        status(.ok, "Frame review", .service, "running · :8080", "41m"),
        status(.ok, "Docs preview", .service, "running · :8081", "5h"),
        status(.ok, "File sync", .service, "running", "5h"),
        status(.ok, "Chat bridge", .service, "running", "5h"),
        status(.ok, "Bots", .service, "started at login"),
        status(.ok, "Media server", .service, "running · Media drive mounted", "5h"),
        status(.ok, "Shared router", .service, "running · view only", "5h"),
    ]

    /// The picker: the agents above, watched, and a few found but left out.
    static var choices: [AgentChoice] {
        let watched = (jobs + services).map { AgentChoice(label: $0.entry.label, name: $0.entry.name, kind: $0.entry.kind, watched: true) }
        let left = [
            AgentChoice(label: "homebrew.mxcl.redis", name: "Redis", kind: .service, watched: false, blockedBy: "homebrew.*"),
            AgentChoice(label: "com.vendor.updater", name: "Updater", kind: .job, watched: false),
            AgentChoice(label: "com.example.old-backup", name: "Old backup", kind: .job, watched: true, onDisk: false),
        ]
        return (watched + left).sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    static func replacing(_ name: String, with s: AgentStatus) -> [AgentStatus] {
        (jobs + services).map { $0.entry.name == name ? s : $0 }
    }

    static var states: [(String, Snapshot)] {
        let now = Date()
        return [
            ("1-all-good", Snapshot(statuses: jobs + services, at: now)),
            ("2-amber-night", Snapshot(statuses: replacing("Photo backup", with: status(
                .warn, "Photo backup", .job, "1,204 files · upload failed", "04:11")), at: now)),
            ("3-crash-loop", Snapshot(statuses: replacing("Chat bridge", with: status(
                .bad, "Chat bridge", .service, "restarted 14× in 10 min · exit 1", "now")), at: now)),
            ("4-overdue-setup", Snapshot(statuses: replacing("Site build", with: status(
                .bad, "Site build", .job, "due 04:00 · no run yet · 12h late", "—"))
                .map { $0.entry.name == "Shared router"
                    ? status(.ok, "Shared router", .service, "running · view only", "5h",
                             setup: [SetupProblem(level: .warn, text: "pins nvm node v20.19.4")]) : $0 }, at: now)),
            ("5-waiting-drive", Snapshot(statuses: replacing("Media server", with: status(
                .idle, "Media server", .service, "waiting for Media drive")), at: now)),
        ]
    }
}
