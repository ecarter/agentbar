# Can AgentBar run in the App Sandbox?

Tested 2026-12-14 on macOS 27.2.1 with `spikes/sandbox-probe`, a small app signed with an
Apple Development identity and launched with `open`, in two builds:

- **store**: `app-sandbox`, `network.client`, `files.user-selected.read-only`. Entitlements
  App Review accepts routinely.
- **exceptions**: the same plus a `temporary-exception.files.home-relative-path.read-only`
  for `~/Library/LaunchAgents/`, `~/.local/state/agentbar/` and `~/Library/Logs/`. App Review
  can refuse temporary exceptions; they need a written justification.

Rerun with `spikes/sandbox-probe/build.sh`, then `probe.sh <store|exceptions> checks <label> [port]` or
`probe.sh <variant> control <launchctl args>`.

## Short answer

Watching works. Controlling mostly does not. In the sandbox, launchd answers every read and
will start a job that is not running, but it will not signal a process or load a plist for a
sandboxed caller. That is launchd's own rule, not a file permission: the exceptions build, which can read the
plists, fails the same way, and the refusals come from launchd ("Not privileged to signal service").

## Reading (watching)

| What AgentBar does | store | exceptions | Notes |
|---|---|---|---|
| `launchctl print gui/<uid>/<label>` | yes | yes | Full output, same as unsandboxed. |
| `launchctl print gui/<uid>` (every service) | yes | yes | Could replace the folder scan for loaded agents. |
| `launchctl print-disabled` | yes | yes | |
| `launchctl list` | no | no | Exit 1. AgentBar does not use it. |
| `SMJobCopyDictionary` (deprecated API) | no | no | Returns nil. |
| List `~/Library/LaunchAgents`, read a plist | no | yes | Store build needs the folder picked once in an open panel (not tested). |
| Read run logs in `~/.local/state/agentbar` | no | yes | Same. |
| Does a path exist, when did it change | yes | yes | Anywhere: `~/src`, `/opt/homebrew`, `~/Library/Logs`. |
| `/bin/ps -o etime` (service uptime) | no | no | `ps` is setuid; the sandbox will not run it. |
| `sysctl KERN_PROC_PID` start time | yes | yes | Gives the same uptime as `ps`; a drop-in replacement. |
| TCP connect to a local port | yes | yes | Needs `network.client`. |

## Controlling

Tested on a throwaway agent that appends the date to a file and sleeps.

| launchctl call | Result from the sandbox |
|---|---|
| `kickstart` (job not running) | Works: the job ran. |
| `kickstart -k` (restart) | `Operation not permitted`. |
| `kill SIGTERM` | `Not privileged to signal service`. |
| `bootout`, job not running | Works: unloaded at once. |
| `bootout`, job running | `Operation not permitted`, but launchd still unloads the job once its process exits on its own. A service that never exits stays loaded. |
| `bootstrap` (job unloaded) | `Bootstrap failed: 5: Input/output error`, in both builds. The same call unsandboxed works. |
| `disable`, `enable` | Work. They only set the flag that applies at the next load. |

What that means for each menu action:

| Action | launchctl calls | Sandboxed |
|---|---|---|
| Run now / Start | `kickstart` | works |
| Restart | `kickstart -k` | blocked |
| Disable | `bootout` + `disable` | works for an idle job; a running service is only flagged, and keeps running |
| Enable | `enable` + `bootstrap` | flag only; the job loads at the next login |
| Reload (stuck "spawn failed") | `bootout` + `bootstrap` | blocked |

## Other changes an App Store build would need

- `NSHomeDirectory()` points into the app's container in the sandbox. Every path built from it
  (`Registry.defaultURL`, `RunLog.directory`, `Registry.defaultDirectory`, `Control.plistPath`)
  would have to use the real home folder (`getpwuid`), and the config in `~/.config/agentbar`
  would move into the container.
- No Sparkle in the App Store build. The direct download keeps it.
- Launch at login through `SMAppService.mainApp` is built for sandboxed apps (not tested here).
- Every executable in an App Store app must be sandboxed, so a bundled helper does not get
  around launchd's rule.

## Options

1. **App Store edition watches only, plus Run now.** It keeps everything that turns the icon
   amber or red, and Run now / Start. Restart, Reload and Enable say to use the direct-download
   version, or show the `launchctl` line to paste into Terminal.
2. **App Store edition watches only, plus Run now, and the store build asks for
   `~/Library/LaunchAgents` once** through an open panel and keeps a security-scoped bookmark,
   instead of relying on temporary exceptions. The run-log folder would need the same, or the
   wrapper would write somewhere the app can read.
3. **Stay off the App Store** and keep shipping the notarized download with Sparkle. All actions
   keep working.

Not tested yet: the open panel and bookmark route, `SMAppService` login in the sandbox, and
whether App Review would accept the temporary exceptions.
