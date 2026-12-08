import AgentBarCore
import SwiftUI

/// Colors from the design tokens.
enum Palette {
    static let desk = Color(hex: 0x0E0F13)
    static let panel = Color(hex: 0x1E1F24)
    static let stroke = Color.white.opacity(0.12)
    static let hover = Color.white.opacity(0.07)
    static let sep = Color.white.opacity(0.08)
    static let text = Color(hex: 0xF2F2F5)
    static let text2 = Color(hex: 0x9A9BA3)
    static let text3 = Color(hex: 0x6A6B73)

    static func dot(_ l: Level) -> Color {
        switch l {
        case .ok: Color(hex: 0x32D74B)
        case .idle: Color(hex: 0x6E6F78)
        case .warn: Color(hex: 0xFFC93C)
        case .bad: Color(hex: 0xFF5A4F)
        }
    }

    /// Detail text tinted for problems, plain otherwise.
    static func detail(_ l: Level) -> Color {
        switch l {
        case .warn: Color(hex: 0xFFD978)
        case .bad: Color(hex: 0xFF8A80)
        default: text2
        }
    }
}

extension Color {
    init(hex: UInt32) {
        self.init(red: Double(hex >> 16 & 0xFF) / 255, green: Double(hex >> 8 & 0xFF) / 255, blue: Double(hex & 0xFF) / 255)
    }
}

struct MenuView: View {
    let snapshot: Snapshot
    let actions: MenuActions

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            Separator()
            if !snapshot.attention.isEmpty {
                SectionLabel(label: "NEEDS ATTENTION", aside: "")
                ForEach(snapshot.attention) { AgentRow(status: $0, actions: actions, tinted: true) }
            }
            if !snapshot.jobs.isEmpty {
                SectionLabel(label: "TONIGHT", aside: count(snapshot.jobs.count, "job"))
                ForEach(snapshot.jobs) { AgentRow(status: $0, actions: actions) }
            }
            if !snapshot.services.isEmpty {
                SectionLabel(label: "SERVICES", aside: servicesAside)
                ServiceGrid(statuses: snapshot.services, actions: actions)
            }
            if !snapshot.setup.isEmpty {
                SectionLabel(label: "SETUP", aside: "")
                ForEach(Array(snapshot.setup.enumerated()), id: \.offset) { _, item in
                    SetupRow(status: item.0, problem: item.1, actions: actions)
                }
            }
            Separator()
            footer
        }
        .padding(6)
        .frame(width: 344)
        .background(Palette.panel)
        // The window style gives the first button a focus ring on open; menus don't show one.
        .focusEffectDisabled()
    }

    private var header: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text("Agents").font(.system(size: 13, weight: .semibold)).foregroundStyle(Palette.text)
                Text(snapshot.statuses.isEmpty ? "checking…" : snapshot.summary)
                    .font(.system(size: 11)).foregroundStyle(Palette.detail(snapshot.level))
            }
            Spacer()
            Button(action: actions.refresh) {
                Image(systemName: "arrow.clockwise").font(.system(size: 12, weight: .medium))
            }
            .buttonStyle(.plain).foregroundStyle(Palette.text2)
            .help("Check now")
        }
        .padding(EdgeInsets(top: 8, leading: 10, bottom: 8, trailing: 10))
    }

    private var servicesAside: String {
        let running = snapshot.services.filter { $0.level == .ok }.count
        let waiting = snapshot.services.filter { $0.level == .idle }.count
        let failing = snapshot.statuses.filter { $0.entry.kind == .service && $0.level == .bad }.count
        var parts = ["\(running) running"]
        if waiting > 0 { parts.append("\(waiting) waiting") }
        if failing > 0 { parts.append("\(failing) failing") }
        return parts.joined(separator: " · ")
    }

    private var footer: some View {
        VStack(spacing: 0) {
            ChooseAgentsItem(actions: actions)
            LoginToggle(actions: actions)
            if actions.updates { UpdateItems(actions: actions) }
            MenuItem(title: "Quit AgentBar", key: "⌘Q", shortcut: KeyboardShortcut("q"), action: actions.quit)
        }
        .padding(.vertical, 2)
    }

    private func count(_ n: Int, _ noun: String) -> String { "\(n) \(noun)\(n == 1 ? "" : "s")" }
}

struct Separator: View {
    var body: some View {
        Rectangle().fill(Palette.sep).frame(height: 1).padding(.horizontal, 10).padding(.vertical, 5)
    }
}

struct SectionLabel: View {
    let label: String
    let aside: String

    var body: some View {
        HStack(alignment: .lastTextBaseline) {
            Text(label).font(.system(size: 10.5, weight: .semibold)).tracking(0.8)
            Spacer()
            Text(aside).font(.system(size: 10.5))
        }
        .foregroundStyle(Palette.text3)
        .padding(EdgeInsets(top: 10, leading: 10, bottom: 4, trailing: 10))
    }
}

struct StatusDot: View {
    let level: Level
    var size: CGFloat = 8

    var body: some View {
        Circle().fill(Palette.dot(level)).frame(width: size, height: size)
            .shadow(color: level == .idle ? .clear : Palette.dot(level).opacity(0.55), radius: 4)
    }
}

struct AgentRow: View {
    let status: AgentStatus
    let actions: MenuActions
    var tinted = false
    @State private var hover = false
    @State private var open = false

    /// A failing service gets its fix right on the row: one click to restart a crash loop.
    private var quick: AgentAction? {
        guard tinted, status.entry.kind == .service, status.level == .bad else { return nil }
        return Control.available(for: status).first { $0 == .restart || $0 == .runNow || $0 == .reload }
    }

    var body: some View {
        HStack(spacing: 10) {
            Button { open.toggle() } label: {
                HStack(spacing: 10) {
                    StatusDot(level: status.level)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(status.entry.name).font(.system(size: 13, weight: .medium)).foregroundStyle(Palette.text)
                        Text(status.detail).font(.system(size: 11)).foregroundStyle(Palette.detail(status.level))
                            .lineLimit(1).truncationMode(.tail)
                    }
                    Spacer(minLength: 8)
                    if quick == nil {
                        Text(status.meta).font(.system(size: 11, design: .monospaced)).foregroundStyle(Palette.text3)
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if let quick { QuickAction(action: quick, status: status, actions: actions) }
            Image(systemName: "chevron.right").font(.system(size: 9, weight: .semibold)).foregroundStyle(Palette.text3)
                .onTapGesture { open.toggle() }
        }
        .padding(EdgeInsets(top: 7, leading: 10, bottom: 7, trailing: 10))
        .background(background)
        .onHover { hover = $0 }
        .popover(isPresented: $open, arrowEdge: .leading) { AgentDetail(status: status, actions: actions) }
    }

    @ViewBuilder private var background: some View {
        let shape = RoundedRectangle(cornerRadius: 7)
        if tinted {
            shape.fill(Palette.dot(status.level).opacity(hover ? 0.16 : 0.10))
                .overlay(shape.stroke(Palette.dot(status.level).opacity(0.25), lineWidth: 1))
        } else {
            shape.fill(hover || open ? Palette.hover : .clear)
        }
    }
}

struct QuickAction: View {
    let action: AgentAction
    let status: AgentStatus
    let actions: MenuActions
    @State private var busy = false
    @State private var result: ActionResult?

    var body: some View {
        Button {
            guard !busy else { return }
            busy = true
            actions.perform(action, status) { r in
                busy = false
                result = r
                Task {
                    try? await Task.sleep(for: .seconds(4))
                    result = nil
                }
            }
        } label: {
            Text(busy ? "\(action.title(for: status.entry.kind))…" : result.map { $0.ok ? $0.message : "Failed" } ?? action.title(for: status.entry.kind))
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(result.map { $0.ok ? Palette.text : Palette.detail(.bad) } ?? Palette.text)
                .padding(EdgeInsets(top: 3, leading: 9, bottom: 3, trailing: 9))
                .background(Capsule().fill(Color.white.opacity(0.12)))
        }
        .buttonStyle(.plain)
        .help(result?.message ?? "\(action.title(for: status.entry.kind)) \(status.entry.name)")
    }
}

/// A launchd action in the agent's submenu. Disable, and Run now on a nightly job, take a second
/// click: a nightly run spends that night's budget, and disabling also keeps the agent off at login.
struct ActionItem: View {
    let action: AgentAction
    let status: AgentStatus
    let actions: MenuActions
    @Binding var result: ActionResult?
    @State private var armed = false
    @State private var busy = false

    private var confirms: Bool { action == .disable || (action == .runNow && status.entry.kind == .job) }

    private var icon: String {
        switch action {
        case .runNow: "play"
        case .restart: "arrow.counterclockwise"
        case .reload: "arrow.triangle.2.circlepath"
        case .disable, .enable: "power"
        }
    }

    var body: some View {
        MenuItem(title: busy ? "\(action.title(for: status.entry.kind))…" : armed ? "Click again to \(action.title(for: status.entry.kind).lowercased())" : action.title(for: status.entry.kind),
                 icon: icon, color: action == .disable ? Palette.detail(.bad) : Palette.text) {
            guard !busy else { return }
            if confirms && !armed {
                armed = true
                Task {
                    try? await Task.sleep(for: .seconds(3))
                    armed = false
                }
                return
            }
            armed = false
            busy = true
            actions.perform(action, status) { r in
                busy = false
                result = r
            }
        }
    }
}

struct ServiceGrid: View {
    let statuses: [AgentStatus]
    let actions: MenuActions

    var body: some View {
        LazyVGrid(columns: [GridItem(.flexible(), spacing: 2), GridItem(.flexible(), spacing: 2)], spacing: 2) {
            ForEach(statuses) { ServiceChip(status: $0, actions: actions) }
        }
        .padding(EdgeInsets(top: 2, leading: 4, bottom: 6, trailing: 4))
    }
}

struct ServiceChip: View {
    let status: AgentStatus
    let actions: MenuActions
    @State private var hover = false
    @State private var open = false

    var body: some View {
        Button { open.toggle() } label: {
            HStack(spacing: 8) {
                StatusDot(level: status.level, size: 6)
                Text(status.level == .idle ? "\(status.entry.name) · waiting" : status.entry.name)
                    .font(.system(size: 12)).foregroundStyle(Palette.text).lineLimit(1)
                Spacer(minLength: 0)
            }
            .padding(6)
            .background(RoundedRectangle(cornerRadius: 6).fill(hover || open ? Palette.hover : .clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
        .help(status.detail)
        .popover(isPresented: $open, arrowEdge: .leading) { AgentDetail(status: status, actions: actions) }
    }
}

struct SetupRow: View {
    let status: AgentStatus
    let problem: SetupProblem
    let actions: MenuActions

    var body: some View {
        HStack(spacing: 10) {
            Button { status.info?.plistPath.map(actions.reveal) } label: {
                HStack(spacing: 10) {
                    StatusDot(level: problem.level)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(status.entry.name).font(.system(size: 13, weight: .medium)).foregroundStyle(Palette.text)
                        Text(problem.text).font(.system(size: 11)).foregroundStyle(Palette.detail(problem.level)).lineLimit(1)
                    }
                    Spacer()
                    Text("plist").font(.system(size: 11, design: .monospaced)).foregroundStyle(Palette.text3)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Show the plist in Finder")
            Button { _ = actions.ignoreSetup(status.entry.label, problem.text, true) } label: {
                Text("Ignore").font(.system(size: 11, weight: .semibold)).foregroundStyle(Palette.text)
                    .padding(EdgeInsets(top: 3, leading: 9, bottom: 3, trailing: 9))
                    .background(Capsule().fill(Color.white.opacity(0.12)))
            }
            .buttonStyle(.plain)
            .help("A known warning: stop counting it. It stays in the agent's submenu.")
        }
        .padding(EdgeInsets(top: 7, leading: 10, bottom: 7, trailing: 10))
    }
}

struct MenuItem: View {
    let title: String
    var key = ""
    var icon: String?
    var color = Palette.text
    var shortcut: KeyboardShortcut?
    let action: () -> Void
    @State private var hover = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                if let icon {
                    Image(systemName: icon).font(.system(size: 12)).frame(width: 16).foregroundStyle(Palette.text2)
                }
                Text(title).font(.system(size: 13)).foregroundStyle(color)
                Spacer()
                Text(key).font(.system(size: key.hasPrefix("⌘") ? 12 : 11, design: key.hasPrefix("⌘") ? .default : .monospaced))
                    .foregroundStyle(Palette.text3).lineLimit(1).truncationMode(.middle)
            }
            .padding(EdgeInsets(top: 5, leading: 10, bottom: 5, trailing: 10))
            .background(RoundedRectangle(cornerRadius: 6).fill(hover ? Palette.hover : .clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .keyboardShortcut(shortcut)
        .onHover { hover = $0 }
    }
}

struct LoginToggle: View {
    let actions: MenuActions
    @State private var on = false
    @State private var note: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            MenuItem(title: on ? "Launch at login  ✓" : "Launch at login") {
                note = actions.loginItem(!on)
                on = actions.loginItemOn()
            }
            if let note {
                Text(note).font(.system(size: 11)).foregroundStyle(Palette.detail(.warn))
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(EdgeInsets(top: 0, leading: 10, bottom: 4, trailing: 10))
            }
        }
        .onAppear {
            on = actions.loginItemOn()
            note = note ?? actions.loginNote()
        }
    }
}

/// Check for updates, or the update that a check found, and the automatic-checks toggle.
struct UpdateItems: View {
    let actions: MenuActions
    @State private var automatic = false

    var body: some View {
        VStack(spacing: 0) {
            if let version = actions.availableUpdate() {
                MenuItem(title: "Version \(version) available…", action: actions.checkForUpdates)
            } else {
                MenuItem(title: "Check for updates…", action: actions.checkForUpdates)
            }
            MenuItem(title: automatic ? "Check for updates automatically  ✓" : "Check for updates automatically") {
                actions.setAutomaticUpdateChecks(!automatic)
                automatic = actions.automaticUpdateChecks()
            }
        }
        .onAppear { automatic = actions.automaticUpdateChecks() }
    }
}

/// The per-agent submenu: facts, the launchd actions, and links to the agent's page, log and plist.
struct AgentDetail: View {
    let status: AgentStatus
    let actions: MenuActions
    @State private var result: ActionResult?

    private var available: [AgentAction] { Control.available(for: status) }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 3) {
                Text(status.entry.name).font(.system(size: 13, weight: .semibold)).foregroundStyle(Palette.text)
                Text([status.entry.label, schedule].compactMap { $0 }.joined(separator: " · "))
                    .font(.system(size: 10.5, design: .monospaced)).foregroundStyle(Palette.text3)
            }
            .padding(EdgeInsets(top: 8, leading: 10, bottom: 6, trailing: 10))
            if !status.runs.isEmpty {
                RunBars(runs: status.runs, running: status.info?.running ?? false)
                    .padding(EdgeInsets(top: 2, leading: 10, bottom: 6, trailing: 10))
            }
            // With run history the last-run line says it all when things are fine.
            if status.runs.isEmpty || status.level != .ok {
                HStack(spacing: 8) {
                    StatusDot(level: status.level)
                    Text(status.detail).font(.system(size: 11)).foregroundStyle(Palette.detail(status.level))
                }
                .padding(EdgeInsets(top: 2, leading: 10, bottom: 8, trailing: 10))
            }
            ForEach(Array(status.setup.enumerated()), id: \.offset) { _, p in
                HStack(spacing: 8) {
                    // Dimmed when ignored; the Unignore beside it says so.
                    Text("Setup: \(p.text)").font(.system(size: 11))
                        .foregroundStyle(p.ignored ? Palette.text3 : Palette.detail(p.level))
                    Spacer(minLength: 4)
                    Button(p.ignored ? "Unignore" : "Ignore") {
                        if let why = actions.ignoreSetup(status.entry.label, p.text, !p.ignored) {
                            result = ActionResult(ok: false, message: why)
                        }
                    }
                    .buttonStyle(.plain).font(.system(size: 11)).foregroundStyle(Palette.text2)
                }
                .padding(EdgeInsets(top: 0, leading: 10, bottom: 6, trailing: 10))
            }
            Separator()
            ForEach(available.filter { $0 == .runNow || $0 == .restart || $0 == .reload }, id: \.self) {
                ActionItem(action: $0, status: status, actions: actions, result: $result)
            }
            if let url = status.entry.url.flatMap(URL.init(string:)) {
                MenuItem(title: "Open review page", key: url.port.map { ":\($0)\(url.path)" } ?? "", icon: "arrow.up.forward.square") {
                    actions.open(url)
                }
            }
            if let log = status.info?.stdoutPath ?? status.info?.stderrPath {
                MenuItem(title: "Open log", key: (log as NSString).lastPathComponent, icon: "doc.text") {
                    actions.open(URL(fileURLWithPath: log))
                }
            }
            if let plist = status.info?.plistPath {
                MenuItem(title: "Show plist in Finder", icon: "folder") { actions.reveal(plist) }
            }
            MenuItem(title: "Stop watching", icon: "eye.slash") {
                if let why = actions.setWatched(status.entry.label, false) {
                    result = ActionResult(ok: false, message: why)
                }
            }
            let onOff = available.filter { $0 == .disable || $0 == .enable }
            if !onOff.isEmpty {
                Separator()
                ForEach(onOff, id: \.self) { ActionItem(action: $0, status: status, actions: actions, result: $result) }
            }
            if let result {
                Text(result.message).font(.system(size: 11))
                    .foregroundStyle(result.ok ? Palette.text2 : Palette.detail(.bad))
                    .padding(EdgeInsets(top: 4, leading: 10, bottom: 4, trailing: 10))
            }
            if status.entry.viewOnly {
                Text("View only: this agent belongs to another setup.")
                    .font(.system(size: 11)).foregroundStyle(Palette.text3)
                    .padding(EdgeInsets(top: 6, leading: 10, bottom: 4, trailing: 10))
            }
        }
        .padding(6)
        .frame(width: 290, alignment: .leading)
        .background(Palette.panel)
        .environment(\.colorScheme, .dark)
        .focusEffectDisabled()
    }

    /// "daily 01:30", "Mon 10:30"
    private var schedule: String? {
        guard let slot = status.info?.calendar.first, let h = slot.hour else { return nil }
        let time = String(format: "%02d:%02d", h, slot.minute ?? 0)
        guard let w = slot.weekday else { return "daily \(time)" }
        let names = ["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"]
        return "\(names[w % 7]) \(time)"
    }
}

/// The footer item that opens the agent picker.
struct ChooseAgentsItem: View {
    let actions: MenuActions
    @State private var open = false

    var body: some View {
        MenuItem(title: "Choose agents…", key: "⌘,", shortcut: KeyboardShortcut(",")) { open.toggle() }
            .popover(isPresented: $open, arrowEdge: .leading) { AgentPicker(actions: actions) }
    }
}

/// Every agent AgentBar could watch, each with a checkbox. A click writes agents.json at once.
struct AgentPicker: View {
    let actions: MenuActions
    /// Set for `--render`, which can't draw a scroll view's contents.
    var fixed: [AgentChoice]?
    @State private var choices: [AgentChoice] = []
    @State private var note: String?
    @State private var locked = false

    private static let rowHeight: CGFloat = 40

    init(actions: MenuActions, fixed: [AgentChoice]? = nil) {
        self.actions = actions
        self.fixed = fixed
        _choices = State(initialValue: fixed ?? [])
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 3) {
                Text("Choose agents").font(.system(size: 13, weight: .semibold)).foregroundStyle(Palette.text)
                Text("\(choices.filter(\.watched).count) of \(choices.count) watched · ~/Library/LaunchAgents")
                    .font(.system(size: 10.5)).foregroundStyle(Palette.text3)
            }
            .padding(EdgeInsets(top: 8, leading: 10, bottom: 6, trailing: 10))
            Separator()
            if fixed == nil {
                ScrollView { rows }
                    .frame(height: min(CGFloat(choices.count) * Self.rowHeight, 440))
            } else {
                rows
            }
            if let note {
                Text(note).font(.system(size: 11)).foregroundStyle(Palette.detail(.warn))
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(EdgeInsets(top: 6, leading: 10, bottom: 4, trailing: 10))
            }
            Separator()
            MenuItem(title: "Edit agents.json…", key: "ports, pages", icon: "curlybraces", action: actions.editRegistry)
        }
        .padding(6)
        .frame(width: 320, alignment: .leading)
        .background(Palette.panel)
        .environment(\.colorScheme, .dark)
        .focusEffectDisabled()
        .onAppear { reload() }
    }

    private var rows: some View {
        VStack(spacing: 0) {
            ForEach(choices) { c in
                ChoiceRow(choice: c, locked: locked).frame(height: Self.rowHeight)
                    .onTapGesture {
                        guard !locked, c.blockedBy == nil else { return }
                        let why = actions.setWatched(c.label, !c.watched)
                        reload()
                        if let why { note = why }
                    }
            }
        }
    }

    private func reload() {
        if let fixed {
            choices = fixed
            return
        }
        let (list, problem) = actions.choices()
        choices = list
        note = problem
        locked = problem != nil
    }
}

struct ChoiceRow: View {
    let choice: AgentChoice
    let locked: Bool
    @State private var hover = false

    private var enabled: Bool { !locked && choice.blockedBy == nil }

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: choice.watched ? "checkmark.square.fill" : "square")
                .font(.system(size: 14)).frame(width: 16)
                .foregroundStyle(choice.watched ? Palette.text : Palette.text3)
            VStack(alignment: .leading, spacing: 2) {
                Text(choice.name).font(.system(size: 13, weight: .medium))
                    .foregroundStyle(choice.watched ? Palette.text : Palette.text2).lineLimit(1)
                Text(choice.onDisk ? choice.label : "\(choice.label) · no plist")
                    .font(.system(size: 10.5, design: .monospaced)).foregroundStyle(Palette.text3)
                    .lineLimit(1).truncationMode(.middle)
            }
            Spacer(minLength: 8)
            Text(choice.kind.rawValue).font(.system(size: 11)).foregroundStyle(Palette.text3)
        }
        .padding(.horizontal, 10)
        .frame(maxHeight: .infinity)
        .background(RoundedRectangle(cornerRadius: 6).fill(hover && enabled ? Palette.hover : .clear))
        .opacity(enabled ? 1 : 0.5)
        .contentShape(Rectangle())
        .onHover { hover = $0 }
        .help(choice.blockedBy.map { "Kept out by the exclude pattern \($0) in agents.json" }
              ?? (choice.watched ? "Stop watching" : "Watch"))
    }
}

/// The last seven runs as bars, oldest on the left, then the newest run's times and result.
struct RunBars: View {
    let runs: [JobRun]
    let running: Bool

    static let count = 7

    private var shown: [JobRun] { Array(runs.suffix(Self.count)) }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 4) {
                ForEach(0..<(Self.count - shown.count), id: \.self) { _ in
                    RoundedRectangle(cornerRadius: 3).stroke(Palette.stroke, lineWidth: 1).frame(height: 13)
                }
                ForEach(Array(shown.enumerated()), id: \.offset) { i, run in
                    RoundedRectangle(cornerRadius: 3)
                        .fill(Palette.dot(run.level(running: running && i == shown.count - 1)))
                        .frame(height: 13)
                        .help(Self.describe(run, running: running && i == shown.count - 1))
                }
            }
            HStack {
                Text(shown.count == Self.count ? Self.day(shown[0].start) : "")
                Spacer()
                Text(shown.last.map { Self.day($0.start) } ?? "")
            }
            .font(.system(size: 10.5)).foregroundStyle(Palette.text3)
            if let last = runs.last {
                Text("Last run " + Self.describe(last, running: running)).font(.system(size: 11)).foregroundStyle(Palette.text2)
                    .lineLimit(2).padding(.top, 4)
            }
        }
    }

    /// "Thu 01:30 → 01:44 · 6 frames · 2.1 GB", or "Thu 01:30 · no end" for a run that never finished.
    static func describe(_ r: JobRun, running: Bool) -> String {
        guard let end = r.end else { return "\(day(r.start)) \(time(r.start)) · \(running ? "running" : "no end")" }
        let span = "\(day(r.start)) \(time(r.start)) → \(time(end))"
        let outcome: String = switch r.exit {
        case nil, .code(0)?: r.result ?? "exit 0"
        case let e?: [Rules.describe(e), r.result].compactMap { $0 }.joined(separator: " · ")
        }
        return "\(span) · \(outcome)"
    }

    static func day(_ d: Date) -> String { format(d, "EEE") }
    static func time(_ d: Date) -> String { format(d, "HH:mm") }

    private static func format(_ d: Date, _ pattern: String) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = pattern
        return f.string(from: d)
    }
}
