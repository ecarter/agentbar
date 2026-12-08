import AgentBarCore
import AppKit
import SwiftUI

/// `AgentBar` runs the menu bar app; `--dump` prints a live poll; `--render <dir>` writes a PNG
/// of the menu for each design state, plus the live one, for checking against the design frames.
/// `--config <file>` reads another registry file for those two, in place of `~/.config/agentbar/agents.json`.
/// `--help` prints usage; any other `--` flag is refused, and a second menu bar copy exits at once.
@main
struct Entry {
    static var config: URL {
        let args = CommandLine.arguments
        guard let i = args.firstIndex(of: "--config"), i + 1 < args.count else { return Registry.defaultURL }
        return URL(fileURLWithPath: args[i + 1])
    }

    static let usage = """
        usage: AgentBar                  run the menu bar app (one copy at a time)
               AgentBar --dump           print a live poll and exit
               AgentBar --login-item     print the launch-at-login state and exit
               AgentBar --render <dir>   write PNGs of every menu state and exit
               --config <file>           read another agents.json (with --dump or --render)
        """

    static func main() {
        let args = CommandLine.arguments
        // A flag the app does not know must not fall through to the menu bar: `AgentBar --help`
        // once started a second, never-exiting menu bar copy. Single-dash args are left alone,
        // because AppKit and Xcode pass their own (-NSDocumentRevisionsDebugMode and the like).
        let known: Set = ["--dump", "--login-item", "--render", "--config"]
        if args.contains("--help") || args.contains("-h") {
            print(usage)
            exit(0)
        }
        let flags = args.dropFirst().filter { $0.hasPrefix("--") }
        if let bad = flags.first(where: { !known.contains($0) }) {
            FileHandle.standardError.write(Data("AgentBar: unknown option \(bad)\n\(usage)\n".utf8))
            exit(2)
        }
        if args.contains("--dump") {
            dump()
        } else if args.contains("--login-item") {
            print("bundle: \(Bundle.main.bundleURL.path)")
            print("installed copy: \(LoginItem.isInstalledCopy)")
            if let problem = LoginItem.installProblem { print("not installed: \(problem)") }
            if let other = LoginItem.otherCopy { print("another copy: \(other.path)") }
            print("launch at login: \(LoginItem.status ?? "not asked: only the installed copy asks macOS, since asking moves the login item to the copy that asks")")
        } else if let i = args.firstIndex(of: "--render"), i + 1 < args.count {
            MainActor.assumeIsolated { render(to: URL(fileURLWithPath: args[i + 1])) }
        } else {
            guard holdMenuBarLock() else {
                FileHandle.standardError.write(Data("AgentBar: already running in the menu bar, not starting another\n".utf8))
                exit(0)
            }
            AgentBarApp.main()
        }
    }

    /// One menu bar copy at a time, whether it is the installed app or a `.build/` one: take an
    /// exclusive flock on a file in the wrapper's state dir and keep it for the life of the process.
    /// The kernel drops the lock when the process dies, so a crash never leaves a stale lock behind.
    static func holdMenuBarLock() -> Bool {
        let dir = RunLog.directory
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let fd = open(dir.appendingPathComponent("menubar.lock").path, O_RDWR | O_CREAT | O_CLOEXEC, 0o644)
        guard fd >= 0 else { return true }  // cannot make the lock file: run rather than vanish
        if flock(fd, LOCK_EX | LOCK_NB) != 0 { close(fd); return false }
        return true  // fd stays open on purpose
    }

    static func dump() {
        let snap = Monitor().poll(Registry.watchedNow(config: config))
        print("\(snap.summary)  [\(snap.level)]")
        for s in snap.statuses {
            print(["\(s.level)".pad(5), s.entry.name.pad(18), s.detail.pad(44), s.meta].joined(separator: " "))
            for p in s.setup { print("      setup [\(p.level)\(p.ignored ? ", ignored" : "")] \(p.text)") }
        }
    }

    @MainActor static func render(to dir: URL) {
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let live = Monitor().poll(Registry.watchedNow(config: config))
        for (name, snap) in Demo.states + [("live", live)] {
            let view = MenuView(snapshot: snap, actions: .none)
                .background(Palette.desk)
                .environment(\.colorScheme, .dark)
            let r = ImageRenderer(content: view)
            r.scale = 2
            guard let cg = r.cgImage else { continue }
            let png = NSBitmapImageRep(cgImage: cg).representation(using: .png, properties: [:])
            try? png?.write(to: dir.appendingPathComponent("\(name).png"))
            print("wrote \(name).png")
        }
        for (name, version) in [("updates", nil), ("update-available", "9.9")] as [(String, String?)] {
            var actions = MenuActions.none
            actions.updates = true
            actions.availableUpdate = { version }
            let r = ImageRenderer(content: MenuView(snapshot: Demo.states[0].1, actions: actions)
                .background(Palette.desk).environment(\.colorScheme, .dark))
            r.scale = 2
            if let cg = r.cgImage, let png = NSBitmapImageRep(cgImage: cg).representation(using: .png, properties: [:]) {
                try? png.write(to: dir.appendingPathComponent("\(name).png"))
                print("wrote \(name).png")
            }
        }
        let pickerLive = ((try? Registry.load(from: config)) ?? Registry()).choices(found: Discovery.scan())
        for (name, list) in [("choose-agents", Demo.choices), ("choose-agents-live", pickerLive)] {
            let r = ImageRenderer(content: AgentPicker(actions: .none, fixed: list).background(Palette.desk))
            r.scale = 2
            if let cg = r.cgImage, let png = NSBitmapImageRep(cgImage: cg).representation(using: .png, properties: [:]) {
                try? png.write(to: dir.appendingPathComponent("\(name).png"))
                print("wrote \(name).png")
            }
        }
        for (name, status) in Demo.details {
            let r = ImageRenderer(content: AgentDetail(status: status, actions: .none).background(Palette.desk))
            r.scale = 2
            if let cg = r.cgImage, let png = NSBitmapImageRep(cgImage: cg).representation(using: .png, properties: [:]) {
                try? png.write(to: dir.appendingPathComponent("\(name).png"))
                print("wrote \(name).png")
            }
        }
        for level in [Level.ok, .idle, .warn, .bad] {
            let img = Glyph.image(for: level, appearance: NSAppearance(named: .darkAqua)!)
            if let tiff = img.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff) {
                try? rep.representation(using: .png, properties: [:])?.write(to: dir.appendingPathComponent("glyph-\(level).png"))
            }
        }
    }
}

extension String {
    func pad(_ n: Int) -> String { count >= n ? self : self + String(repeating: " ", count: n - count) }
}

struct AgentBarApp: App {
    @State private var model = AppModel()

    var body: some Scene {
        MenuBarExtra {
            MenuView(snapshot: model.snapshot, actions: model.actions)
                .environment(\.colorScheme, .dark)
                .onAppear { model.refresh() }
        } label: {
            Image(nsImage: Glyph.image(for: model.snapshot.level))
        }
        .menuBarExtraStyle(.window)
    }
}
