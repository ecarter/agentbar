import AgentBarCore
import AppKit
import Observation
import Sparkle

/// Updates through Sparkle. A check that finds one adds a row to the menu and nothing else: no
/// window at login, no focus taken, no badge, since amber and red mean agents. Sparkle's own
/// window only opens on a click, and nothing installs without one.
@MainActor @Observable
final class Updater: NSObject, SPUStandardUserDriverDelegate {
    /// The version waiting, as the menu shows it.
    private(set) var available: String?
    @ObservationIgnored private var controller: SPUStandardUpdaterController!

    /// Nil for a copy that doesn't update itself (see `UpdatePolicy`).
    static func make() -> Updater? {
        let feed = UpdatePolicy.feed(Bundle.main.infoDictionary ?? [:], installed: LoginItem.isInstalledCopy, otherCopy: LoginItem.otherCopy)
        return feed == nil ? nil : Updater()
    }

    private override init() {
        super.init()
        controller = SPUStandardUpdaterController(startingUpdater: true, updaterDelegate: nil, userDriverDelegate: self)
    }

    var automatic: Bool {
        get { controller.updater.automaticallyChecksForUpdates }
        set { controller.updater.automaticallyChecksForUpdates = newValue }
    }

    /// Also how a found update is opened: Sparkle brings the one it already has to the front.
    func check() {
        NSApp.activate()
        controller.checkForUpdates(nil)
    }

    nonisolated var supportsGentleScheduledUpdateReminders: Bool { true }

    nonisolated func standardUserDriverShouldHandleShowingScheduledUpdate(_ update: SUAppcastItem, andInImmediateFocus immediateFocus: Bool) -> Bool {
        false
    }

    nonisolated func standardUserDriverWillHandleShowingUpdate(_ handleShowingUpdate: Bool, forUpdate update: SUAppcastItem, state: SPUUserUpdateState) {
        guard !handleShowingUpdate else { return }
        let version = update.displayVersionString
        MainActor.assumeIsolated { available = version }
    }

    nonisolated func standardUserDriverWillFinishUpdateSession() {
        MainActor.assumeIsolated { available = nil }
    }
}
