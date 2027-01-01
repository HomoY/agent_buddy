#!/bin/bash
# Packs Agent Buddy.app into a disk image to install from: open it, then drag
# Agent Buddy onto Applications.
#   scripts/make-dmg.sh                  builds the app, then build/AgentBuddy-<version>.dmg
#                                        (an edition's, as Support/Info.plist's AgentBuddyEdition
#                                        names it: build/AgentBuddy-<Edition>-<version>.dmg)
#   scripts/make-dmg.sh --skip-notarize  without asking Apple, for an image only this Mac opens
#
# Signed with your Developer ID certificate (scripts/build-app.sh signs with it
# when you have one, a paid Apple Developer account's), the app and the image go
# to Apple's notary service, which checks them over and says they carry nothing
# harmful. Apple's answer is then stapled into both, so the Mac that opens them
# needn't ask: Agent Buddy opens at the first double-click, anywhere, even offline.
#
# Notarizing needs credentials saved once, in your keychain, under the name
# "Agent Buddy" (AGENTBUDDY_NOTARY_PROFILE names another):
#
#   xcrun notarytool store-credentials "Agent Buddy" \
#     --apple-id <the Apple ID of your developer account> \
#     --team-id <its Team ID, as `security find-identity -v -p codesigning` shows> \
#     --password <an app-specific password, made at appleid.apple.com>
#
# Signed any other way (an Apple Development certificate, or ad hoc) there's
# nothing Apple will notarize: the image is still made, but a Mac that downloaded
# it blocks the first open, and its owner has to go to System Settings › Privacy
# & Security › Open Anyway (right-click › Open on macOS 13–14).
set -euo pipefail

NOTARIZE=1
for argument in "$@"; do
  case "$argument" in
    --skip-notarize) NOTARIZE=0 ;;
    *) echo "unknown option: $argument" >&2; exit 2 ;;
  esac
done

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

# For Apple silicon and Intel Macs both.
"$ROOT/scripts/build-app.sh" --universal
APP="$ROOT/build/Agent Buddy.app"
VERSION="$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" "$APP/Contents/Info.plist")"
EDITION="$(/usr/libexec/PlistBuddy -c "Print :AgentBuddyEdition" "$APP/Contents/Info.plist" 2>/dev/null || true)"
DMG="$ROOT/build/AgentBuddy-${EDITION:+$EDITION-}$VERSION.dmg"

# The certificate the app was just signed with, so the image is signed with that
# one too — and so nothing is sent to Apple that Apple would only turn down.
# (Read whole before it's looked through: codesign writes its lines one by one,
# and is killed by the pipe closing early if something stops reading midway.)
SIGNATURE="$(codesign -dvv "$APP" 2>&1 || true)"
IDENTITY="$(printf '%s\n' "$SIGNATURE" | awk -F= '/^Authority=Developer ID Application/ {print $2; exit}')"
PROFILE="${AGENTBUDDY_NOTARY_PROFILE:-Agent Buddy}"
if [ -z "$IDENTITY" ] && [ "$NOTARIZE" = 1 ]; then
  echo "warning: the app has no Developer ID signature, so Apple can't notarize it; a Mac that" >&2
  echo "         downloads this image will block the first open (see the top of this script)." >&2
  NOTARIZE=0
fi

# Sent to Apple, which answers within a few minutes, and then written into the
# file itself. Shows what Apple said of a submission it turned down.
notarize() {
  local sent="$1" staple="$2" said id
  echo "Notarizing $(basename "$staple") — Apple usually answers within a few minutes…"
  said="$(xcrun notarytool submit "$sent" --keychain-profile "$PROFILE" --wait 2>&1)" || true
  printf '%s\n' "$said" | sed 's/^/  /'
  case "$said" in *"status: Accepted"*) : ;; *)
    echo "Apple didn't accept $(basename "$staple"): it wasn't stapled." >&2
    case "$said" in
      *"Keychain password item"*|*"profile"*"not"*|*"credentials"*)
        echo "Save your credentials first, as the top of this script shows." >&2 ;;
    esac
    id="$(printf '%s\n' "$said" | awk '/^  id:/ {print $2; exit}')"
    if [ -n "$id" ]; then
      echo "What Apple found:" >&2
      xcrun notarytool log "$id" --keychain-profile "$PROFILE" 2>&1 | sed 's/^/  /' >&2 || true
    fi
    exit 1 ;;
  esac
  xcrun stapler staple "$staple"
}

WORK="$(mktemp -d)"
MOUNT="$WORK/mount"
cleanup() {
  if [ -d "$MOUNT" ]; then
    hdiutil detach "$MOUNT" -quiet >/dev/null 2>&1 || true
  fi
  rm -rf "$WORK"
}
trap cleanup EXIT

# The app itself first, before it goes into the image: Apple takes it zipped (it
# won't take a bare bundle), but its answer is stapled to the app, so the copy
# dragged out onto Applications carries it.
if [ "$NOTARIZE" = 1 ]; then
  ditto -c -k --keepParent "$APP" "$WORK/app.zip"
  notarize "$WORK/app.zip" "$APP"
  codesign --verify --strict "$APP"
fi

# What the window shows: the app, and Applications to drag it onto.
STAGE="$WORK/stage"
mkdir -p "$STAGE"
ditto "$APP" "$STAGE/Agent Buddy.app"
ln -s /Applications "$STAGE/Applications"

# Made writable first, to give the disk Agent Buddy's icon (without Finder),
# then compressed and read-only.
hdiutil create -quiet -volname "Agent Buddy" -srcfolder "$STAGE" -fs HFS+ -format UDRW -ov "$WORK/rw.dmg"
mkdir -p "$MOUNT"
hdiutil attach "$WORK/rw.dmg" -quiet -nobrowse -noverify -noautoopen -mountpoint "$MOUNT"
if [ -f "$APP/Contents/Resources/AppIcon.icns" ] && SETFILE="$(xcrun -f SetFile 2>/dev/null)"; then
  cp "$APP/Contents/Resources/AppIcon.icns" "$MOUNT/.VolumeIcon.icns"
  "$SETFILE" -a C "$MOUNT"
fi
hdiutil detach "$MOUNT" -quiet
rm -f "$DMG"
hdiutil convert "$WORK/rw.dmg" -quiet -format UDZO -imagekey zlib-level=9 -o "$DMG"
hdiutil verify -quiet "$DMG"

# And the image, so it too is known to be yours and unchanged since you made it.
if [ "$NOTARIZE" = 1 ]; then
  codesign --force --timestamp --sign "$IDENTITY" "$DMG"
  notarize "$DMG" "$DMG"
  xcrun stapler validate "$DMG" >/dev/null
fi

echo "Made $DMG ($(du -h "$DMG" | cut -f1 | tr -d ' '))"
if [ "$NOTARIZE" = 1 ]; then
  echo "Notarized by Apple and stapled: it opens on any Mac, at the first double-click."
fi
