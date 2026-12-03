#!/bin/zsh
# Builds, signs, notarizes and packages AgentBar as .build/dist/AgentBar-<version>.dmg.
# It never publishes anything: uploading the DMG is a separate, manual step.
#
#   scripts/release.sh              the real thing
#   scripts/release.sh --dry-run    same build and package, ad hoc signature, nothing
#                                   sent to Apple, no certificate needed
#
# It builds an export of the commit, not the working folder, so nothing that changes
# there meanwhile gets in. (A dry run with uncommitted changes builds the folder.)
# A finished DMG is never overwritten or deleted, except a dry run's by the next one.
#
# Once, before the first real run:
#   1. Create a "Developer ID Application" certificate (Xcode > Settings >
#      Accounts > Manage Certificates).
#   2. Run `xcrun notarytool store-credentials notary` and answer its prompts. It
#      keeps the app-specific password in the keychain. The profile belongs to
#      the account, so one serves every project.
#
# The bundle identifier comes from $AGENTBAR_BUNDLE_ID or .bundle-id, as in
# bundle.sh, but a release refuses the com.example default.
#
# DEVELOPER_ID=<sha-1>      picks a certificate when there are several
# NOTARY_PROFILE=<name>     picks another notarytool profile
set -euo pipefail

ROOT=${0:A:h:h}
OUT=$ROOT/.build/dist
PROFILE=${NOTARY_PROFILE:-notary}

fail() { print -u2 "release.sh: $*"; exit 1 }
step() { print "== $*" }

DRY=
case ${1:-} in
  --dry-run) DRY=1 ;;
  '') ;;
  *) fail "unknown option $1" ;;
esac
(( $# <= 1 )) || fail "too many arguments"

# Checks that cost nothing come before the build.
BUNDLE_ID=${AGENTBAR_BUNDLE_ID:-}
if [[ -z $BUNDLE_ID && -f $ROOT/.bundle-id ]]; then
  BUNDLE_ID=$(tr -d '[:space:]' < $ROOT/.bundle-id)
fi
[[ -n $BUNDLE_ID && $BUNDLE_ID != com.example.* ]] || fail "set AGENTBAR_BUNDLE_ID (or .bundle-id) to a real identifier"

COMMIT=$(git -C $ROOT rev-parse HEAD)
changes=$(git -C $ROOT status --porcelain)
[[ -n $DRY || -z $changes ]] || fail "uncommitted changes; a release is built from a commit"

# Everything temporary goes in $WORK and is removed on the way out.
WORK= MOUNT=
unmount() {
  [[ -n $MOUNT ]] || return 0
  local i
  for i in 1 2 3 4 5; do  # Spotlight and the like can hold a fresh volume for a moment
    if hdiutil detach -quiet $MOUNT 2>/dev/null; then rmdir $MOUNT 2>/dev/null || true; MOUNT=; return 0; fi
    sleep $i
  done
  hdiutil detach -quiet -force $MOUNT 2>/dev/null || return 1
  rmdir $MOUNT 2>/dev/null || true
  MOUNT=
}
# A build stopped midway leaves its compiler running for a few seconds, and that would
# write its output back, so anything that still names this run's folder goes first.
cleanup() {
  trap '' INT TERM
  unmount || true
  [[ -n $WORK ]] || return 0
  local i
  local -a pids
  for i in {1..20}; do
    pids=(${(f)"$(pgrep -f $WORK/ || true)"})
    (( $#pids )) || break
    kill $pids 2>/dev/null || true
    sleep 0.25
  done
  rm -rf $WORK
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

mkdir -p $OUT
WORK=$(mktemp -d $OUT/work.XXXXXX)
SRC=$WORK/src
if [[ -z $changes ]]; then
  mkdir $SRC
  git -C $ROOT archive $COMMIT | tar -x -C $SRC
else
  SRC=$ROOT
fi
APP=$WORK/stage/AgentBar.app
RUN=$WORK/stage/agentbar-run

VERSION=$(sed -nE 's#.*<key>CFBundleShortVersionString</key><string>([^<]*)</string>.*#\1#p' $SRC/scripts/bundle.sh)
[[ $VERSION =~ '^[0-9]+(\.[0-9]+)*$' ]] || fail "odd version in scripts/bundle.sh: $VERSION"
FINAL=$OUT/AgentBar-$VERSION${DRY:+-dryrun}.dmg
[[ -n $DRY || ! -e $FINAL ]] || fail "$FINAL exists; raise the version, or move it away"
# Renamed to FINAL only once every check has passed, so a run that stops early
# leaves nothing that looks ready to share.
DMG=${FINAL%.dmg}-unverified.dmg

if [[ -z $DRY ]]; then
  IDENTITY=${DEVELOPER_ID:-}
  if [[ -z $IDENTITY ]]; then
    found=(${(f)"$(security find-identity -v -p codesigning | awk '/"Developer ID Application: /{print $2}' | sort -u)"})
    (( $#found > 0 )) || fail "no Developer ID Application certificate in the keychain"
    (( $#found == 1 )) || fail "$#found Developer ID Application certificates; set DEVELOPER_ID"
    IDENTITY=$found[1]
  fi
  xcrun notarytool history --keychain-profile $PROFILE >/dev/null 2>&1 \
    || fail "notarytool can't use profile $PROFILE (missing, expired, or offline)"
fi

# Signs $1 (the rest is passed on). The hash picks the certificate, so no name
# appears in this file.
sign() {
  local target=$1
  shift
  if [[ -n $DRY ]]; then
    codesign --force --options runtime "$@" --sign - $target
  else
    codesign --force --options runtime --timestamp "$@" --sign $IDENTITY $target
  fi
}

# One signed bundle: hardened, not debuggable, and for real runs a Developer ID
# with a secure timestamp.
inspect() {
  local details entitlements
  details=$(codesign -d --verbose=4 $1 2>&1)
  entitlements=$(codesign -d --entitlements - --xml $1 2>/dev/null)
  [[ $details == *'(runtime)'* || $details == *',runtime)'* ]] || fail "${1:t}: hardened runtime is off"
  [[ $entitlements != *get-task-allow* ]] || fail "${1:t}: get-task-allow is set; notarization rejects it"
  if [[ -z $DRY ]]; then
    [[ $details == *'Authority=Developer ID Application: '* ]] || fail "${1:t}: not signed with a Developer ID"
    [[ $details == *$'\nTimestamp='* ]] || fail "${1:t}: no secure timestamp"
  fi
}

# Submits $1 and waits. Reads the verdict itself instead of trusting the exit code,
# and shows Apple's log for any other verdict, however notarytool exits.
notarize() {
  local reply id verdict rc=0
  reply=$(xcrun notarytool submit $1 --keychain-profile $PROFILE --wait --output-format json) || rc=$?
  id=$(print -r -- $reply | plutil -extract id raw -o - - 2>/dev/null) || id=
  verdict=$(print -r -- $reply | plutil -extract status raw -o - - 2>/dev/null) || verdict=
  if (( rc == 0 )) && [[ $verdict == Accepted ]]; then return 0; fi
  if [[ -n $id ]]; then
    xcrun notarytool log $id --keychain-profile $PROFILE >&2 || true
  else
    print -u2 -r -- "${reply:-no reply from notarytool}"
  fi
  fail "${1:t}: notarization ended as ${verdict:-unknown} (notarytool exit $rc)"
}

step "Building"
AGENTBAR_BUNDLE_ID=$BUNDLE_ID $SRC/scripts/bundle.sh
mkdir $WORK/stage
ditto --norsrc --noextattr $SRC/.build/AgentBar.app $APP
cp $SRC/.build/release/agentbar-run $RUN
cp $SRC/LICENSE $WORK/stage/LICENSE.txt
ln -s /Applications $WORK/stage/Applications

step "Checking the bundle"
made=$(plutil -extract CFBundleShortVersionString raw $APP/Contents/Info.plist)
[[ $made == $VERSION ]] || fail "the app was built as version $made, not $VERSION"
built=$(plutil -extract CFBundleIdentifier raw $APP/Contents/Info.plist)
[[ $built == $BUNDLE_ID ]] || fail "the app was built as $built, not $BUNDLE_ID"
for f in AppIcon.icns Assets.car; do
  [[ -s $APP/Contents/Resources/$f ]] || fail "the app has no $f (the icon needs Xcode's actool)"
done

binary=$APP/Contents/MacOS/AgentBar
for b in $binary $RUN; do
  [[ $(lipo -archs $b) == arm64 ]] || fail "expected arm64 in ${b:t}, got $(lipo -archs $b)"
done
# Debug symbols name every source file by its full path. Signing comes later, so
# the signatures this breaks don't matter. /Users/demo is the made-up home in
# Demo.swift.
strip -S $binary $RUN 2>/dev/null
homes=$(grep -rhaoE '/Users/[A-Za-z0-9._-]+' $APP $RUN | sort -u | grep -vx /Users/demo || true)
[[ -z $homes ]] || fail "the build contains a home folder path: $homes"
hits=$(grep -rlaF -- $ROOT $APP $RUN || true)
[[ -z $hits ]] || fail "the build contains its source folder's path: ${hits//$WORK\/stage\//}"

step "Signing"
sign $RUN --identifier $BUNDLE_ID.run
sign $APP
codesign --verify --strict $RUN
codesign --verify --deep --strict $APP
inspect $RUN
inspect $APP

# The signed copies, with their state in throwaway folders. None of this installs
# anything, starts the menu bar or touches the running app.
step "Running the checks"
(cd $SRC && swift test) >$OUT/tests.log 2>&1 || { tail -5 $OUT/tests.log >&2; fail "swift test failed (see $OUT/tests.log)" }
$SRC/scripts/test-wrapper.sh $RUN || fail "the signed agentbar-run failed its checks"
$SRC/scripts/test-entry.sh $binary || fail "the signed app failed its launch checks"
# Draws every menu state. The live ones show this Mac's agents; they go with $WORK
# and are never packaged.
renders=$WORK/renders
$binary --render $renders >/dev/null || fail "the signed app couldn't draw its menu"
for f in 1-all-good 2-amber-night 3-crash-loop 4-overdue-setup 5-waiting-drive choose-agents detail-job; do
  [[ -s $renders/$f.png ]] || fail "the signed app didn't draw the $f menu"
done

# The app gets its own ticket, so it still opens offline once copied off the
# DMG. That takes two submissions: stapling changes the app, and so the DMG.
# agentbar-run is covered by the DMG's: a bare binary can't hold a ticket.
if [[ -z $DRY ]]; then
  step "Notarizing the app"
  ditto -c -k --keepParent $APP $WORK/AgentBar.zip
  notarize $WORK/AgentBar.zip
  rm $WORK/AgentBar.zip
  xcrun stapler staple -q $APP || fail "couldn't staple the app"
  xcrun stapler validate -q $APP || fail "the app has no valid ticket"
fi

step "Packaging"
rm -f $DMG
hdiutil create -quiet -volname AgentBar -srcfolder $WORK/stage -fs APFS -format UDZO $DMG
if [[ -z $DRY ]]; then
  codesign --force --timestamp --sign $IDENTITY $DMG
  step "Notarizing the DMG"
  notarize $DMG
  xcrun stapler staple -q $DMG || fail "couldn't staple the DMG"
  xcrun stapler validate -q $DMG || fail "the DMG has no valid ticket"
  spctl --assess --type open --context context:primary-signature $DMG \
    || fail "Gatekeeper rejects the DMG"
fi

# Check the copy people will get, from the DMG itself.
step "Checking the DMG"
hdiutil verify -quiet $DMG
mnt=$(mktemp -d)
hdiutil attach -quiet -nobrowse -readonly -mountpoint $mnt $DMG || { rmdir $mnt; fail "couldn't mount the DMG" }
MOUNT=$mnt
codesign --verify --deep --strict $MOUNT/AgentBar.app
codesign --verify --strict $MOUNT/agentbar-run
for f in Applications LICENSE.txt; do
  [[ -e $MOUNT/$f ]] || fail "missing from the DMG: $f"
done
if [[ -z $DRY ]]; then
  xcrun stapler validate -q $MOUNT/AgentBar.app || fail "the app in the DMG has no ticket"
  codesign --verify --strict --check-notarization -R='notarized' $MOUNT/AgentBar.app \
    || fail "the app in the DMG isn't notarized"
  codesign --verify --strict --check-notarization -R='notarized' $MOUNT/agentbar-run \
    || fail "agentbar-run in the DMG isn't notarized"
  spctl --assess --type execute $MOUNT/AgentBar.app || fail "Gatekeeper rejects the app"
fi

# Every check has passed, and the DMG is read-only, so a volume that won't go isn't a failure.
unmount || print -u2 "release.sh: couldn't unmount $MOUNT; eject it by hand"
[[ -n $DRY || ! -e $FINAL ]] || fail "$FINAL appeared during the run; left as $DMG"
mv $DMG $FINAL

print
[[ -z $DRY ]] || print "DRY RUN: ad hoc signature, not notarized. Don't share this one."
print "dmg:     $FINAL"
print "commit:  ${COMMIT[1,7]}${changes:+, with uncommitted changes}"
print "sha-256: $(shasum -a 256 $FINAL | cut -d' ' -f1)"
