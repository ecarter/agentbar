#!/bin/bash
# Builds the probe twice: "store" (only entitlements App Review routinely accepts) and
# "exceptions" (adds temporary-exception read access to the folders AgentBar reads).
set -euo pipefail
cd "$(dirname "$0")"
identity="${PROBE_IDENTITY:-Apple Development}"
# Same bundle id source as scripts/bundle.sh, with a suffix per build.
base=${AGENTBAR_BUNDLE_ID:-$(tr -d '[:space:]' < ../../.bundle-id 2>/dev/null || true)}
base=${base:-com.example.agentbar}
rm -rf build && mkdir -p build
swiftc -O -swift-version 5 main.swift -o build/SandboxProbe 2>&1 | grep -v "deprecated" || true
test -x build/SandboxProbe
for variant in store exceptions; do
  app="build/$variant/SandboxProbe.app"
  mkdir -p "$app/Contents/MacOS"
  cp build/SandboxProbe "$app/Contents/MacOS/SandboxProbe"
  cat > "$app/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
	<key>CFBundleIdentifier</key><string>$base.sandboxprobe.$variant</string>
	<key>CFBundleName</key><string>SandboxProbe</string>
	<key>CFBundleExecutable</key><string>SandboxProbe</string>
	<key>CFBundlePackageType</key><string>APPL</string>
	<key>CFBundleShortVersionString</key><string>0.1</string>
	<key>CFBundleVersion</key><string>1</string>
	<key>LSMinimumSystemVersion</key><string>14.0</string>
	<key>LSUIElement</key><true/>
</dict></plist>
PLIST
  codesign --force --options runtime --sign "$identity" --entitlements "$variant.entitlements" "$app"
  codesign -d --entitlements - "$app" 2>/dev/null | grep -c "app-sandbox" >/dev/null || { echo "no sandbox entitlement on $app"; exit 1; }
  echo "built $app"
done
