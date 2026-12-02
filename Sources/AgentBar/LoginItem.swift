import AgentBarCore
import Foundation
import ServiceManagement

/// Launch at login, through SMAppService. On by default once the app runs from /Applications or
/// ~/Applications; switching it off in the menu is remembered so launch does not turn it back on.
/// A build run from .build/ never registers itself, since bundle.sh replaces that copy on every
/// build.
enum LoginItem {
    private static let offKey = "loginItemOff"

    private static var home: URL { URL(fileURLWithPath: NSHomeDirectory()) }
    static var isInstalledCopy: Bool { installProblem == nil }
    static var installProblem: String? { InstallLocation.problem(Bundle.main.bundleURL, home: home) }
    static var otherCopy: URL? { isInstalledCopy ? InstallLocation.otherCopy(Bundle.main.bundleURL, home: home) : nil }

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

    /// Turns it on or off; returns what went wrong, or nil. Only a click opens System Settings.
    @discardableResult
    static func set(_ on: Bool, atLaunch: Bool = false) -> String? {
        UserDefaults.standard.set(!on, forKey: offKey)
        if on, let problem = installProblem { return problem }
        if on, let other = otherCopy { return LoginItemAtLaunch.duplicateNote(other) }
        do {
            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
        } catch {
            return "Launch at login failed: \(error.localizedDescription)"
        }
        if on && SMAppService.mainApp.status == .requiresApproval {
            if !atLaunch { SMAppService.openSystemSettingsLoginItems() }
            return "Approve AgentBar in Login Items"
        }
        return nil
    }

    /// At launch: registers the installed copy unless it was switched off, here or in System Settings.
    static func applyDefault() -> String? {
        let state: LoginItemAtLaunch.State = switch SMAppService.mainApp.status {
        case .enabled: .enabled
        case .requiresApproval: .requiresApproval
        default: .notRegistered
        }
        switch LoginItemAtLaunch.decide(state: state, switchedOff: UserDefaults.standard.bool(forKey: offKey),
                                        installed: isInstalledCopy, otherCopy: otherCopy) {
        case .nothing: return nil
        case .register: return set(true, atLaunch: true)
        case .note(let text): return text
        }
    }
}
