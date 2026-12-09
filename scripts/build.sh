#!/usr/bin/env bash
# Build Notionalia from source and install it to /Applications.
#
#   ./scripts/build.sh                # release build, install, launch
#   ./scripts/build.sh --no-install   # only produce dist/Notionalia.app
set -euo pipefail
cd "$(dirname "$0")/.."

DEST="/Applications/Notionalia.app"
INSTALL=1

for argument in "$@"; do
  case "$argument" in
    --no-install) INSTALL=0 ;;
    -h|--help)
      sed -n '2,5p' "$0" | sed 's/^# \{0,1\}//'
      exit 0
      ;;
    *) echo "unknown option: $argument" >&2; exit 2 ;;
  esac
done

./scripts/package.sh

if [ "$INSTALL" = 0 ]; then
  echo
  echo "Built dist/Notionalia.app (not installed)."
  exit 0
fi

# Quit a running copy first: replacing the bundle under a live process leaves
# it running the old binary.
osascript -e 'tell application "Notionalia" to quit' 2>/dev/null || true
pkill -f "/Applications/Notionalia.app/Contents/MacOS/notionalia" 2>/dev/null || true
sleep 1

rm -rf "$DEST"
ditto "dist/Notionalia.app" "$DEST"
xattr -dr com.apple.quarantine "$DEST" 2>/dev/null || true
open "$DEST"

cat <<'TEXT'

Installed /Applications/Notionalia.app

Notionalia is a menu bar app (no Dock icon). Click the Notionalia mark in the menu bar for:
  Show Panel · Pin · Settings… · Accessibility · Config · Diagnostics… · Quit

If you are running the development build, quit it before using the installed app
(only one instance can register the hotkey).

Accessibility: grant Notionalia access in System Settings → Privacy & Security →
Accessibility the first time you use it, and again after each rebuild (the
ad-hoc signature changes).
TEXT
