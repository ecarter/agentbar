import Foundation
import Testing
@testable import AgentBarCore

@Suite struct SetupIgnoreTests {
    let pinned = info(program: "/Users/x/.nvm/versions/node/v20.19.4/bin/node", stdout: "/tmp/x.log")

    func evaluate(ignoring: [String]) -> AgentStatus {
        let entry = AgentEntry(label: "router", name: "Router", kind: .service, ignoredSetup: ignoring)
        return Rules.evaluate(entry, info: pinned, restarts: (0, 0), probe: probe())
    }

    @Test func marksOnlyTheExactWarning() {
        let s = evaluate(ignoring: ["pins nvm node v20.19.4"])
        #expect(s.setup.map(\.text) == ["logs to /tmp, cleared on restart", "pins nvm node v20.19.4"])
        #expect(s.setup.map(\.ignored) == [false, true])
    }

    /// A changed warning is a new one: ignoring v20.19.4 says nothing about v22.
    @Test func aChangedWarningShowsAgain() {
        #expect(evaluate(ignoring: ["pins nvm node v18.0.0"]).setup.allSatisfy { !$0.ignored })
    }

    @Test func ignoredWarningsLeaveTheGlyphAndSection() {
        let all = evaluate(ignoring: ["pins nvm node v20.19.4", "logs to /tmp, cleared on restart"])
        let snap = Snapshot(statuses: [all], at: Date())
        #expect(snap.level == .ok)
        #expect(snap.setup.isEmpty)
        #expect(snap.summary == "1 agent · all good")
        let one = Snapshot(statuses: [evaluate(ignoring: ["pins nvm node v20.19.4"])], at: Date())
        #expect(one.level == .warn)
        #expect(one.summary == "1 setup warning")
    }

    @Test func setIgnoredAddsAndRemoves() {
        var r = Registry(include: ["com.me.*"])
        r.setIgnored("com.me.router", "pins nvm node v20.19.4", true)
        #expect(r.agents == [AgentOverride(label: "com.me.router", ignoreSetup: ["pins nvm node v20.19.4"])])
        r.setIgnored("com.me.router", "pins nvm node v20.19.4", true)
        #expect(r.agents[0].ignoreSetup == ["pins nvm node v20.19.4"])
        r.setIgnored("com.me.router", "pins nvm node v20.19.4", false)
        #expect(r.agents == [AgentOverride(label: "com.me.router")])
    }

    @Test func setIgnoredKeepsOtherSettings() {
        var r = Registry(agents: [AgentOverride(label: "a", name: "A", port: 80)])
        r.setIgnored("a", "logs to /tmp, cleared on restart", true)
        #expect(r.agents == [AgentOverride(label: "a", name: "A", port: 80, ignoreSetup: ["logs to /tmp, cleared on restart"])])
        #expect(r.watched(found: [FoundAgent(label: "a", kind: .service)])[0].ignoredSetup == ["logs to /tmp, cleared on restart"])
    }

    @Test func decodesTheField() throws {
        let json = #"{"agents": [{"label": "a", "ignoreSetup": ["pins nvm node v20.19.4"]}]}"#
        let r = try JSONDecoder().decode(Registry.self, from: Data(json.utf8))
        #expect(r.agents[0].ignoreSetup == ["pins nvm node v20.19.4"])
    }
}
