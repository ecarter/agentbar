import AgentBarCore
import AppKit
import Observation
import Sparkle

/// Updates through Sparkle. A scheduled check that finds one opens Sparkle's window: in front right
/// after launch, later behind other windows without taking focus. The menu mentions it too, until
/// it's installed or skipped. Nothing installs without a click, and there's no badge, since amber
/// and red mean agents.
@MainActor @Observable
final class Updater: NSObject, SPUUpdaterDelegate, SPUStandardUserDriverDelegate {
    private var notice = UpdateNotice()
    @ObservationIgnored private var controller: SPUStandardUpdaterController!

    /// The version waiting, as the menu shows it.
    var available: String? { notice.version }

    /// Nil for a copy that doesn't update itself (see `UpdatePolicy`).
    static func make() -> Updater? {
        let feed = UpdatePolicy.feed(Bundle.main.infoDictionary ?? [:], installed: LoginItem.isInstalledCopy, otherCopy: LoginItem.otherCopy)
        return feed == nil ? nil : Updater()
    }

    private override init() {
        super.init()
        controller = SPUStandardUpdaterController(startingUpdater: true, updaterDelegate: self, userDriverDelegate: self)
    }

    var automatic: Bool {
        get { controller.updater.automaticallyChecksForUpdates }
        set { controller.updater.automaticallyChecksForUpdates = newValue }
    }

    /// Also how a found update is opened again: Sparkle brings the one it already has to the front.
    func check() {
        NSApp.activate()
        controller.checkForUpdates(nil)
    }

    /// The menu row is the reminder; Sparkle still shows its own window.
    nonisolated var supportsGentleScheduledUpdateReminders: Bool { true }

    nonisolated func updater(_ updater: SPUUpdater, didFindValidUpdate item: SUAppcastItem) {
        let version = item.displayVersionString
        MainActor.assumeIsolated { notice.found(version) }
    }

    nonisolated func updaterDidNotFindUpdate(_ updater: SPUUpdater) {
        MainActor.assumeIsolated { notice.foundNothing() }
    }

    nonisolated func updater(_ updater: SPUUpdater, userDidMake choice: SPUUserUpdateChoice, forUpdate updateItem: SUAppcastItem, state: SPUUserUpdateState) {
        let made: UpdateNotice.Choice = switch choice {
        case .skip: .skip
        case .install: .install
        default: .remindLater
        }
        MainActor.assumeIsolated { notice.chose(made) }
    }
}
