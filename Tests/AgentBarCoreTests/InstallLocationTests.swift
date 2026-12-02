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

    /// A link into an Applications folder is the installed copy; one pointing out of it is not.
    @Test func linksAreFollowed() throws {
        let fm = FileManager.default
        let tmp = fm.temporaryDirectory.appendingPathComponent("agentbar-\(UUID().uuidString)")
        defer { try? fm.removeItem(at: tmp) }
        let system = tmp.appendingPathComponent("Applications"), build = tmp.appendingPathComponent("build")
        let real = system.appendingPathComponent("AgentBar.app")
        let built = build.appendingPathComponent("AgentBar.app")
        let link = tmp.appendingPathComponent("link.app")
        try fm.createDirectory(at: real, withIntermediateDirectories: true)
        try fm.createDirectory(at: built, withIntermediateDirectories: true)
        try fm.createSymbolicLink(at: link, withDestinationURL: real)
        #expect(InstallLocation.isInstalled(link, home: home, system: system))
        #expect(!InstallLocation.isInstalled(built, home: home, system: system))
    }
}
