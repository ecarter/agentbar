import AgentBarCore
import AppKit
import Observation

/// What the menu can ask for: opening things, and the launchd actions in `Control`.
struct MenuActions {
    var perform: @MainActor (AgentAction, AgentStatus, @escaping @MainActor (ActionResult) -> Void) -> Void = { _, _, _ in }
    var open: (URL) -> Void = { _ in }
    var reveal: (String) -> Void = { _ in }
    var editRegistry: () -> Void = {}
    /// Every agent that could be watched, and why the list can't be changed, if it can't.
    var choices: () -> ([AgentChoice], String?) = { ([], nil) }
    /// Returns what went wrong, or nil.
    var setWatched: (String, Bool) -> String? = { _, _ in nil }
    /// Ignores or stops ignoring a setup warning: label, warning text, on. Returns what went wrong, or nil.
    var ignoreSetup: (String, String, Bool) -> String? = { _, _, _ in nil }
    /// Returns what went wrong, or nil.
    var loginItem: (Bool) -> String? = { _ in nil }
    var loginItemOn: () -> Bool = { false }
    var loginNote: () -> String? = { nil }
    /// Whether this copy updates itself; the rest only matter if it does.
    var updates = false
    var availableUpdate: @MainActor () -> String? = { nil }
    var checkForUpdates: @MainActor () -> Void = {}
    var automaticUpdateChecks: @MainActor () -> Bool = { false }
    var setAutomaticUpdateChecks: @MainActor (Bool) -> Void = { _ in }
    var refresh: () -> Void = {}
    var quit: () -> Void = {}

    static var none: MenuActions { MenuActions() }
}

@MainActor @Observable
final class AppModel {
    private(set) var snapshot = Snapshot(statuses: [], at: Date())
    /// A launch-at-login problem from startup, shown under the toggle.
    @ObservationIgnored private let loginNote = LoginItem.applyDefault()
    @ObservationIgnored private let updater = Updater.make()
    @ObservationIgnored private let monitor = Monitor()
    @ObservationIgnored private var timer: Timer?
    @ObservationIgnored private var polling = false
    @ObservationIgnored private var relaunch = Relaunch()

    init() {
        refresh()
        timer = Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
    }

    func refresh() {
        guard !polling else { return }
        polling = true
        let monitor = monitor
        Task.detached {
            let snap = monitor.poll(Registry.watchedNow())
            await MainActor.run {
                self.snapshot = snap
                self.polling = false
                self.relaunchKilled(snap)
            }
        }
    }

    /// Runs again any job macOS killed at launch for a fire in the last few minutes (see `Relaunch`).
    private func relaunchKilled(_ snap: Snapshot) {
        for s in relaunch.pick(snap.statuses, now: snap.at) {
            Task.detached {
                let r = Control.perform(.runNow, on: s)
                NSLog("AgentBar: %@ was killed by macOS at launch; ran it again: %@", s.entry.label, r.message)
                await MainActor.run { self.refresh() }
            }
        }
    }

    var actions: MenuActions {
        MenuActions(
            perform: { [weak self] action, status, done in
                Task.detached {
                    let r = Control.perform(action, on: status)
                    await MainActor.run {
                        done(r)
                        self?.refresh()
                    }
                }
            },
            open: { NSWorkspace.shared.open($0) },
            reveal: { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: $0)]) },
            editRegistry: {
                try? Registry.writeDefaultIfMissing()
                NSWorkspace.shared.open(Registry.defaultURL)
            },
            choices: {
                do {
                    return (try Registry.load().choices(found: Discovery.scan()), nil)
                } catch {
                    return (Registry().choices(found: Discovery.scan()),
                            "agents.json can't be read, so this list can't change it. Fix the file first.")
                }
            },
            setWatched: { [weak self] label, on in
                defer { self?.refresh() }
                do {
                    try Registry.edit { $0.setWatched(label, on) }
                    return nil
                } catch {
                    return "Couldn't save agents.json: \(error.localizedDescription)"
                }
            },
            ignoreSetup: { [weak self] label, text, on in
                defer { self?.refresh() }
                do {
                    try Registry.edit { $0.setIgnored(label, text, on) }
                    return nil
                } catch {
                    return "Couldn't save agents.json: \(error.localizedDescription)"
                }
            },
            loginItem: { LoginItem.set($0) },
            loginItemOn: { LoginItem.on },
            loginNote: { [loginNote] in loginNote },
            updates: updater != nil,
            availableUpdate: { [updater] in updater?.available },
            checkForUpdates: { [updater] in updater?.check() },
            automaticUpdateChecks: { [updater] in updater?.automatic ?? false },
            setAutomaticUpdateChecks: { [updater] in updater?.automatic = $0 },
            refresh: { [weak self] in self?.refresh() },
            quit: { NSApp.terminate(nil) }
        )
    }
}
