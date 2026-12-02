import Foundation
import Testing
@testable import AgentBarCore

/// Records launchctl calls and fails the ones it is told to.
final class FakeLaunchctl: LaunchctlControlling, @unchecked Sendable {
    var calls: [[String]] = []
    var failing: Set<String> = []

    func run(_ args: [String]) -> (status: Int32, output: String) {
        calls.append(args)
        return failing.contains(args[0]) ? (5, "Input/output error") : (0, "")
    }
}

@Suite struct ControlTests {
    func status(_ kind: AgentKind, running: Bool = true, loaded: Bool = true, viewOnly: Bool = false) -> AgentStatus {
        let entry = AgentEntry(label: "com.x.agent", name: "Agent", kind: kind, viewOnly: viewOnly)
        return AgentStatus(entry: entry, level: .ok, detail: "", meta: "",
                           info: loaded ? info(state: running ? "running" : "not running") : nil, setup: [])
    }

    @Test func offeredActions() {
        #expect(Control.available(for: status(.service)) == [.restart, .disable])
        #expect(Control.available(for: status(.service, running: false)) == [.runNow, .disable])
        #expect(Control.available(for: status(.job, running: false)) == [.runNow, .disable])
        #expect(Control.available(for: status(.job)) == [.disable])
        #expect(Control.available(for: status(.service, loaded: false)) == [.enable])
        #expect(Control.available(for: status(.service, viewOnly: true)).isEmpty)
    }

    @Test func exactCommands() {
        let t = "gui/502/com.x.agent"
        #expect(Control.commands(.runNow, label: "com.x.agent", plist: "/p", uid: 502) == [["kickstart", t]])
        #expect(Control.commands(.restart, label: "com.x.agent", plist: "/p", uid: 502) == [["kickstart", "-k", t]])
        #expect(Control.commands(.disable, label: "com.x.agent", plist: "/p", uid: 502) == [["bootout", t], ["disable", t]])
        #expect(Control.commands(.enable, label: "com.x.agent", plist: "/p", uid: 502) == [["enable", t], ["bootstrap", "gui/502", "/p"]])
    }

    @Test func viewOnlyIsNeverTouched() {
        let fake = FakeLaunchctl()
        let r = Control.perform(.restart, on: status(.service, viewOnly: true), launchctl: fake)
        #expect(!r.ok)
        #expect(fake.calls.isEmpty)
    }

    @Test func failureStopsAndReports() {
        let fake = FakeLaunchctl()
        fake.failing = ["enable"]
        let r = Control.perform(.enable, on: status(.service, loaded: false), launchctl: fake)
        #expect(!r.ok)
        #expect(r.message.hasPrefix("enable failed (5)"))
        #expect(fake.calls.count == 1)
    }

    @Test func disableToleratesAlreadyUnloaded() {
        let fake = FakeLaunchctl()
        fake.failing = ["bootout"]
        let r = Control.perform(.disable, on: status(.service), launchctl: fake)
        #expect(r.ok)
        #expect(fake.calls.map { $0[0] } == ["bootout", "disable"])
    }

    @Test func unloadedPlistFallsBackToLaunchAgents() {
        let p = Control.plistPath(status(.service, loaded: false))
        #expect(p == NSHomeDirectory() + "/Library/LaunchAgents/com.x.agent.plist")
    }
}
