#!/bin/bash
# Builds Agent Buddy.app into ./build.
#   scripts/build-app.sh              build only, for this Mac's kind of processor
#   scripts/build-app.sh --install    build, copy to /Applications (or ~/Applications) and (re)start it
#   scripts/build-app.sh --universal  for Apple silicon and Intel Macs both (as the disk image is)
set -euo pipefail

INSTALL=0
ARCHS=()
for argument in "$@"; do
  case "$argument" in
    --install) INSTALL=1 ;;
    --universal) ARCHS=(--arch arm64 --arch x86_64) ;;
    *) echo "unknown option: $argument" >&2; exit 2 ;;
  esac
done

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

# (An empty array can't be expanded under set -u in macOS's bash 3.2: hence the +.)
swift build -c release ${ARCHS[@]+"${ARCHS[@]}"} --product AgentBuddy
BIN_DIR="$(swift build -c release ${ARCHS[@]+"${ARCHS[@]}"} --show-bin-path)"

if [ ! -f Support/AppIcon.icns ]; then
  swift scripts/make-icon.swift Support/AppIcon.icns || echo "warning: couldn't draw the icon; building without it"
fi

APP="$ROOT/build/Agent Buddy.app"
rm -rf "$APP" "$ROOT/build/HeadShow.app"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN_DIR/AgentBuddy" "$APP/Contents/MacOS/AgentBuddy"
cp Support/Info.plist "$APP/Contents/Info.plist"
if [ -f Support/AppIcon.icns ]; then
  cp Support/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
fi
# The page that draws agents' answers (KaTeX, marked, highlight.js), as SwiftPM bundled it.
for bundle in "$BIN_DIR"/*.bundle; do
  [ -d "$bundle" ] && ditto "$bundle" "$APP/Contents/Resources/$(basename "$bundle")"
done
# Agent Buddy's VS Code extension, for Settings to install.
"$ROOT/scripts/make-vscode-extension.sh" "$APP/Contents/Resources/agent-buddy-selection.vsix" >/dev/null
# Signed with a certificate of yours when there is one: macOS then knows each new
# build as the same app, and keeps what you allowed it (Accessibility, Automation).
# The one it looks for first, then the other:
#   Developer ID Application  a paid Apple Developer account's, and the only kind
#                             Apple notarizes (scripts/make-dmg.sh), so it's what
#                             releases are signed with: any Mac opens them.
#   Apple Development         a free Apple ID's, which Xcode makes: this Mac only.
# Else ad hoc, which macOS takes for a new app after each build. Set
# AGENTBUDDY_SIGN_IDENTITY to a certificate's full name to choose it yourself.
#
# Signed with either certificate, the app runs under the hardened runtime, as
# notarizing asks: Support/AgentBuddy.entitlements lets back in the two things
# Agent Buddy needs of it. Ad hoc it doesn't, there being nothing to notarize.
ENTITLEMENTS="$ROOT/Support/AgentBuddy.entitlements"
if [ -n "${AGENTBUDDY_SIGN_IDENTITY:-}" ]; then
  IDENTITY="$AGENTBUDDY_SIGN_IDENTITY"
  KIND="the certificate you chose"
else
  CERTIFICATES="$(security find-identity -v -p codesigning 2>/dev/null || true)"
  IDENTITY="$(printf '%s\n' "$CERTIFICATES" | awk -F'"' '/Developer ID Application/ {print $2; exit}')"
  KIND="your Developer ID certificate"
  if [ -z "$IDENTITY" ]; then
    IDENTITY="$(printf '%s\n' "$CERTIFICATES" | awk -F'"' '/Apple Development/ {print $2; exit}')"
    KIND="your Apple Development certificate"
  fi
fi
SIGN=(--force --options runtime --entitlements "$ENTITLEMENTS")
# Apple's notary service takes no signature without a timestamp of its own from Apple.
case "$IDENTITY" in "Developer ID Application"*) SIGN+=(--timestamp) ;; esac
if [ -n "$IDENTITY" ] && WENTWRONG="$(codesign "${SIGN[@]}" --sign "$IDENTITY" "$APP" 2>&1)"; then
  echo "Signed with $KIND"
else
  if [ -n "$IDENTITY" ]; then
    echo "warning: couldn't sign with $KIND, so ad hoc instead: ${WENTWRONG:-}" >&2
  fi
  codesign --force --deep --sign - "$APP"
fi
echo "Built $APP"

if [ "$INSTALL" = 1 ]; then
  # The Applications folder, where Finder, Launchpad and Spotlight look; ~/Applications if it can't be written.
  DEST="/Applications"
  [ -w "$DEST" ] || DEST="$HOME/Applications"
  mkdir -p "$DEST"
  # Agent Buddy was called HeadShow: quit and remove that copy, so reminders
  # don't come twice. Its settings stay, and Agent Buddy copies them on first launch.
  for id in io.github.homoy.agentbuddy io.github.homoy.headshow; do
    osascript -e "tell application id \"$id\" to quit" >/dev/null 2>&1 || true
  done
  sleep 1
  # Only the copies being replaced (Agent Buddy Preview runs the same program, and stays).
  pkill -f "/Applications/Agent Buddy.app/Contents/MacOS/AgentBuddy" >/dev/null 2>&1 || true
  pkill -x HeadShow >/dev/null 2>&1 || true
  rm -rf "$DEST/Agent Buddy.app" "$DEST/HeadShow.app"
  # One copy only: one installed before in ~/Applications goes, so Spotlight and Launchpad show one.
  if [ "$DEST" != "$HOME/Applications" ]; then
    rm -rf "$HOME/Applications/Agent Buddy.app" "$HOME/Applications/HeadShow.app"
  fi
  cp -R "$APP" "$DEST/"
  open "$DEST/Agent Buddy.app"
  echo "Installed and started $DEST/Agent Buddy.app"
fi
