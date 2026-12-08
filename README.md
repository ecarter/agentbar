# AgentBar

A macOS menu bar app that watches your own LaunchAgents and says when one needs attention.

launchd records very little, and most LaunchAgent failures are silent: a KeepAlive service stuck in
a crash loop still shows a pid, a nightly job can exit 0 having made nothing, and a job that never
fired leaves no trace at all. AgentBar polls launchd every 30 seconds, applies a few rules, and
turns the menu bar glyph amber or red when something is wrong.

![The menu with a crash-looping service under Needs attention, beside a nightly job's submenu with its last seven runs](docs/screenshot.jpg)

## What it shows

- **Needs attention**: anything amber or red, at the top. A failing service gets an inline
  Restart (or Start).
- **Tonight**: the scheduled jobs, each with its last result and when it ran.
- **Services**: the always-running agents, as a grid of dots while they are healthy.
- **Setup**: problems found in the plists themselves.

Click any agent for its submenu: Run now or Start, Restart, Reload (for a job macOS won't start),
Disable or Enable, links to its review
page, its log and its plist, and Stop watching. Disable, and Run now on a nightly job, take a
second click. Agents marked view only are shown but never changed.

| Color | Meaning |
|---|---|
| Green | Running, or last run fine |
| Grey | Waiting, and that is expected (a drive not mounted, a job inside its grace window), or paused on purpose |
| Amber | Ran but needs a look; a setup warning |
| Red | Failing |

The glyph stays a plain template icon for green and grey, and gets a colored badge for amber and
red.

## The rules

**Services**, from `launchctl print gui/$UID/<label>`:

- Red when not loaded, stopped, or launched 3 or more times inside 10 minutes (a crash loop, even
  while a pid shows).
- Red when the registry gives a port and nothing answers on it.
- Grey when the registry's `waitsFor` path is missing.

**Scheduled jobs**:

- Red on a nonzero exit or a kill signal.
- Red when the most recent scheduled time passed more than `graceHours` ago with no run since.
  Inside the grace window it is grey, since launchd runs a missed job when the Mac wakes.
- With the run wrapper (below): red when the last run has a start but no end, since the wrapper
  was killed or the Mac went down mid-run; amber when the job reported `warn`, or when a run has
  gone past three times its usual length (and an hour over); the job's own result line as the
  detail; and the last seven runs as bars in the submenu.
- Without the wrapper, the job's log modification time stands in for its last run, and launchd
  only keeps an exit code since the agent was last loaded. A restart reloads every agent, so a run
  from before it shows grey, "result unknown since reload", rather than green: the run may have
  failed.

### The run wrapper

`agentbar-run` goes in front of a scheduled job's `ProgramArguments`:

```xml
<key>ProgramArguments</key>
<array>
  <string>/Users/you/.local/bin/agentbar-run</string>
  <string>com.example.nightly</string>
  <string>--</string>
  <string>/bin/bash</string>
  <string>/Users/you/src/nightly/run.sh</string>
</array>
```

It appends a start line and an end line for each run to
`~/.local/state/agentbar/<label>.jsonl`, which outlives a restart, unlike launchd's exit code.
It passes SIGTERM, SIGINT, SIGHUP and SIGQUIT on to the job, then exits the way the job did (the
same code, or the same signal), so launchd sees no difference. A failure to write the log never
stops the job, and a missing command exits 127.

A job can add its own result: it writes one line to the file named by `$AGENTBAR_RESULT`,
optionally followed by a line `warn` (shown amber) and a link. A job switched off on purpose says
so with a line that starts `paused:`, which shows grey even with `warn`, so a long pause doesn't
keep the menu bar amber. It still has to run and exit 0 at its time, or it reads overdue.

```sh
printf '%s\n' "6 frames · 2.1 GB" > "$AGENTBAR_RESULT"
printf '%s\n' "paused: catching up on reviews" > "$AGENTBAR_RESULT"
```

`scripts/bundle.sh --install` installs it to `~/.local/bin/agentbar-run`.

**Setup checks** on every plist: a program or script path that no longer exists, a path under
`~/Documents` (macOS privacy settings block LaunchAgents there), logs under `/tmp`, and a pinned
nvm Node version. **Ignore** on a Setup row marks a known warning as accepted (it goes in the
agent's `ignoreSetup`): it stops coloring the glyph and leaves the Setup section, but stays dimmed
in the agent's submenu with Unignore. Warnings match by exact text, so a changed one, such as a
different pinned version, shows again.

## When macOS won't launch a job

Replacing `agentbar-run` can leave a job that macOS refuses to start. The job's own code never
runs, so its log and run history stay silent. Later scheduled runs fail the same way, so it needs
a reload. The menu shows it in red as "spawn failed · stuck until reloaded", and its submenu offers
Reload in place of Run now. Reload does the two `launchctl` calls below. By hand:

```sh
launchctl print gui/$UID/<label> | grep -E 'last exit code|job state|properties'
```

The signs are `last exit code = 78: EX_CONFIG` together with `job state = spawn failed`. A launch
that macOS killed once also reads `spawn failed`, but with `last exit reason = OS_REASON_CODESIGNING`
and no exit code, and the next launch usually works. `needs LWCR update` in `properties` shows on
healthy jobs too. To clear it:

```sh
launchctl bootout gui/$UID/<label>
launchctl bootstrap gui/$UID ~/Library/LaunchAgents/<label>.plist
```

A reload doesn't start a job unless its plist sets `RunAtLoad`. The job's `BTM uuid` stays blank
until its first launch, which is normal. `launchctl kickstart gui/$UID/<label>` proves the fix, but
it runs the real job.

## Build and run

Needs macOS 14 and Swift 6 (Xcode or the command line tools). The app icon is only
built with Xcode; its picture is drawn by `scripts/icon.py`.

```sh
scripts/bundle.sh --install   # builds, replaces ~/Applications/AgentBar.app and starts it
```

A copy in `/Applications` or `~/Applications` registers itself to launch at login the first time it
runs. Keep only one: with two, neither registers itself, and `--install` stops if there is one in
`/Applications`. The "Launch at login" item in the menu turns it off (and the choice sticks), and
shows the reason if it can't be turned on. Turning it off in System Settings > Login Items sticks too. `--install` also updates a running copy: it quits it, swaps the app and starts
the new one. Plain `scripts/bundle.sh` only builds `.build/AgentBar.app`, which never registers
itself, since that copy is replaced on every build.

The app's bundle identifier defaults to `com.example.agentbar`. To use your own, set
`AGENTBAR_BUNDLE_ID` or put the identifier in a `.bundle-id` file in the repo root (it is ignored
by git). Keep it the same from one build to the next: launch at login and the app's settings are
tied to it.

Check the registration with `AgentBar.app/Contents/MacOS/AgentBar --login-item` in whichever
Applications folder holds it. Only that copy asks macOS: any copy that asks, even just for the
status, becomes the one that launches at login. A copy on a DMG or in `.build/` never asks, so it
can't leave the login item pointing at a disk that has been ejected.

The binary has two modes for working without the menu:

```sh
.build/debug/AgentBar --dump              # one poll, printed as a table
.build/debug/AgentBar --render <dir>      # PNGs of every menu state, the live menu and the submenus
```

The menu states in `--render` use made-up example agents (`Sources/AgentBar/Demo.swift`);
`docs/screenshot.jpg` is put together from two of them.

## Releasing

A release checks once a day for a newer version and opens a window when there is one, with a row in the menu until you install or skip it; nothing is installed without a click, and "Check for updates automatically" turns the checks off. A check is a plain request for the update feed and sends no profile of the Mac. A copy you build yourself has no updater. Updates replace the app, not `agentbar-run`.

`scripts/release.sh` builds from a clean commit, signs the app and `agentbar-run` with a Developer ID and the hardened runtime, runs the tests and the launch and wrapper checks on the signed copies, notarizes and staples the app, packages both with the license as `.build/dist/AgentBar-<version>.dmg`, then signs, notarizes and staples the DMG. It builds an export of the commit, so changes made meanwhile stay out, and never overwrites a finished release. It only runs on `main` as pushed. Beside the DMG goes `AgentBar-<version>.txt` with its build number, commit and SHA-256; the app's Info.plist has the build and commit too. It doesn't publish or install anything. The top of the script lists the one-time setup; the version is set in `scripts/bundle.sh`, and it refuses the `com.example` identifier.

`scripts/release.sh --dry-run` does the same build, checks and packaging with an ad hoc signature, sends nothing to Apple and needs no certificate. A run that stops early leaves at most a DMG named `-unverified`.

## Configuration

AgentBar finds agents itself: it reads every plist in `~/Library/LaunchAgents`. A plist with
`StartCalendarInterval` or `StartInterval` is a scheduled job, anything else a service, and a
`KeepAlive` `PathState` becomes the path the service waits for. With no configuration, every agent
found is watched.

**Choose agents…** at the foot of the menu lists every agent found, with a checkbox each; a click
writes `~/.config/agentbar/agents.json` at once. Each agent's submenu also has **Stop watching**.
Unticking an agent adds its label to `exclude` and ticking it removes it again (or adds it to
`include` when the patterns leave it out), so its other settings in the file survive. An agent kept
out by a wider exclude pattern, such as `homebrew.*`, shows dimmed: change the pattern in the file.

`agents.json` narrows the list and adds what a plist can't say. "Edit agents.json…" in the picker
creates an empty one if there is none and opens it. The picker never writes over a file it can't
read.

```json
{
  "include": ["com.example.*", "local.*"],
  "exclude": ["com.example.old-backup"],
  "agents": [
    { "label": "com.example.review-server", "name": "Review", "port": 8080,
      "url": "http://localhost:8080" },
    { "label": "com.example.music-server", "waitLabel": "Music drive" },
    { "label": "com.example.nightly", "graceHours": 6 }
  ]
}
```

| Key | |
|---|---|
| `include` | Label patterns to watch, as shell globs. Empty or missing watches every agent found |
| `exclude` | Label patterns never watched. They win over `include` and over a listed agent |
| `agents` | Settings by label. A listed agent is watched even when `include` leaves it out or its plist is gone (it then shows red, "not loaded") |

Listed agents come first, in file order, then the rest by name. Each entry needs only `label`;
anything else it gives wins over the plist:

| Field | |
|---|---|
| `name` | How it reads in the menu. Default: the label without its domain, "com.example.nightly-backup" reads "Nightly backup" |
| `kind` | `job` (scheduled) or `service` (always running). Default: from the plist |
| `port` | A local port that must answer while the service runs |
| `url` | Review page, opened from the submenu |
| `waitsFor`, `waitLabel` | A path that must exist before the agent is expected to run, and how the wait reads |
| `viewOnly` | Show it, never change it |
| `graceHours` | How late a scheduled job may be before it turns red (default 3) |
| `ignoreSetup` | Setup warnings that are known and accepted, by the exact text the menu shows, e.g. `["pins nvm node v20.19.4"]` |

An agent launchd lists as disabled (`launchctl print-disabled`), and that is not loaded, shows
grey with an Enable action rather than red. If `agents.json` can't be read, AgentBar watches every
agent found rather than none.

`--dump` and `--render` take `--config <file>` to try another registry file without touching the
real one.

## Checks

```sh
scripts/check.sh
```

Runs the tests, then `scripts/test-wrapper.sh`, which runs `agentbar-run` for real (exit codes,
signals passed on, the result file, a missing command, a killed wrapper), then renders every menu state to `design/render/`
(ignored by git) for checking the menu by eye. It stops with `FAILED` and the failing tests or build errors if
anything breaks.

The tests feed saved `launchctl print` output (`Tests/AgentBarCoreTests/Fixtures/`) and fake
probes through the rules, with a case for every red and amber state, and check the exact
`launchctl` calls behind each action.

## Layout

| Path | |
|---|---|
| `Sources/AgentBarCore/` | Discovery and registry, `launchctl` parser, health rules, setup checks, actions. No UI. |
| `Sources/AgentBar/` | The SwiftUI menu, the glyph, `--dump` and `--render` |
| `Sources/agentbar-run/` | The run wrapper |
| `Tests/AgentBarCoreTests/` | Rule, parser, run log and action tests, with fixtures |
| `scripts/` | `bundle.sh`, `check.sh`, `test-wrapper.sh` (runs the wrapper for real) |
| `PLAN.md` | Design notes: scope, states and decisions |

## License

MIT. See [LICENSE](LICENSE).
