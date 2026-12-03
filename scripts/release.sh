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
# A finished DMG is never overwritten or deleted, except a dry run's by the next one. Beside it
# goes a record of its version, build, commit and SHA-256. One run at a time.
#
# A real run is only of main, as pushed. The app's Info.plist has the commit (AgentBarCommit).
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
# Updates: the feed address and public key come from $AGENTBAR_FEED_URL and $AGENTBAR_ED_KEY, or
# from an untracked .update-feed file (line 1 the address, line 2 the key). The private key is in
# the login keychain, made once with Sparkle's generate_keys. The signed feed and the DMG it
# points to land in .build/dist/feed-<version>/ for scripts/stage-update.sh; CFBundleVersion in
# bundle.sh has to go up each time, and is compared with the live feed.
# FIRST_FEED=1              allows a release when there is no live feed yet
#
# DEVELOPER_ID=<sha-1>      picks a certificate when there are several
# NOTARY_PROFILE=<name>     picks another notarytool profile
# NOTARY_TIMEOUT=<2h>       waits longer than an hour for each of Apple's two verdicts
set -euo pipefail

ROOT=${0:A:h:h}
OUT=$ROOT/.build/dist
PROFILE=${NOTARY_PROFILE:-notary}
TIMEOUT=${NOTARY_TIMEOUT:-1h}
LSREGISTER=/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister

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

FEED_URL=${AGENTBAR_FEED_URL:-} ED_KEY=${AGENTBAR_ED_KEY:-}
if [[ -z $FEED_URL && -f $ROOT/.update-feed ]]; then
  FEED_URL=$(sed -n 1p $ROOT/.update-feed | tr -d '[:space:]')
  ED_KEY=$(sed -n 2p $ROOT/.update-feed | tr -d '[:space:]')
fi
[[ $FEED_URL == https://?*/?*.xml ]] || fail "set AGENTBAR_FEED_URL (or .update-feed) to an https address of an .xml file"
[[ $(print -rn -- $ED_KEY | base64 -D 2>/dev/null | wc -c) -eq 32 ]] || fail "AGENTBAR_ED_KEY isn't a 32-byte key"

COMMIT=$(git -C $ROOT rev-parse HEAD)
changes=$(git -C $ROOT status --porcelain)
[[ -n $DRY || -z $changes ]] || fail "uncommitted changes; a release is built from a commit"
if [[ -z $DRY ]]; then
  branch=$(git -C $ROOT symbolic-ref --quiet --short HEAD) || branch="no branch"
  [[ $branch == main ]] || fail "on $branch; a release is built from main"
  pushed=$(git -C $ROOT ls-remote origin refs/heads/main | cut -f1) || fail "can't read main from origin"
  [[ $COMMIT == $pushed ]] || fail "main isn't what origin has; push or pull first"
fi

# Everything temporary goes in $WORK and is removed on the way out.
WORK= MOUNT= SRC=
unmount() {
  [[ -n $MOUNT ]] || return 0
  if [[ ! -d $MOUNT || $(stat -f %d $MOUNT) == $(stat -f %d ${MOUNT:h}) ]]; then  # nothing mounted on it
    rmdir $MOUNT 2>/dev/null || true
    MOUNT=
    return 0
  fi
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
  # Building and running the app tells the system about copies that go with the folder.
  local made
  for made in $WORK/stage/AgentBar.app $SRC/.build/AgentBar.app; do
    $LSREGISTER -u $made 2>/dev/null || true
  done
  rm -rf $WORK
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

mkdir -p $OUT
# Held until the script ends, however it ends.
zmodload zsh/system
: >>$OUT/.lock
zsystem flock -t 0 $OUT/.lock 2>/dev/null || fail "another run is going"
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
RECORD=${FINAL%.dmg}.txt
for f in $FINAL $RECORD; do
  [[ -n $DRY || ! -e $f ]] || fail "$f exists; raise the version, or move it away"
done
# Renamed to FINAL only once every check has passed, so a run that stops early
# leaves nothing that looks ready to share.
DMG=${FINAL%.dmg}-unverified.dmg

BUILD=$(sed -nE 's#.*<key>CFBundleVersion</key><string>([^<]*)</string>.*#\1#p' $SRC/scripts/bundle.sh)
[[ $BUILD =~ '^[1-9][0-9]*$' ]] || fail "odd build number in scripts/bundle.sh: $BUILD"
FEED=$OUT/feed-$VERSION
[[ -n $DRY || ! -e $FEED ]] || fail "$FEED exists; move it away"
if [[ -z $DRY ]]; then
  # A build number that doesn't go up would never be offered as an update.
  code=$(curl -sL -m 30 -o $WORK/live.xml -w '%{http_code}' $FEED_URL) || code=none
  if [[ $code == 200 ]]; then
    live=$(grep -oE '<sparkle:version>[0-9]+<' $WORK/live.xml | tr -dc '0-9\n' | sort -n | tail -1) || live=
    [[ -n $live ]] || fail "the live feed at $FEED_URL names no version"
    (( BUILD > live )) || fail "build $BUILD is not above the live feed's $live; raise CFBundleVersion in scripts/bundle.sh"
  else
    # Only "not found" can mean there is none; anything else is a feed that couldn't be read.
    [[ $code == 404 && -n ${FIRST_FEED:-} ]] || fail "couldn't read the live feed ($code at $FEED_URL); FIRST_FEED=1 if it's a 404 and there is none yet"
  fi
fi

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

# Submits $1, says its id, and waits up to $TIMEOUT. Reads the verdict itself instead of trusting
# the exit code, and shows Apple's log for any other verdict, however notarytool exits.
notarize() {
  local reply id verdict rc=0
  reply=$(xcrun notarytool submit $1 --keychain-profile $PROFILE --no-wait --output-format json) || rc=$?
  id=$(print -r -- $reply | plutil -extract id raw -o - - 2>/dev/null) || id=
  if (( rc != 0 )) || [[ -z $id ]]; then
    print -u2 -r -- "${reply:-no reply from notarytool}"
    fail "${1:t}: couldn't submit it (notarytool exit $rc)"
  fi
  print "submission $id (if this run stops: xcrun notarytool info $id --keychain-profile $PROFILE)"
  reply=$(xcrun notarytool wait $id --keychain-profile $PROFILE --timeout $TIMEOUT --output-format json) || rc=$?
  verdict=$(print -r -- $reply | plutil -extract status raw -o - - 2>/dev/null) || verdict=
  if (( rc == 0 )) && [[ $verdict == Accepted ]]; then return 0; fi
  # (Anything but a verdict: Apple may still be at it, and there's no log yet.)
  [[ $verdict == (Invalid|Rejected) ]] || fail "${1:t}: no clear verdict, waiting up to $TIMEOUT (status ${verdict:-none}, notarytool exit $rc); submission $id may still be going"
  xcrun notarytool log $id --keychain-profile $PROFILE >&2 || true
  fail "${1:t}: notarization ended as ${verdict:-unknown} (notarytool exit $rc)"
}

step "Building"
AGENTBAR_BUNDLE_ID=$BUNDLE_ID AGENTBAR_FEED_URL=$FEED_URL AGENTBAR_ED_KEY=$ED_KEY $SRC/scripts/bundle.sh
SPARKLE_BIN=$SRC/.build/artifacts/sparkle/Sparkle/bin
[[ -x $SPARKLE_BIN/generate_appcast ]] || fail "Sparkle's tools aren't in $SPARKLE_BIN"
if [[ -z $DRY ]]; then
  # May ask for the keychain password the first time.
  [[ $($SPARKLE_BIN/generate_keys -p) == $ED_KEY ]] || fail "the keychain's update key isn't the one in the app"
fi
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
for pair in "CFBundleName AgentBar" "CFBundleVersion $BUILD" "SUFeedURL $FEED_URL" "SUPublicEDKey $ED_KEY" "SURequireSignedFeed true" "SUVerifyUpdateBeforeExtraction true"; do
  got=$(plutil -extract ${pair%% *} raw $APP/Contents/Info.plist 2>/dev/null) || got=missing
  [[ $got == ${pair#* } ]] || fail "the app's ${pair%% *} is $got, not ${pair#* }"
done
for f in AppIcon.icns Assets.car; do
  [[ -s $APP/Contents/Resources/$f ]] || fail "the app has no $f (the icon needs Xcode's actool)"
done
[[ -s $APP/Contents/Resources/Sparkle-LICENSE.txt ]] || fail "Sparkle's license isn't in the app"

binary=$APP/Contents/MacOS/AgentBar
for b in $binary $RUN; do
  [[ $(lipo -archs $b) == arm64 ]] || fail "expected arm64 in ${b:t}, got $(lipo -archs $b)"
done
# Debug symbols name every source file by its full path. Signing comes later, so
# the signatures this breaks don't matter. /Users/demo is the made-up home in
# Demo.swift.
stripped=$(strip -S $binary $RUN 2>&1) || fail "strip failed: $stripped"
homes=$(grep -rhaoE '/Users/[A-Za-z0-9._-]+' $APP $RUN | sort -u | grep -vx /Users/demo || true)
[[ -z $homes ]] || fail "the build contains a home folder path: $homes"
hits=$(grep -rlaF -- $ROOT $APP $RUN || true)
[[ -z $hits ]] || fail "the build contains its source folder's path: ${hits//$WORK\/stage\//}"

plutil -replace AgentBarCommit -string $COMMIT${changes:+-changed} $APP/Contents/Info.plist

step "Signing"
# Sparkle ships signed ad hoc; its parts are signed from the inside out, never with --deep.
SPARKLE=$APP/Contents/Frameworks/Sparkle.framework
[[ ! -e $SPARKLE/Versions/B/XPCServices ]] || fail "Sparkle's XPC services are still in the app"
sign $RUN --identifier $BUNDLE_ID.run
sign $SPARKLE/Versions/B/Autoupdate
sign $SPARKLE/Versions/B/Updater.app
sign $SPARKLE
if [[ -n $DRY ]]; then
  # An ad hoc signature has no team, so the hardened runtime would refuse to load Sparkle.
  print '<?xml version="1.0" encoding="UTF-8"?><plist version="1.0"><dict><key>com.apple.security.cs.disable-library-validation</key><true/></dict></plist>' >$WORK/dry.entitlements
  sign $APP --entitlements $WORK/dry.entitlements
else
  sign $APP
fi
codesign --verify --strict $RUN
codesign --verify --deep --strict $APP
inspect $RUN
for part in $SPARKLE/Versions/B/Autoupdate $SPARKLE/Versions/B/Updater.app $SPARKLE $APP; do
  inspect $part
done
if [[ -z $DRY ]]; then
  team=$(codesign -d --verbose=2 $APP 2>&1 | sed -n 's/^TeamIdentifier=//p')
  for part in $RUN $SPARKLE/Versions/B/Autoupdate $SPARKLE/Versions/B/Updater.app $SPARKLE; do
    [[ $(codesign -d --verbose=2 $part 2>&1 | sed -n 's/^TeamIdentifier=//p') == $team ]] || fail "${part:t} isn't signed by team $team"
  done
fi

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
MOUNT=$(mktemp -d)  # set first, so a run stopped while it mounts still unmounts it
hdiutil attach -quiet -nobrowse -readonly -mountpoint $MOUNT $DMG || fail "couldn't mount the DMG"
codesign --verify --deep --strict $MOUNT/AgentBar.app
codesign --verify --strict $MOUNT/agentbar-run
[[ $(plutil -extract CFBundleVersion raw $MOUNT/AgentBar.app/Contents/Info.plist) == $BUILD ]] || fail "the app in the DMG isn't build $BUILD"
[[ $(plutil -extract AgentBarCommit raw $MOUNT/AgentBar.app/Contents/Info.plist) == $COMMIT${changes:+-changed} ]] || fail "the app in the DMG doesn't name its commit"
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

# The feed, signed like the DMG. Sparkle's own tool checks both signatures afterwards.
if [[ -z $DRY ]]; then
  step "Signing the update feed"
  feed=$WORK/feed
  mkdir $feed
  cp $DMG $feed/${FINAL:t}
  $SPARKLE_BIN/generate_appcast --maximum-deltas 0 --download-url-prefix ${FEED_URL%/*}/ -o $feed/${FEED_URL:t} $feed
  signature=$(sed -nE 's#.*sparkle:edSignature="([^"]+)".*#\1#p' $feed/${FEED_URL:t})
  [[ -n $signature ]] || fail "the feed has no signature for the DMG"
  $SPARKLE_BIN/sign_update --verify $feed/${FINAL:t} $signature || fail "the DMG's update signature doesn't verify"
  $SPARKLE_BIN/sign_update --verify $feed/${FEED_URL:t} || fail "the feed's signature doesn't verify"
  grep -q "<sparkle:version>$BUILD</sparkle:version>" $feed/${FEED_URL:t} || fail "the feed doesn't name build $BUILD"
  grep -qF "url=\"${FEED_URL%/*}/${FINAL:t}\"" $feed/${FEED_URL:t} || fail "the feed doesn't point to ${FEED_URL%/*}/${FINAL:t}"
  mv $feed $FEED
fi
SHA=$(shasum -a 256 $DMG | cut -d' ' -f1)
{
  print "version: $VERSION"
  print "build: $BUILD"
  print "commit: $COMMIT${changes:+, with uncommitted changes}"
  print "sha-256: $SHA"
  print "made: $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  [[ -z $DRY ]] || print "dry run: ad hoc signature, not notarized"
} >$WORK/record
# The record first: no finished DMG is without one.
mv $WORK/record $RECORD
mv $DMG $FINAL

print
[[ -z $DRY ]] || print "DRY RUN: ad hoc signature, not notarized. Don't share this one."
print "dmg:     $FINAL"
[[ -n $DRY ]] || print "feed:    $FEED"
print "record:  $RECORD"
print "build:   $BUILD"
print "commit:  ${COMMIT[1,7]}${changes:+, with uncommitted changes}"
print "sha-256: $SHA"
