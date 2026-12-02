import Foundation
import ServiceManagement

/// Launch at login, through SMAppService. On by default once the app runs from ~/Applications;
/// switching it off in the menu is remembered so launch does not turn it back on. A build run
/// from .build/ never registers itself, since bundle.sh replaces that copy on every build.
enum LoginItem {
    static let installedURL = URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Applications/AgentBar.app")
    private static let offKey = "loginItemOff"

    static var isInstalledCopy: Bool {
        Bundle.main.bundleURL.resolvingSymlinksInPath().path == installedURL.resolvingSymlinksInPath().path
    }

    static var on: Bool { SMAppService.mainApp.status == .enabled }

    static var status: String {
        switch SMAppService.mainApp.status {
        case .enabled: "enabled"
        case .notRegistered: "not registered"
        case .requiresApproval: "needs approval in System Settings, Login Items"
        case .notFound: "not found"
        @unknown default: "unknown"
        }
    }

    /// Turns it on or off; returns what went wrong, or nil.
    @discardableResult
    static func set(_ on: Bool) -> String? {
        UserDefaults.standard.set(!on, forKey: offKey)
        if on && !isInstalledCopy { return "Install it first: scripts/bundle.sh --install" }
        do {
            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
        } catch {
            return "Launch at login failed: \(error.localizedDescription)"
        }
        if on && SMAppService.mainApp.status == .requiresApproval {
            SMAppService.openSystemSettingsLoginItems()
            return "Approve AgentBar in Login Items"
        }
        return nil
    }

    /// At launch: registers the installed copy unless the menu switched it off.
    static func applyDefault() -> String? {
        guard isInstalledCopy, !UserDefaults.standard.bool(forKey: offKey), !on else { return nil }
        return set(true)
    }
}
