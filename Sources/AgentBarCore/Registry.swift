import Foundation

public enum AgentKind: String, Codable, Sendable {
    case job
    case service
}

/// One watched agent: what its plist says, with the overrides from `agents.json` on top.
public struct AgentEntry: Sendable, Hashable, Identifiable {
    public var label: String
    public var name: String
    public var kind: AgentKind
    /// A local port that must answer while the service runs.
    public var port: Int?
    /// The agent's review page, opened from its submenu.
    public var url: String?
    /// A path that must exist before the agent is expected to run, such as a drive it serves from.
    public var waitsFor: String?
    /// How the wait reads in the menu, e.g. "Music drive".
    public var waitLabel: String?
    /// Shown but never modified by the app.
    public var viewOnly: Bool
    /// Hours after a scheduled time before a missing run counts as overdue.
    public var graceHours: Double
    /// Setup warnings, by their exact text, that are known and accepted.
    public var ignoredSetup: [String]

    public var id: String { label }

    public init(label: String, name: String, kind: AgentKind, port: Int? = nil, url: String? = nil,
                waitsFor: String? = nil, waitLabel: String? = nil, viewOnly: Bool = false,
                graceHours: Double = 3, ignoredSetup: [String] = []) {
        self.label = label
        self.name = name
        self.kind = kind
        self.port = port
        self.url = url
        self.waitsFor = waitsFor
        self.waitLabel = waitLabel
        self.viewOnly = viewOnly
        self.graceHours = graceHours
        self.ignoredSetup = ignoredSetup
    }
}

/// An `agents.json` entry. Every field but the label is optional and wins over the plist.
public struct AgentOverride: Codable, Sendable, Equatable {
    public var label: String
    public var name: String?
    public var kind: AgentKind?
    public var port: Int?
    public var url: String?
    public var waitsFor: String?
    public var waitLabel: String?
    public var viewOnly: Bool?
    public var graceHours: Double?
    /// Setup warnings to stop counting, by the exact text the menu shows. A new or changed warning still shows.
    public var ignoreSetup: [String]?

    public init(label: String, name: String? = nil, kind: AgentKind? = nil, port: Int? = nil, url: String? = nil,
                waitsFor: String? = nil, waitLabel: String? = nil, viewOnly: Bool? = nil, graceHours: Double? = nil,
                ignoreSetup: [String]? = nil) {
        self.label = label
        self.name = name
        self.kind = kind
        self.port = port
        self.url = url
        self.waitsFor = waitsFor
        self.waitLabel = waitLabel
        self.viewOnly = viewOnly
        self.graceHours = graceHours
        self.ignoreSetup = ignoreSetup
    }
}

/// `~/.config/agentbar/agents.json`: which of the found agents to watch, and what launchd can't say about them.
public struct Registry: Codable, Sendable, Equatable {
    /// Label patterns to watch, as shell globs (`com.example.*`). Empty watches every agent found.
    public var include: [String]
    /// Label patterns never watched. They win over `include` and over a listed agent.
    public var exclude: [String]
    /// Overrides by label. A listed agent is watched even when `include` leaves it out or its plist is gone.
    public var agents: [AgentOverride]

    public init(include: [String] = [], exclude: [String] = [], agents: [AgentOverride] = []) {
        self.include = include
        self.exclude = exclude
        self.agents = agents
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        include = try c.decodeIfPresent([String].self, forKey: .include) ?? []
        exclude = try c.decodeIfPresent([String].self, forKey: .exclude) ?? []
        agents = try c.decodeIfPresent([AgentOverride].self, forKey: .agents) ?? []
    }

    public static let defaultURL = URL(fileURLWithPath: NSHomeDirectory())
        .appendingPathComponent(".config/agentbar/agents.json")

    /// Reads the registry file; with none yet, every agent found is watched.
    public static func load(from url: URL = defaultURL) throws -> Registry {
        guard FileManager.default.fileExists(atPath: url.path) else { return Registry() }
        return try JSONDecoder().decode(Registry.self, from: Data(contentsOf: url))
    }

    /// Writes an empty registry so it can be edited, unless a file is already there.
    public static func writeDefaultIfMissing(to url: URL = defaultURL) throws {
        guard !FileManager.default.fileExists(atPath: url.path) else { return }
        try Registry().save(to: url)
    }

    public func save(to url: URL = defaultURL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        try encoder.encode(self).write(to: url, options: .atomic)
    }

    /// Reads, changes and writes the registry file. A file that fails to read is left alone and the error thrown.
    public static func edit(at url: URL = defaultURL, _ change: (inout Registry) -> Void) throws {
        var r = try load(from: url)
        change(&r)
        try r.save(to: url)
    }

    /// The agents to watch now, from the registry file and the plists on disk. A registry file that
    /// fails to read counts as an empty one, so every agent shows rather than none.
    public static func watchedNow(config: URL = defaultURL) -> [AgentEntry] {
        ((try? load(from: config)) ?? Registry()).watched(found: Discovery.scan())
    }

    /// The agents to watch: the listed ones in file order, then the rest of the matches by name.
    public func watched(found: [FoundAgent]) -> [AgentEntry] {
        let byLabel = Dictionary(found.map { ($0.label, $0) }, uniquingKeysWith: { a, _ in a })
        let listed = Set(agents.map(\.label))
        let matched = found
            .filter { !listed.contains($0.label) && wants($0.label) }
            .map { entry(for: $0, override: nil) }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        return agents.filter { !excluded($0.label) }.map { entry(for: byLabel[$0.label], override: $0) } + matched
    }

    func wants(_ label: String) -> Bool {
        (include.isEmpty || include.contains { Self.matches(label, $0) }) && !excluded(label)
    }

    func excluded(_ label: String) -> Bool { exclude.contains { Self.matches(label, $0) } }

    /// Every agent that could be watched, by name: the ones found on disk and the ones only listed here.
    public func choices(found: [FoundAgent]) -> [AgentChoice] {
        let watching = Set(watched(found: found).map(\.label))
        let onDisk = Set(found.map(\.label))
        let listedOnly = agents.filter { !onDisk.contains($0.label) }.map { FoundAgent(label: $0.label, kind: $0.kind ?? .service) }
        return (found + listedOnly).map { f in
            let o = agents.first { $0.label == f.label }
            return AgentChoice(label: f.label, name: o?.name ?? Self.name(for: f.label), kind: o?.kind ?? f.kind,
                               watched: watching.contains(f.label), onDisk: onDisk.contains(f.label),
                               blockedBy: exclude.first { $0 != f.label && Self.matches(f.label, $0) })
        }
        .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    /// Ignores, or stops ignoring, one setup warning of one agent, adding an entry for the agent if it has none.
    /// An entry left with only its label stays: it may be there on purpose, to watch an agent outside `include`.
    public mutating func setIgnored(_ label: String, _ text: String, _ on: Bool) {
        let i = agents.firstIndex { $0.label == label } ?? {
            agents.append(AgentOverride(label: label))
            return agents.count - 1
        }()
        var list = agents[i].ignoreSetup ?? []
        list.removeAll { $0 == text }
        if on { list.append(text) }
        agents[i].ignoreSetup = list.isEmpty ? nil : list
    }

    /// Watches or stops watching one agent by its exact label, leaving patterns and overrides as they are,
    /// so an agent turned back on keeps its settings. An agent kept out by a wider exclude pattern stays out.
    public mutating func setWatched(_ label: String, _ on: Bool) {
        if on {
            exclude.removeAll { $0 == label }
            let included = include.isEmpty || include.contains { Self.matches(label, $0) }
            if !included && !agents.contains(where: { $0.label == label }) { include.append(label) }
        } else {
            include.removeAll { $0 == label }
            let stillIn = include.isEmpty || include.contains { Self.matches(label, $0) } || agents.contains { $0.label == label }
            if stillIn && !exclude.contains(label) { exclude.append(label) }
        }
    }

    private func entry(for found: FoundAgent?, override o: AgentOverride?) -> AgentEntry {
        let label = o?.label ?? found?.label ?? ""
        let defaults = AgentEntry(label: label, name: Self.name(for: label), kind: .service)
        return AgentEntry(label: label,
                          name: o?.name ?? defaults.name,
                          kind: o?.kind ?? found?.kind ?? defaults.kind,
                          port: o?.port,
                          url: o?.url,
                          waitsFor: o?.waitsFor ?? found?.waitsFor,
                          waitLabel: o?.waitLabel,
                          viewOnly: o?.viewOnly ?? defaults.viewOnly,
                          graceHours: o?.graceHours ?? defaults.graceHours,
                          ignoredSetup: o?.ignoreSetup ?? [])
    }

    /// A shell glob match, as in `com.example.*`.
    static func matches(_ label: String, _ pattern: String) -> Bool {
        fnmatch(pattern, label, 0) == 0
    }

    /// A menu name from a reverse-domain label: "com.example.nightly-backup" reads "Nightly backup".
    public static func name(for label: String) -> String {
        var parts = label.split(separator: ".").map(String.init)
        // "com.example.server" is Example's server: a generic last word says less than the one before it.
        if parts.count > 1, let last = parts.last, ["agent", "daemon", "helper", "server", "service"].contains(last.lowercased()) {
            parts.removeLast()
        }
        let tail = parts.count >= 3 ? parts.dropFirst(2) : parts.suffix(1)
        let words = tail.joined(separator: " ")
            .replacingOccurrences(of: "-", with: " ")
            .replacingOccurrences(of: "_", with: " ")
        return words.prefix(1).uppercased() + words.dropFirst()
    }
}

/// One line of the agent picker.
public struct AgentChoice: Identifiable, Equatable, Sendable {
    public var label: String
    public var name: String
    public var kind: AgentKind
    public var watched: Bool
    /// False for an agent only listed in `agents.json`, whose plist is gone.
    public var onDisk: Bool
    /// The exclude pattern, other than the agent's own label, that keeps it out.
    public var blockedBy: String?

    public var id: String { label }

    public init(label: String, name: String, kind: AgentKind, watched: Bool, onDisk: Bool = true, blockedBy: String? = nil) {
        self.label = label
        self.name = name
        self.kind = kind
        self.watched = watched
        self.onDisk = onDisk
        self.blockedBy = blockedBy
    }
}

/// An agent found in `~/Library/LaunchAgents`, with what its plist says.
public struct FoundAgent: Equatable, Sendable {
    public var label: String
    public var kind: AgentKind
    /// The path in a `KeepAlive` `PathState`, which launchd waits for before starting the agent.
    public var waitsFor: String?

    public init(label: String, kind: AgentKind, waitsFor: String? = nil) {
        self.label = label
        self.kind = kind
        self.waitsFor = waitsFor
    }
}

public enum Discovery {
    public static let defaultDirectory = URL(fileURLWithPath: NSHomeDirectory())
        .appendingPathComponent("Library/LaunchAgents")

    /// Every `.plist` in the directory that has a label, sorted by label.
    public static func scan(_ dir: URL = defaultDirectory) -> [FoundAgent] {
        let files = (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? []
        return files
            .filter { $0.pathExtension == "plist" }
            .compactMap { url in
                guard let data = try? Data(contentsOf: url),
                      let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any]
                else { return nil }
                return agent(plist)
            }
            .sorted { $0.label < $1.label }
    }

    /// A scheduled plist is a job; anything else is a service.
    public static func agent(_ plist: [String: Any]) -> FoundAgent? {
        guard let label = plist["Label"] as? String, !label.isEmpty else { return nil }
        let scheduled = plist["StartCalendarInterval"] != nil || plist["StartInterval"] != nil
        let paths = ((plist["KeepAlive"] as? [String: Any])?["PathState"] as? [String: Bool]) ?? [:]
        let waits = paths.filter(\.value).map(\.key).sorted()
        return FoundAgent(label: label, kind: scheduled ? .job : .service, waitsFor: waits.count == 1 ? waits[0] : nil)
    }
}
