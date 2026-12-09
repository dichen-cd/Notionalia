#!/usr/bin/env bash
# Regenerate docs/panel.png (README screenshot) from the real panel views.
#
#   ./scripts/demo-shot.sh              # writes docs/panel.png
#   ./scripts/demo-shot.sh out/foo.png  # or an explicit path
#
# The content is canned: no Notion reads, no model calls, nothing personal in
# the image. A panel flashes on screen for about two seconds because WebKit only
# renders inside a visible window; that is also the only permission-free way to
# capture it (no Screen Recording prompt).
set -euo pipefail
cd "$(dirname "$0")/.."

OUTPUT="${1:-docs/panel.png}"
mkdir -p "$(dirname "$OUTPUT")"

swift build >/dev/null
.build/debug/notionalia --demo-shot "$OUTPUT"

if [ ! -s "$OUTPUT" ]; then
  echo "demo-shot: $OUTPUT was not written" >&2
  exit 1
fi
