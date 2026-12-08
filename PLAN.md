# AgentBar design notes

A macOS menu bar app that watches your own LaunchAgents and says when one needs attention.
It is a failure alarm first and a control panel second: launchd records very little, and most
LaunchAgent failures are silent (a crash loop that KeepAlive hides, a nightly job that exits 0
having made nothing, a notification step that fails while its script still exits 0).

## Scope

Managed agents are found in `~/Library/LaunchAgents` and narrowed by the `include` and `exclude`
patterns in `~/.config/agentbar/agents.json`. A typical mix:

| Kind | Examples |
|---|---|
| Scheduled jobs | a nightly render or build, a backup, a weekly report |
| Services | a local review page on a port, a media server that waits for an external drive, bots started at login |

Homebrew services and third-party agents (updaters and the like) are usually left out with an
exclude pattern such as `homebrew.*`. An agent that another tool manages can be marked `viewOnly`:
shown, never modified by the app.

## States

Green ok, amber needs a look, red failing, grey waiting (expected, not a failure).

**Services**, from `launchctl print gui/$UID/<label>`: state, pid, last exit code, run count.
- Red: not running, or the run count climbs between polls (crash loop, even if a pid shows).
- Red: has a port in the registry and the port does not answer.
- Grey: the path in its `KeepAlive` `PathState` is absent, such as a drive that is not mounted.

**Scheduled jobs**, from the run log written by the wrapper (below):
- Red: nonzero exit; a start with no end (killed or hung); no run recorded a grace window after
  the scheduled time (launchd runs a missed calendar job on wake, so the window covers sleep).
- Amber: exit 0 but the job reported `warn`, such as nothing made or a side step that failed.
- Green otherwise.

**Setup checks** on each plist: program path missing, a path under `~/Documents` (macOS privacy
settings block LaunchAgents there), logs under `/tmp`, a pinned nvm Node version.

## The wrapper

`agentbar-run <label> -- <command...>` goes in front of each scheduled job's ProgramArguments.
It appends to `~/.local/state/agentbar/<label>.jsonl` a start record, then an end record with
the exit code or signal, forwarding SIGTERM to the child. This catches jobs that die before their
own reporting runs, and the record outlives a reload, which clears launchd's exit code. A job can
add its summary by writing `$AGENTBAR_RESULT` (a path the wrapper exports): one line, plus an
optional `warn` and a review link.

## Menu

Problems float to a "Needs attention" section; Tonight shows each job's last result line and
finish time; healthy services collapse to a two-column dot grid. Per-agent submenu: last 7 runs,
last result, Run now (`launchctl kickstart`), Restart (`kickstart -k`), Reload for a job stuck at
"spawn failed" with exit 78 (`bootout`+`bootstrap`, offered in place of Run now), Open review page, Open log,
Show plist, Disable/Enable (`bootout`+`disable`, `enable`+`bootstrap`; not `unload -w`). The glyph
is a plain template image unless something is amber or red; a macOS notification fires only on a
change to red.

## Build

SwiftUI `MenuBarExtra` in a Swift package. The one third-party dependency is Sparkle, for updates. A script bundles it to
`~/Applications/AgentBar.app` (LSUIElement, ad-hoc signed) and it registers for launch at login
with `SMAppService`. Polls every 30 s and watches the run log folder.

## Checks (each must be able to fail)

- Unit tests feed saved `launchctl print` output and run logs for every bad state (stale start,
  nonzero exit, missing run, crash loop, missing program, port down) and assert the color.
- `scripts/test-wrapper.sh` runs the wrapper for real: exit codes, signals, the result file.
- Each menu state is rendered (`--render`) for comparing against the design frames.

## Decisions

- A wrapper in front of each job rather than reporting from inside the job: it also records the
  runs that die before the job's own reporting would run.
- Disable is `bootout` plus `disable`, so the agent stays off at login; Enable reverses both.
- A review page is better as its own KeepAlive LaunchAgent than as a bare port, so AgentBar can
  watch and restart it.
- Updates (Sparkle) only exist in a release: a local build has no feed address, so it never
  replaces itself. A found update opens a window and stays a row in the menu until it is installed or
  skipped; no badge, and no install without a click. `agentbar-run` sits outside the app and is not updated.
- Launch at login is on by default for the installed copy and can be switched off; a `.build/`
  copy never registers, since every build replaces it.
