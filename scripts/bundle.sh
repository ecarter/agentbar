#!/bin/bash
# Builds AgentBar.app into .build/ (menu bar only, ad-hoc signed).
# With --install, also replaces ~/Applications/AgentBar.app and opens it; that copy
# registers itself to launch at login. It also installs ~/.local/bin/agentbar-run, the job
# wrapper, with a rename so a job running the old copy is not disturbed. The wrapper is only
# replaced when its bytes changed: after a replace, macOS kills the next launch of every agent
# that runs it (Launch Constraint Violation), so each wrapped job loses one run.
# The bundle identifier comes from $AGENTBAR_BUNDLE_ID, else from an untracked .bundle-id file
# in the repo root, else com.example.agentbar. Keep it the same across builds: launch at login
# and the app's settings are tied to it.
# $AGENTBAR_FEED_URL and $AGENTBAR_ED_KEY, which only release.sh sets, make a copy that updates
# itself; without them the app has no updater, so a build never replaces itself with a release.
# Usage: scripts/bundle.sh [--install]
set -euo pipefail
cd "$(dirname "$0")/.."
if [[ "${1:-}" == "--install" && -e /Applications/AgentBar.app ]]; then
  echo "AgentBar.app is already in /Applications; remove it first, or both copies would launch at login" >&2
  exit 1
fi
bundle_id=${AGENTBAR_BUNDLE_ID:-$(tr -d '[:space:]' < .bundle-id 2>/dev/null || true)}
bundle_id=${bundle_id:-com.example.agentbar}
swift build -c release
app=.build/AgentBar.app
rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Frameworks"
cp .build/release/AgentBar "$app/Contents/MacOS/AgentBar"
# Sparkle without its XPC services, which only a sandboxed app uses.
ditto .build/release/Sparkle.framework "$app/Contents/Frameworks/Sparkle.framework"
rm -rf "$app/Contents/Frameworks/Sparkle.framework/XPCServices" \
  "$app/Contents/Frameworks/Sparkle.framework/Versions/B/XPCServices"
mkdir -p "$app/Contents/Resources"
cp .build/artifacts/sparkle/Sparkle/LICENSE "$app/Contents/Resources/Sparkle-LICENSE.txt"
updates=
if [[ -n "${AGENTBAR_FEED_URL:-}" ]]; then
  updates="
  <key>SUFeedURL</key><string>$AGENTBAR_FEED_URL</string>
  <key>SUPublicEDKey</key><string>$AGENTBAR_ED_KEY</string>
  <key>SUEnableAutomaticChecks</key><true/>
  <key>SUAllowsAutomaticUpdates</key><false/>
  <key>SUVerifyUpdateBeforeExtraction</key><true/>
  <key>SURequireSignedFeed</key><true/>"
fi
cat > "$app/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleIdentifier</key><string>$bundle_id</string>
  <key>CFBundleName</key><string>AgentBar</string>
  <key>CFBundleExecutable</key><string>AgentBar</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundleIconName</key><string>AppIcon</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>0.5</string>
  <key>CFBundleVersion</key><string>5</string>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>LSUIElement</key><true/>$updates
</dict>
</plist>
PLIST
# The icon is compiled by actool, which only comes with Xcode. With just the command line tools
# the app is built without it.
if xcrun --find actool >/dev/null 2>&1; then
  icon=$(mktemp -d -t agentbar-icon)
  xcrun actool "$PWD/Assets/AppIcon.icon" --compile "$PWD/$app/Contents/Resources" --platform macosx \
    --minimum-deployment-target 14.0 --app-icon AppIcon --output-partial-info-plist "$icon/partial.plist" >/dev/null
  rm -rf "${icon:?}"
else
  echo "no actool (it needs Xcode): building without the app icon" >&2
fi
codesign --force --sign - "$app/Contents/Frameworks/Sparkle.framework"
codesign --force --sign - "$app"
echo "built $app ($bundle_id)"

if [[ "${1:-}" == "--install" ]]; then
  scripts/test-wrapper.sh .build/release/agentbar-run
  mkdir -p "$HOME/.local/bin"
  if cmp -s .build/release/agentbar-run "$HOME/.local/bin/agentbar-run"; then
    echo "unchanged $HOME/.local/bin/agentbar-run (left in place)"
  else
    cp .build/release/agentbar-run "$HOME/.local/bin/.agentbar-run.new"
    mv -f "$HOME/.local/bin/.agentbar-run.new" "$HOME/.local/bin/agentbar-run"
    echo "installed $HOME/.local/bin/agentbar-run; each wrapped agent's next launch may be killed by macOS once"
  fi
  dest="$HOME/Applications/AgentBar.app"
  osascript -e "quit app id \"$bundle_id\"" 2>/dev/null || true
  for _ in 1 2 3 4 5; do pgrep -f 'AgentBar.app/Contents/MacOS/AgentBar' >/dev/null || break; sleep 1; done
  pkill -f 'AgentBar.app/Contents/MacOS/AgentBar' 2>/dev/null || true
  mkdir -p "$HOME/Applications"
  rm -rf "$dest"
  ditto "$app" "$dest"
  # Right after the old copy quits, LaunchServices can refuse the open (-600); retry until it runs.
  for _ in 1 2 3 4 5 6; do
    open "$dest" 2>/dev/null || true
    sleep 2
    pgrep -f "$dest/Contents/MacOS/AgentBar" >/dev/null && { echo "installed and running $dest"; exit 0; }
  done
  echo "installed $dest, but it did not start; open it by hand" >&2
  exit 1
fi
