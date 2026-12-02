import Foundation
import Testing
@testable import AgentBarCore

/// Only a copy in one of the two Applications folders may register to launch at login.
@Suite struct InstallLocationTests {
    let home = URL(fileURLWithPath: "/Users/demo")

    func installed(_ path: String) -> Bool { InstallLocation.isInstalled(URL(fileURLWithPath: path), home: home) }

    @Test(arguments: ["/Applications/AgentBar.app", "/Users/demo/Applications/AgentBar.app", "/Applications/AgentBar.app/"])
    func installedCopies(path: String) { #expect(installed(path)) }

    @Test(arguments: [
        "/Volumes/AgentBar/AgentBar.app",
        "/Users/demo/Downloads/AgentBar.app",
        "/Users/demo/src/agentbar/.build/AgentBar.app",
        "/private/var/folders/x/AppTranslocation/y/d/AgentBar.app",
        "/Applications/Utilities/AgentBar.app",
        "/Applications/AgentBar 2.app",
        "/Users/other/Applications/AgentBar.app",
        "/Users/demo/src/agentbar/.build/release",
    ])
    func otherCopies(path: String) { #expect(!installed(path)) }

    @Test(arguments: [
        ("/Volumes/AgentBar/AgentBar.app", "to the Applications folder"),
        ("/Users/demo/Downloads/AgentBar.app", "to the Applications folder"),
        ("/private/var/folders/x/AppTranslocation/y/d/AgentBar.app", "Temporary copy"),
        ("/Applications/AgentBar 2.app", "Rename"),
        ("/Users/demo/Applications/Agents.app", "Rename"),
        ("/Applications/Utilities/AgentBar.app", "subfolder"),
    ])
    func saysWhatToDo(path: String, says: String) throws {
        let problem = try #require(InstallLocation.problem(URL(fileURLWithPath: path), home: home))
        #expect(problem.contains(says))
    }

    /// Real folders for the link tests: an Applications folder and a build folder.
    private func withFolders(_ body: (_ tmp: URL, _ system: URL, _ built: URL) throws -> Void) throws {
        let fm = FileManager.default
        let tmp = fm.temporaryDirectory.appendingPathComponent("agentbar-\(UUID().uuidString)")
        defer { try? fm.removeItem(at: tmp) }
        let system = tmp.appendingPathComponent("Applications"), built = tmp.appendingPathComponent(".build/AgentBar.app")
        try fm.createDirectory(at: system, withIntermediateDirectories: true)
        try fm.createDirectory(at: built, withIntermediateDirectories: true)
        try body(tmp, system, built)
    }

    /// A link to the installed copy is that copy.
    @Test func linksAreFollowed() throws {
        try withFolders { tmp, system, built in
            let fm = FileManager.default, real = system.appendingPathComponent("AgentBar.app"), link = tmp.appendingPathComponent("link.app")
            try fm.createDirectory(at: real, withIntermediateDirectories: true)
            try fm.createSymbolicLink(at: link, withDestinationURL: real)
            #expect(InstallLocation.isInstalled(link, home: home, system: system))
            #expect(!InstallLocation.isInstalled(built, home: home, system: system))
        }
    }

    /// A link in an Applications folder to a copy elsewhere doesn't make that copy installed.
    @Test func linkOutOfApplications() throws {
        try withFolders { _, system, built in
            let link = system.appendingPathComponent("AgentBar.app")
            try FileManager.default.createSymbolicLink(at: link, withDestinationURL: built)
            #expect(!InstallLocation.isInstalled(built, home: home, system: system))
            #expect(!InstallLocation.isInstalled(link, home: home, system: system))
        }
    }

    /// The Applications folder itself may be a link, such as to another disk.
    @Test func linkedFolder() throws {
        try withFolders { tmp, system, _ in
            let fm = FileManager.default, linked = tmp.appendingPathComponent("linked")
            try fm.createDirectory(at: system.appendingPathComponent("AgentBar.app"), withIntermediateDirectories: true)
            try fm.createSymbolicLink(at: linked, withDestinationURL: system)
            #expect(InstallLocation.isInstalled(linked.appendingPathComponent("AgentBar.app"), home: home, system: linked))
            #expect(InstallLocation.isInstalled(system.appendingPathComponent("AgentBar.app"), home: home, system: linked))
        }
    }

    /// ~/Applications/AgentBar.app as a link, to the installed copy or to a build: not a second copy.
    @Test func linkIsNotAnotherCopy() throws {
        try withFolders { tmp, system, built in
            let fm = FileManager.default, real = system.appendingPathComponent("AgentBar.app")
            let own = tmp.appendingPathComponent("home/Applications/AgentBar.app"), home = tmp.appendingPathComponent("home")
            try fm.createDirectory(at: real, withIntermediateDirectories: true)
            try fm.createDirectory(at: own.deletingLastPathComponent(), withIntermediateDirectories: true)
            for target in [real, built] {
                try fm.createSymbolicLink(at: own, withDestinationURL: target)
                #expect(InstallLocation.otherCopy(real, home: home, system: system) == nil)
                try fm.removeItem(at: own)
            }
            try fm.createDirectory(at: own, withIntermediateDirectories: true)
            #expect(InstallLocation.otherCopy(real, home: home, system: system) != nil)
        }
    }

    @Test func findsTheOtherCopy() {
        let sys = URL(fileURLWithPath: "/Applications/AgentBar.app"), own = URL(fileURLWithPath: "/Users/demo/Applications/AgentBar.app")
        func other(_ bundle: URL, _ there: [URL]) -> String? {
            InstallLocation.otherCopy(bundle, home: home, exists: { u in there.contains { $0.path == u.path } })?.path
        }
        #expect(other(sys, [sys, own]) == own.path)
        #expect(other(own, [sys, own]) == sys.path)
        #expect(other(own, [own]) == nil)
        #expect(other(sys, [sys]) == nil)
    }
}

/// What the app does about launch at login when it starts.
@Suite struct LoginItemAtLaunchTests {
    let other = URL(fileURLWithPath: "/Applications/AgentBar.app")

    func decide(_ state: LoginItemAtLaunch.State, off: Bool = false, installed: Bool = true, other: URL? = nil) -> LoginItemAtLaunch {
        .decide(state: state, switchedOff: off, installed: installed, otherCopy: other)
    }

    @Test func registersOnlyWhenNothingSaysNo() {
        #expect(decide(.notRegistered) == .register)
        #expect(decide(.enabled) == .nothing)
        #expect(decide(.notRegistered, off: true) == .nothing)
        #expect(decide(.notRegistered, installed: false) == .nothing)
    }

    /// Turned off in System Settings: launching must not ask again.
    @Test func leavesSystemSettingsAlone() { #expect(decide(.requiresApproval) == .nothing) }

    @Test func twoCopiesAreNotedNotRegistered() {
        for state in [LoginItemAtLaunch.State.notRegistered, .enabled, .requiresApproval] {
            #expect(decide(state, other: other) == .note("Two copies: remove one (also in /Applications)"))
        }
        #expect(decide(.notRegistered, off: true, other: other) == .nothing)
    }
}
