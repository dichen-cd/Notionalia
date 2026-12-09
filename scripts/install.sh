#!/usr/bin/env bash
# Download, install or update Notionalia from GitHub Releases.
#
#   curl -fsSL https://raw.githubusercontent.com/dichen-cd/Notionalia/main/scripts/install.sh | bash
#   bash install.sh --version 0.1.0     # pin a release (default: latest)
#   bash install.sh --dry-run           # print the plan, download nothing
#   bash install.sh --uninstall
#
# Prebuilt releases are Apple silicon only. On an Intel Mac build from source:
#   git clone https://github.com/dichen-cd/Notionalia && cd Notionalia && ./scripts/build.sh
set -euo pipefail

REPO="dichen-cd/Notionalia"
APP="Notionalia.app"
DEST="/Applications/$APP"
VERSION=""
DRY_RUN=0
UNINSTALL=0
OPEN_AFTER=1

die() { printf 'notionalia: %s\n' "$*" >&2; exit 1; }
note() { printf '%s\n' "$*"; }

usage() {
  cat <<'TEXT'
Notionalia installer

  --version <x.y.z>  install a specific release (default: latest)
  --dry-run          show what would be downloaded and installed
  --uninstall        remove /Applications/Notionalia.app
  --no-open          do not launch the app after installing
  -h, --help         this text
TEXT
}

while [ $# -gt 0 ]; do
  case "$1" in
    --version) [ $# -ge 2 ] || die "--version needs a value"; VERSION="${2#v}"; shift 2 ;;
    --dry-run) DRY_RUN=1; shift ;;
    --uninstall) UNINSTALL=1; shift ;;
    --no-open) OPEN_AFTER=0; shift ;;
    -h|--help) usage; exit 0 ;;
    *) die "unknown option: $1" ;;
  esac
done

[ "$(uname -s)" = "Darwin" ] || die "Notionalia runs on macOS only"
[ "$(uname -m)" = "arm64" ] || die "prebuilt releases are Apple silicon only; build from source instead: https://github.com/$REPO#build-the-app-bundle"

quit_app() {
  osascript -e 'tell application "Notionalia" to quit' 2>/dev/null || true
  pkill -f "/Applications/$APP/Contents/MacOS/notionalia" 2>/dev/null || true
  sleep 1
}

if [ "$UNINSTALL" = 1 ]; then
  quit_app
  if [ -d "$DEST" ]; then
    rm -rf "$DEST"
    note "Removed $DEST"
  else
    note "$DEST is not installed"
  fi
  note "Settings and history stay in ~/Library/Application Support/Notionalia."
  exit 0
fi

# A checkout with a local build installs that instead of downloading: keeps
# `./scripts/install.sh` meaningful for contributors.
SCRIPT_DIR=""
if [ -n "${BASH_SOURCE[0]:-}" ] && [ -f "${BASH_SOURCE[0]}" ]; then
  SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
fi
LOCAL_APP=""
if [ -n "$SCRIPT_DIR" ] && [ -d "$SCRIPT_DIR/../dist/$APP" ]; then
  LOCAL_APP="$(cd "$SCRIPT_DIR/.." && pwd)/dist/$APP"
fi

[ -w /Applications ] || die "/Applications is not writable; run ./scripts/build.sh and drag the app there yourself"

if [ -n "$LOCAL_APP" ]; then
  URL=""
  SUMS_URL=""
  REMOTE_NAME=""
  note "Using the local build at $LOCAL_APP"
else
  if [ -n "$VERSION" ]; then
    REMOTE_NAME="Notionalia-$VERSION.zip"
    URL="https://github.com/$REPO/releases/download/v$VERSION/$REMOTE_NAME"
    SUMS_URL="https://github.com/$REPO/releases/download/v$VERSION/SHA256SUMS"
  else
    REMOTE_NAME="Notionalia.zip"
    URL="https://github.com/$REPO/releases/latest/download/$REMOTE_NAME"
    SUMS_URL="https://github.com/$REPO/releases/latest/download/SHA256SUMS"
  fi
  note "Downloading ${VERSION:-latest} from GitHub Releases"
fi

if [ "$DRY_RUN" = 1 ]; then
  [ -n "$URL" ] && note "  url:    $URL"
  [ -n "$SUMS_URL" ] && note "  sums:   $SUMS_URL"
  note "  target: $DEST"
  note "  skip install when the binary hash matches the installed app"
  exit 0
fi

WORK="$(mktemp -d "${TMPDIR:-/tmp}/notionalia-install.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT

if [ -n "$LOCAL_APP" ]; then
  SOURCE="$LOCAL_APP"
else
  ZIP="$WORK/$REMOTE_NAME"
  curl -fsSL --retry 2 -o "$ZIP" "$URL" || die "download failed: $URL"

  curl -fsSL --retry 2 -o "$WORK/SHA256SUMS" "$SUMS_URL" || die "checksum download failed: $SUMS_URL"
  EXPECTED="$(awk -v name="$REMOTE_NAME" '$2 == name { print $1 }' "$WORK/SHA256SUMS")"
  [ -n "$EXPECTED" ] || die "no checksum for $REMOTE_NAME in SHA256SUMS"
  ACTUAL="$(shasum -a 256 "$ZIP" | awk '{ print $1 }')"
  [ "$EXPECTED" = "$ACTUAL" ] || die "checksum mismatch for $REMOTE_NAME"

  ditto -x -k "$ZIP" "$WORK/unpacked" || die "could not unzip $REMOTE_NAME"
  SOURCE="$WORK/unpacked/$APP"
  [ -d "$SOURCE" ] || die "$REMOTE_NAME does not contain $APP"
fi

NEW_HASH="$(shasum -a 256 "$SOURCE/Contents/MacOS/notionalia" | awk '{ print $1 }')"
OLD_HASH=""
if [ -f "$DEST/Contents/MacOS/notionalia" ]; then
  OLD_HASH="$(shasum -a 256 "$DEST/Contents/MacOS/notionalia" | awk '{ print $1 }')"
fi

if [ "$NEW_HASH" = "$OLD_HASH" ]; then
  note "Already up to date: $(defaults read "$DEST/Contents/Info.plist" CFBundleShortVersionString 2>/dev/null || echo installed)"
  note "Replacing the bundle would ask for Accessibility again, so nothing was changed."
  exit 0
fi

quit_app
rm -rf "$DEST"
ditto "$SOURCE" "$DEST"
xattr -dr com.apple.quarantine "$DEST" 2>/dev/null || true

INSTALLED="$(defaults read "$DEST/Contents/Info.plist" CFBundleShortVersionString 2>/dev/null || echo "unknown")"
note "Installed Notionalia $INSTALLED to $DEST"

cat <<'TEXT'

Next:
  1. Grant Accessibility in System Settings → Privacy & Security → Accessibility.
     macOS treats every build as a new app, so an update needs the grant again.
  2. Keep `opencode serve` running with the Notion MCP server configured
     (`opencode mcp auth notion` or the TUI /mcps flow).
  3. Click the Notionalia mark in the menu bar, or press ⌥Space while Notion is
     in front. If a menu bar manager hides new items, ⌘-drag it into view.

Run `notionalia --doctor` from the app bundle if something does not connect:
  /Applications/Notionalia.app/Contents/MacOS/notionalia --doctor
TEXT

open "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility" 2>/dev/null || true
if [ "$OPEN_AFTER" = 1 ]; then
  open "$DEST"
fi
