import Foundation

/// Where an AgentBar.app counts as installed, so that it may register to launch at login:
/// directly in /Applications (dragged there from the DMG) or ~/Applications (`bundle.sh
/// --install`). A copy on the DMG, in Downloads or in .build/ doesn't, since it goes away.
public enum InstallLocation {
    public static let systemFolder = URL(fileURLWithPath: "/Applications")
    static let name = "AgentBar.app"

    /// The folders may be links, but a link to an app elsewhere isn't an installed copy.
    private static func folders(_ home: URL, _ system: URL) -> [URL] {
        [system, home.appendingPathComponent("Applications")].map { $0.resolvingSymlinksInPath() }
    }

    public static func isInstalled(_ bundle: URL, home: URL, system: URL = systemFolder) -> Bool {
        problem(bundle, home: home, system: system) == nil
    }

    /// Why this copy may not register, as the menu says it; nil when it's installed.
    public static func problem(_ bundle: URL, home: URL, system: URL = systemFolder) -> String? {
        let bundle = bundle.resolvingSymlinksInPath()
        let folders = folders(home, system)
        if folders.contains(where: { $0.appendingPathComponent(name).path == bundle.path }) { return nil }
        // macOS runs a downloaded app from a random read-only path until Finder has moved it.
        if bundle.pathComponents.contains("AppTranslocation") { return "Temporary copy: move AgentBar in Finder, then reopen it" }
        if folders.contains(where: { $0.path == bundle.deletingLastPathComponent().path }) { return "Rename it to \(name) first" }
        if folders.contains(where: { bundle.path.hasPrefix($0.path + "/") }) { return "Move AgentBar out of its subfolder first" }
        return "Move AgentBar to the Applications folder first"
    }

    /// The installed copy in the other Applications folder, if there is one: both would register.
    /// A link there isn't a copy of its own.
    public static func otherCopy(_ bundle: URL, home: URL, system: URL = systemFolder,
                                 exists: (URL) -> Bool = { FileManager.default.fileExists(atPath: $0.path) }) -> URL? {
        let here = bundle.resolvingSymlinksInPath()
        return folders(home, system).map { $0.appendingPathComponent(name) }.first {
            $0.path != here.path && $0.resolvingSymlinksInPath().path == $0.path && exists($0)
        }
    }
}

/// What to do about launch at login when the app starts.
public enum LoginItemAtLaunch: Equatable {
    case nothing, register
    case note(String)

    public enum State { case enabled, requiresApproval, notRegistered }

    /// Registers an installed copy unless the menu switched it off. "Requires approval" is left
    /// alone: it's also what macOS reports once someone turns the item off in System Settings.
    public static func decide(state: State, switchedOff: Bool, installed: Bool, otherCopy: URL?) -> LoginItemAtLaunch {
        guard installed, !switchedOff else { return .nothing }
        if let otherCopy { return .note(duplicateNote(otherCopy)) }
        return state == .notRegistered ? .register : .nothing
    }

    public static func duplicateNote(_ other: URL) -> String {
        "Two copies: remove one (also in \(other.deletingLastPathComponent().path))"
    }
}
