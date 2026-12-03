#!/bin/zsh
# Puts a finished release's DMG and signed feed into a website folder. It uploads nothing: deploying
# that folder is a separate, manual step.
#
#   scripts/stage-update.sh <version> <site folder>
#   scripts/stage-update.sh --live <version>    after the deploy: is what's served what was signed?
#
# The files go under the site at the feed address's own path.
set -euo pipefail
ROOT=${0:A:h:h}
fail() { print -u2 "stage-update.sh: $*"; exit 1 }

URL=${AGENTBAR_FEED_URL:-$(sed -n 1p $ROOT/.update-feed 2>/dev/null | tr -d '[:space:]')}
[[ $URL == https://?*/?*.xml ]] || fail "set AGENTBAR_FEED_URL or .update-feed"
LIVE=
if [[ ${1:-} == --live ]]; then LIVE=1; shift; fi
VERSION=${1:-}
[[ $VERSION =~ '^[0-9]+(\.[0-9]+)*$' ]] || fail "which version?"
FEED=$ROOT/.build/dist/feed-$VERSION
XML=${URL:t} DMG=AgentBar-$VERSION.dmg
[[ -s $FEED/$XML && -s $FEED/$DMG ]] || fail "no finished release in $FEED"
extra=(${(f)"$(ls -A $FEED | grep -vxF -e $XML -e $DMG || true)"})
(( $#extra == 0 )) || fail "unexpected files in $FEED: $extra"
cmp -s $FEED/$DMG $ROOT/.build/dist/$DMG || fail "$FEED/$DMG isn't the released DMG"

if [[ -n $LIVE ]]; then
  tmp=$(mktemp -d)
  trap 'rm -rf $tmp' EXIT
  for f in $XML $DMG; do
    curl -fsSL -m 120 -o $tmp/$f ${URL%/*}/$f || fail "couldn't fetch ${URL%/*}/$f"
    cmp -s $tmp/$f $FEED/$f || fail "${URL%/*}/$f isn't the file that was signed"
  done
  # A feed that browsers or the network may keep would hide the next release.
  age=$(curl -fsSIL -m 30 $URL | tr -d '\r' | sed -nE 's/^cache-control:.*max-age=([0-9]+).*/\1/Ip' | tail -1)
  [[ -n $age && $age -le 300 ]] || fail "the feed may be cached for ${age:-an unknown number of} seconds; 300 at most"
  print "live: version $VERSION, as signed"
  exit 0
fi

SITE=${2:-}
[[ -d $SITE ]] || fail "no site folder: $SITE"
under=${URL#https://*/}
dest=$SITE/${under%/*}
[[ ${under%/*} != $under ]] || dest=$SITE
mkdir -p $dest
# The DMG first, so the feed never names a file that isn't there.
cp $FEED/$DMG $dest/
cp $FEED/$XML $dest/
print "staged $VERSION in $dest"
