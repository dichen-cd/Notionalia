#!/usr/bin/env bash
# Regenerate README screenshots from the real panel and Canvas views.
#
#   ./scripts/demo-shot.sh              # writes docs/panel.png, docs/canvas.png, docs/canvas-hero.png
#   ./scripts/demo-shot.sh out/foo.png  # or a single explicit panel screenshot path
#
# The content is canned: no Notion reads, no model calls, nothing personal in
# the image. A panel flashes on screen briefly because WebKit only renders
# inside a visible window; that is also the only permission-free way to capture
# it (no Screen Recording prompt).
set -euo pipefail
cd "$(dirname "$0")/.."

swift build >/dev/null

if [ "${1:-}" != "" ]; then
  OUTPUT="$1"
  mkdir -p "$(dirname "$OUTPUT")"
  .build/debug/notionalia --demo-shot "$OUTPUT"
  [ -s "$OUTPUT" ] || { echo "demo-shot: $OUTPUT was not written" >&2; exit 1; }
  exit 0
fi

mkdir -p docs
.build/debug/notionalia --demo-shot docs/panel.png
.build/debug/notionalia --demo-shot-canvas docs/canvas.png
.build/debug/notionalia --demo-shot-hero docs/canvas-hero.png

for f in docs/panel.png docs/canvas.png docs/canvas-hero.png; do
  if [ ! -s "$f" ]; then
    echo "demo-shot: $f was not written" >&2
    exit 1
  fi
done
