#!/bin/bash
# Makes a release of Agent Buddy, which copies already installed find (once a
# day, or with Check Now) and can install by themselves.
#   scripts/release.sh 1.1.0             sets the version (and the build number one up) in Support/Info.plist,
#                                        then makes build/AgentBuddy-1.1.0.dmg and build/AgentBuddy-1.1.0.dmg.sha256
#   scripts/release.sh 1.1.0 --publish   then publishes both as the GitHub release v1.1.0 (with gh), its notes
#                                        from build/notes-1.1.0.md if you wrote one, else GitHub's own
#
# An edition (Support/Info.plist's AgentBuddyEdition, such as the phone branch's
# "Phone") names its files AgentBuddy-<Edition>-<version>.dmg, and copies of it
# install only those. It releases the version the plain one did: run it with
# that version, and --publish adds its files to that release.
#
# Copies check a new version before installing it: it must be signed by the same
# developer team as they are. So build releases on the Mac that holds your
# Developer ID certificate — scripts/build-app.sh signs with it, and
# scripts/make-dmg.sh then has Apple notarize what it signed, which is what lets
# anyone else's Mac open Agent Buddy without a detour through System Settings.
# A copy signed by another team isn't installed by the copies already out there,
# and their users are sent to the release's page instead.
set -euo pipefail

VERSION="${1:-}"
PUBLISH=0
if [ "${2:-}" = "--publish" ]; then
  PUBLISH=1
elif [ -n "${2:-}" ]; then
  echo "unknown option: $2" >&2
  exit 2
fi
if ! [[ "$VERSION" =~ ^[0-9]+(\.[0-9]+){1,2}$ ]]; then
  echo "usage: scripts/release.sh X.Y.Z [--publish]" >&2
  exit 2
fi

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"
PLIST="$ROOT/Support/Info.plist"
BUDDY=/usr/libexec/PlistBuddy
CURRENT="$("$BUDDY" -c "Print :CFBundleShortVersionString" "$PLIST")"
EDITION="$("$BUDDY" -c "Print :AgentBuddyEdition" "$PLIST" 2>/dev/null || true)"
if [ -n "$EDITION" ] && [ "$CURRENT" = "$VERSION" ]; then
  # An edition, at the version the plain one released.
  echo "Agent Buddy $EDITION $VERSION (build $("$BUDDY" -c "Print :CFBundleVersion" "$PLIST"))"
elif [ "$CURRENT" = "$VERSION" ] || [ "$(printf '%s\n%s\n' "$CURRENT" "$VERSION" | sort -V | tail -1)" != "$VERSION" ]; then
  echo "$VERSION isn't after $CURRENT, the version now" >&2
  exit 2
else
  BUILD=$(( $("$BUDDY" -c "Print :CFBundleVersion" "$PLIST") + 1 ))
  "$BUDDY" -c "Set :CFBundleShortVersionString $VERSION" "$PLIST"
  "$BUDDY" -c "Set :CFBundleVersion $BUILD" "$PLIST"
  echo "Agent Buddy ${EDITION:+$EDITION }$VERSION (build $BUILD)"
fi

"$ROOT/scripts/make-dmg.sh"
# An edition's files have its name: copies of it install only those, the plain one's only its own.
DMG="AgentBuddy-${EDITION:+$EDITION-}$VERSION.dmg"
(cd "$ROOT/build" && shasum -a 256 "$DMG" > "$DMG.sha256")
TEAM="$(codesign -dv "$ROOT/build/Agent Buddy.app" 2>&1 | awk -F= '/^TeamIdentifier/ {print $2}')"
if [ -z "$TEAM" ] || [ "$TEAM" = "not set" ]; then
  echo "warning: the app isn't signed by a developer team: copies already installed won't install it by themselves" >&2
fi
if ! xcrun stapler validate "$ROOT/build/$DMG" >/dev/null 2>&1; then
  echo "warning: Apple hasn't notarized this image, so a Mac that downloads it blocks the first open" >&2
fi
echo "Made build/$DMG and build/$DMG.sha256 (signed by team ${TEAM:-none})"

if [ "$PUBLISH" = 1 ]; then
  NOTES="$ROOT/build/notes-$VERSION.md"
  if gh release view "v$VERSION" >/dev/null 2>&1; then
    # Released already (the plain one, or an edition): its files join it.
    gh release upload "v$VERSION" "$ROOT/build/$DMG" "$ROOT/build/$DMG.sha256" --clobber
  elif [ -f "$NOTES" ]; then
    gh release create "v$VERSION" "$ROOT/build/$DMG" "$ROOT/build/$DMG.sha256" --title "Agent Buddy $VERSION" --notes-file "$NOTES"
  else
    gh release create "v$VERSION" "$ROOT/build/$DMG" "$ROOT/build/$DMG.sha256" --title "Agent Buddy $VERSION" --generate-notes
  fi
  echo "Published v$VERSION: copies of Agent Buddy will see it within a day (or at once with Check Now)."
else
  echo "To publish: scripts/release.sh $VERSION --publish (or upload both files to a GitHub release v$VERSION yourself)."
fi
