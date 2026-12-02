import Foundation
import Testing
@testable import AgentBarCore

@Suite struct DiscoveryTests {
    @Test func kindFromPlist() {
        #expect(Discovery.agent(["Label": "a", "StartCalendarInterval": ["Hour": 4]])?.kind == .job)
        #expect(Discovery.agent(["Label": "a", "StartInterval": 600])?.kind == .job)
        #expect(Discovery.agent(["Label": "a", "KeepAlive": true])?.kind == .service)
        #expect(Discovery.agent(["Label": "a", "RunAtLoad": true])?.kind == .service)
        #expect(Discovery.agent(["KeepAlive": true]) == nil)
    }

    @Test func pathStateIsAWait() {
        let a = Discovery.agent(["Label": "a", "KeepAlive": ["PathState": ["/Volumes/Music": true]]])
        #expect(a?.waitsFor == "/Volumes/Music")
        let away = Discovery.agent(["Label": "a", "KeepAlive": ["PathState": ["/Volumes/Music": false]]])
        #expect(away?.waitsFor == nil)
    }

    @Test func scansOnlyPlists() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        func write(_ name: String, _ plist: [String: Any]) throws {
            let data = try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
            try data.write(to: dir.appendingPathComponent(name))
        }
        try write("com.x.b.plist", ["Label": "com.x.b", "KeepAlive": true])
        try write("com.x.a.plist", ["Label": "com.x.a", "StartInterval": 60])
        try write("com.x.off.plist.disabled", ["Label": "com.x.off"])
        try write("nolabel.plist", ["KeepAlive": true])
        try Data("not a plist".utf8).write(to: dir.appendingPathComponent("broken.plist"))
        #expect(Discovery.scan(dir) == [FoundAgent(label: "com.x.a", kind: .job), FoundAgent(label: "com.x.b", kind: .service)])
    }
}

@Suite struct RegistryTests {
    let found = [
        FoundAgent(label: "com.me.nightly", kind: .job),
        FoundAgent(label: "com.me.music-server", kind: .service, waitsFor: "/Volumes/Music"),
        FoundAgent(label: "com.vendor.updater", kind: .job),
        FoundAgent(label: "homebrew.mxcl.redis", kind: .service),
    ]

    /// By name, not label: Redis before Updater.
    @Test func emptyWatchesEverything() {
        #expect(Registry().watched(found: found).map(\.label)
                == ["com.me.music-server", "com.me.nightly", "homebrew.mxcl.redis", "com.vendor.updater"])
    }

    @Test func includeThenExclude() {
        let r = Registry(include: ["com.me.*", "homebrew.*"], exclude: ["homebrew.mxcl.redis"])
        #expect(r.watched(found: found).map(\.label) == ["com.me.music-server", "com.me.nightly"])
    }

    @Test func listedComeFirstWithOverrides() {
        let r = Registry(include: ["com.me.*"], agents: [
            AgentOverride(label: "com.me.nightly", name: "Nightly", graceHours: 6),
            AgentOverride(label: "com.me.music-server", name: "Music", port: 4533, waitLabel: "Music drive"),
        ])
        let w = r.watched(found: found)
        #expect(w.map(\.name) == ["Nightly", "Music"])
        #expect(w[0].kind == .job && w[0].graceHours == 6)
        #expect(w[1].kind == .service && w[1].port == 4533)
        #expect(w[1].waitsFor == "/Volumes/Music" && w[1].waitLabel == "Music drive")
    }

    @Test func overrideBeatsPlist() {
        let r = Registry(agents: [AgentOverride(label: "com.me.music-server", kind: .job, waitsFor: "/elsewhere")])
        let e = r.watched(found: found)[0]
        #expect(e.kind == .job && e.waitsFor == "/elsewhere")
    }

    /// A listed agent stays watched when its plist is gone or `include` leaves it out, so it can show red.
    @Test func listedIsWatchedOutsideInclude() {
        let r = Registry(include: ["com.me.*"], agents: [
            AgentOverride(label: "com.gone.agent"), AgentOverride(label: "com.vendor.updater"),
        ])
        let w = r.watched(found: found)
        #expect(w.map(\.label) == ["com.gone.agent", "com.vendor.updater", "com.me.music-server", "com.me.nightly"])
        #expect(w[0].kind == .service && w[0].name == "Gone")
        #expect(w[1].kind == .job)
    }

    @Test func excludeBeatsListed() {
        let r = Registry(exclude: ["com.vendor.*"], agents: [AgentOverride(label: "com.vendor.updater", name: "Updater")])
        #expect(!r.watched(found: found).map(\.label).contains("com.vendor.updater"))
    }

    @Test func decodesOldAndEmptyFiles() throws {
        let old = #"{"agents": [{"label": "com.me.nightly", "name": "Nightly", "kind": "job", "graceHours": 3, "viewOnly": false}]}"#
        let r = try JSONDecoder().decode(Registry.self, from: Data(old.utf8))
        #expect(r.agents == [AgentOverride(label: "com.me.nightly", name: "Nightly", kind: .job, viewOnly: false, graceHours: 3)])
        #expect(try JSONDecoder().decode(Registry.self, from: Data("{}".utf8)) == Registry())
    }

    @Test func names() {
        #expect(Registry.name(for: "com.example.nightly-backup") == "Nightly backup")
        #expect(Registry.name(for: "com.vendor.server") == "Vendor")
        #expect(Registry.name(for: "com.github.chat-bridge.daemon") == "Chat bridge")
        #expect(Registry.name(for: "homebrew.mxcl.postgresql@17") == "Postgresql@17")
        #expect(Registry.name(for: "local.bots") == "Bots")
        #expect(Registry.name(for: "standalone") == "Standalone")
    }

    @Test func globs() {
        #expect(Registry.matches("com.me.nightly", "com.me.*"))
        #expect(!Registry.matches("com.meow.nightly", "com.me.*"))
        #expect(Registry.matches("com.me.nightly", "com.me.nightly"))
        #expect(Registry.matches("com.me.nightly-review", "*-review"))
    }
}

@Suite struct PickerTests {
    let found = RegistryTests().found

    func watching(_ r: Registry) -> [String] { r.watched(found: found).map(\.label).sorted() }

    @Test func offWithIncludeGlobAddsExclude() {
        var r = Registry(include: ["com.me.*"])
        r.setWatched("com.me.nightly", false)
        #expect(r.exclude == ["com.me.nightly"])
        #expect(watching(r) == ["com.me.music-server"])
        r.setWatched("com.me.nightly", true)
        #expect(r == Registry(include: ["com.me.*"]))
    }

    @Test func onOutsideIncludeAddsTheLabel() {
        var r = Registry(include: ["com.me.*"])
        r.setWatched("homebrew.mxcl.redis", true)
        #expect(r.include == ["com.me.*", "homebrew.mxcl.redis"])
        r.setWatched("homebrew.mxcl.redis", false)
        #expect(r == Registry(include: ["com.me.*"]))
    }

    /// With no include list everything is in, so turning one on must not narrow the list to that one.
    @Test func onWithEmptyIncludeOnlyDropsExclude() {
        var r = Registry(exclude: ["com.vendor.updater"])
        r.setWatched("com.vendor.updater", true)
        #expect(r == Registry())
        #expect(watching(r).count == 4)
    }

    @Test func offKeepsOverrides() {
        var r = Registry(include: ["com.me.*"], agents: [AgentOverride(label: "com.me.music-server", port: 4533)])
        r.setWatched("com.me.music-server", false)
        #expect(r.agents.count == 1 && r.exclude == ["com.me.music-server"])
        #expect(watching(r) == ["com.me.nightly"])
        r.setWatched("com.me.music-server", true)
        #expect(r.watched(found: found).first?.port == 4533)
    }

    @Test func choicesShowWhatIsWatched() {
        let r = Registry(include: ["com.me.*"], exclude: ["homebrew.*"], agents: [AgentOverride(label: "com.gone.agent", name: "Gone one")])
        let c = r.choices(found: found)
        #expect(c.map(\.name) == ["Gone one", "Music server", "Nightly", "Redis", "Updater"])
        #expect(c.map(\.watched) == [true, true, true, false, false])
        #expect(c[0].onDisk == false)
        #expect(c[3].blockedBy == "homebrew.*" && c[4].blockedBy == nil)
    }

    @Test func editLeavesABrokenFileAlone() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".json")
        defer { try? FileManager.default.removeItem(at: url) }
        try Data("{ broken".utf8).write(to: url)
        #expect(throws: (any Error).self) { try Registry.edit(at: url) { $0.setWatched("a", false) } }
        #expect(try String(contentsOf: url, encoding: .utf8) == "{ broken")
        try Registry(include: ["com.me.*"]).save(to: url)
        try Registry.edit(at: url) { $0.setWatched("com.me.nightly", false) }
        #expect(try Registry.load(from: url) == Registry(include: ["com.me.*"], exclude: ["com.me.nightly"]))
    }
}

/// Answers `print` from canned text per label.
struct CannedLaunchctl: LaunchctlRunning {
    var prints: [String: String] = [:]
    var disabledText = ""

    func print(label: String) -> String { prints[label] ?? "Could not find service \"\(label)\"" }
    func printDisabled() -> String { disabledText }
}

@Suite struct DisabledTests {
    @Test func parsesPrintDisabled() {
        let text = """
        disabled services = {
        \t"com.me.old" => disabled
        \t"com.me.on" => enabled
        }
        """
        #expect(LaunchctlParser.disabled(text) == ["com.me.old"])
    }

    @Test func disabledAndUnloadedIsGrey() {
        let s = Rules.evaluate(review, info: nil, restarts: (0, 0), disabled: true, probe: probe())
        #expect(s.level == .idle && s.detail == "disabled")
        #expect(Control.available(for: s) == [.enable])
    }

    @Test func monitorMarksDisabledAgents() {
        let fake = CannedLaunchctl(disabledText: "\t\"old\" => disabled\n\t\"gone\" => enabled")
        let snap = Monitor(launchctl: fake, probe: probe()).poll([
            AgentEntry(label: "old", name: "Old", kind: .job), AgentEntry(label: "gone", name: "Gone", kind: .service),
        ])
        #expect(snap.statuses.map(\.level) == [.idle, .bad])
    }
}
