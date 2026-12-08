#!/usr/bin/env bash
# Installs the packaged app into /Applications. Use --uninstall to remove it.
set -euo pipefail
cd "$(dirname "$0")/.."
DEST="/Applications/Notionalia.app"

if [ "${1:-}" = "--uninstall" ]; then
  osascript -e 'tell application "Notionalia" to quit' 2>/dev/null || true
  rm -rf "$DEST"
  echo "Removed $DEST"
  exit 0
fi

if [ ! -d "dist/Notionalia.app" ]; then
  ./scripts/package.sh
fi
# Quit a running copy first: replacing the bundle under a live process leaves
# it running the old binary.
osascript -e 'tell application "Notionalia" to quit' 2>/dev/null || true
sleep 1
rm -rf "$DEST"
cp -R "dist/Notionalia.app" "$DEST"
xattr -dr com.apple.quarantine "$DEST" 2>/dev/null || true
open "$DEST"

cat <<'TEXT'
Installed /Applications/Notionalia.app

Notionalia is a menu bar app (no Dock icon). Click the Notionalia mark in the menu bar for:
  Show Panel · Pin · Settings… · Accessibility · Config · Quit

If you are running the development build, quit it before using the installed app
(only one instance can register the hotkey).

Accessibility: grant Notionalia access in System Settings → Privacy & Security →
Accessibility the first time you use it.
TEXT
