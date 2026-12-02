import Foundation

/// Where an AgentBar.app counts as installed, so that it may register to launch at login:
/// directly in /Applications (dragged there from the DMG) or ~/Applications (`bundle.sh
/// --install`). A copy on the DMG, in Downloads or in .build/ doesn't, since it goes away.
public enum InstallLocation {
    public static func isInstalled(_ bundle: URL, home: URL, system: URL = URL(fileURLWithPath: "/Applications")) -> Bool {
        let bundle = bundle.resolvingSymlinksInPath()
        return [system, home.appendingPathComponent("Applications")].contains {
            $0.appendingPathComponent("AgentBar.app").resolvingSymlinksInPath().path == bundle.path
        }
    }
}
