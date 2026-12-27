# Notionalia — agent / developer notes

The product README is [README.md](README.md). This file keeps implementation
notes for coding agents: architecture decisions, measured results, milestone
history and known limits. Everything users see — bundle, paths, executables,
menu bar — is **Notionalia**; only the `SidecarCore`/`SidecarApp` module names
keep the old spelling. Settings/history migrate from the pre-rename
`OpenCodeSidecar` folder on first launch.

A macOS floating panel that reads the current Notion page and talks to a local
`opencode serve`. Perception (M1), the panel shell (M2), streaming Q&A (M3),
sessions/history and MCP writes (M4/M5), the Notion-flat restyle and stability
work (M6/M6.5), `@` attachments (M7), local packaging (M9) and the write-guard
hardening are in place; write diffs/undo (M8) and change cards are not. CI is a
deliberate non-goal; see [Non-goals](#non-goals).

```
Sources/
  SidecarCore/      read-only notion.db access, renderer, AX, selection, identity,
                    placement math, panel memory, hotkey parsing, write-guard policy
  NotionaliaProbe/  CLI that exercises perception and prints JSON
  NotionaliaChat/   headless chat harness (SSE, one turn, cleanup)
  SidecarApp/       the app: floating NSPanel, hotkey, follow/visibility, self-check
  SidecarChecks/    dependency-free assertions (the CLT toolchain has no XCTest)
scripts/
  verify.sh         acceptance runner (core checks, live streaming, optional page checks)
  fake-opencode.py  deterministic fake server for UI tests (no model quota)
  package.sh        builds dist/Notionalia.app
  build.sh          package + install to /Applications (local development)
  install.sh        download, verify and install/update from GitHub Releases
  demo-shot.sh      regenerate docs/panel.png with canned content (no Notion reads)
```

## Build

```bash
swift build
```

Swift 6.4 / macOS 14+. No external dependencies: SQLite comes from the system.

## Run

```bash
# full probe against the frontmost Notion window
.build/debug/notionalia-probe

# pretend the window title is X (works with the screen locked)
.build/debug/notionalia-probe --title "Example page | Private - you@example.com"

# render one page by ID
.build/debug/notionalia-probe --page-id 11111111-1111-1111-1111-111111111111 --no-selection

# offline block-resolution test (no clipboard)
.build/debug/notionalia-probe --page-id <id> \
  --selection-text "A sentence copied from that page"

# what does Notion expose to Accessibility?
.build/debug/notionalia-probe --dump-ax

# all cached page titles
.build/debug/notionalia-probe --dictionary

# run all acceptance checks (live page checks skip without the env vars)
./scripts/verify.sh

# add the page-level checks (identity, render, block matching, concurrency)
NOTIONALIA_PAGE_ID=<page-uuid> \
NOTIONALIA_PAGE_TITLE="<page title>" \
NOTIONALIA_EXACT_TEXT="<a sentence copied verbatim>" \
NOTIONALIA_PARTIAL_TEXT="<a fragment of another sentence>" \
./scripts/verify.sh

# headless panel layout check (works while the screen is locked)
.build/debug/notionalia --self-check

# one-shot health check: guard, OpenCode, MCP, notion.db, Accessibility
.build/debug/notionalia --doctor

# regenerate the README screenshot (opens a panel for ~2s, no permissions)
./scripts/demo-shot.sh

# run the app (menu-bar item; no Dock icon)
.build/debug/notionalia
```

Flags: `--pid`, `--title`, `--page-id`, `--selection-text`, `--no-selection`,
`--no-viewport`, `--no-document`, `--no-restore`, `--compact`, `--dump-ax`,
`--trust`, `--activate`, `--dictionary`.

## What the probe returns

```json
{
  "target":   { "pid": 26580, "frontmost": true },
  "identity": { "pageID": "…", "title": "…", "source": "db-title", "confidence": "high" },
  "document": { "markdown": "# …", "chars": 1343, "blockCount": 28 },
  "viewport": { "text": "…", "source": "ax-textarea" },
  "selection":{ "text": "…", "kind": "selection" },
  "block":    { "blockID": "…", "confidence": "high", "matchedBy": "exact-block" },
  "timings":  { "blockStore": 190, "document": 0.6 }
}
```

`timings` is milliseconds.

## Perception rules (implemented)

| Concern | Decision |
|---|---|
| Identity | Real-time `AXWebArea.AXURL` (including `?p=` side/center peek, full-page databases, `#blockID` anchors, and slugged/query URLs) → `notion.db` title/collection index → `virtual-state.json` tab title match (handles dynamic `@Today`/`@Yesterday` date titles and uncached pages) → relative-date fallback. `SidecarApp` enables `AXManualAccessibility` on Notion and auto-reloads `notion.db` when the DB or WAL changes on disk. |
| `notion.db` | Always `mode=ro` + `PRAGMA query_only=1` + `busy_timeout=2000`. |
| Cache boundary | Pages never opened locally have no children. Rendering returns what exists; it does not invent content. |
| Mention `‣` | Decoded (page / user / date / equation); unknown refs become `⟦ref⟧`, never a bare `‣`. |
| Selection | Clipboard capture with full pasteboard snapshot + restore, tagged `org.nspasteboard.TransientType`. |
| Paste noise | Notion's own ⌘C is still recorded by clipboard managers. One extra history entry per capture; this cannot be removed from our side. |
| Frontmost | Selection is only captured when Notion is already frontmost. The probe never activates Notion unless `--activate` is passed (test only). |
| Block matching | Page-scoped descendant search first (fast, avoids cross-page ambiguity, supports multi-block selections), with SQLite `instr()` global fallback; passive read-only AX focus/selection and hotkey capture (even while the panel is already visible) update the footer `BLOCK` ID immediately. |

## Write guard (M1 finding)

MCP tools are **not** individually permission-gated by default: OpenCode wraps
them in Code Mode, so the agent calls `execute` → `tools.notion["notion-update-page"](…)`
and the permission system only sees `execute`. A `plan` agent therefore still
writes to Notion with no card.

Notionalia makes the gate real by writing its own workspace a project config
(`WorkspaceGuard.swift`, installed to `~/.local/state/notionalia/workspace/opencode.jsonc`):

- `mcp.servers.<mcpServer>.codemode = false` exposes the tools as first-class
  functions named `<server>_<tool>` (e.g. `notion_notion-update-page`).
- the bundled agent sets `<server>_* → ask`.

`mcpServer` in `config.json` (default `notion`) feeds the guard content, the
session rules and `NotionToolPolicy`, so a renamed server stays covered.

Read-only is enforced twice. The session ruleset denies `<server>_*` and also
`execute`, `bash`, `edit`, `write`, `patch` — the tools that could reach Notion
around the prefix (Code Mode) or the local machine. That keeps the lock even if
the guard file is edited, at the cost of failing closed: with Code Mode back on,
Notion reads break instead of writes slipping through. The panel validates the
guard at launch (`WorkspaceGuardRules.issues`) and offers a repair that keeps a
timestamped backup; `--doctor` reports the same state.

Verified end-to-end: a write raises `permission.asked` with
`action = notion_notion-update-page` and structured `metadata.input`; replying
`reject` ends the call with `permission.rejected` and nothing is written.
Replying `always` saves the permission project-wide (used to bless reads).
Input-schema validation runs before the permission check, so malformed calls
never reach the guard.

The panel acts as the broker: read tools (`search|fetch|get|list|query|…`) are
answered automatically, write tools are denied in Read-only mode and shown as a
card in Write mode.

## Panel shell (M2)

| Concern | Behaviour |
|---|---|
| Window | Borderless `NSPanel`, `nonactivatingPanel`, `level = .floating`, joins all spaces, no Dock icon. |
| Placement | Right of the Notion window, 12pt gap, 440pt wide, 75% of window height. No room → sits just inside the right edge at 97% opacity. |
| Follow | `AXWindowObserver` (window move/resize + focus) plus a 120ms timer fallback; frames only applied when the delta exceeds 0.5pt, so there is no jitter. |
| Visibility | Notion activates → show; another app activates → fade out, unless pinned or the panel is still the key window with the composer focused (typing). A follow-tick fallback also checks the real frontmost app (activation notifications are not posted when the frontmost app does not change), skipping while the panel or one of its popovers is key, so a hotkey-opened panel over Chrome is not dismissed. |
| Focus | The panel takes key focus without activating the app, so `⌥Space` over Chrome never pulls Notion to the front. |
| Hotkey | Carbon `RegisterEventHotKey` (no Input Monitoring permission). Configured by `hotkey` in `config.json`; restart to apply. |
| Drag/resize | Header drags the panel; both 8pt vertical edges resize between 360 and 720pt (left drag keeps the right edge anchored, right drag keeps the left), and the 8pt top/bottom strips resize the height (top keeps the bottom edge anchored, bottom keeps the top), clamped to `minHeight` and the screen height minus 24pt. The horizontal strips stop 8pt short of the vertical ones so a corner always resizes the width. The window owns the width: the panel sits in a passive host view and is pinned to it, so a wide subview is compressed instead of widening the content. Both offenders so far were hidden full-width controls — the guard banner (454.5pt) and the collapsed capsule, whose title is the page title (575pt for a long title, +16pt margins = 591pt). When the content view grew past the window, the right edge and its strip were clipped outside the window and the drag hit nothing. Follow placement stands aside from mouse-down to mouse-up, and the offset is recorded once at release against the final width, so a resize can never be re-anchored mid-gesture or turn into a jump. Offsets, widths and heights are remembered per app + window size bucket; a remembered height replaces the 75% ratio until it is dragged again. |
| Collapse | `Esc` hides everything but a capsule at the window's top-right; clicking it expands. |
| Text entry | Native `NSTextView` in a scroll view, so IME candidate windows anchor normally. A hidden Edit menu supplies the standard ⌘C/⌘V/⌘X/⌘A/⌘Z key equivalents to both the composer and the transcript web view. |

Config lives at `~/Library/Application Support/Notionalia/config.json`,
logs at `logs/notionalia.log`. `NOTIONALIA_CONFIG_DIR` and `NOTIONALIA_SERVICE_FILE`
point an instance at a throwaway config / fake server for tests.

## Chat (M3)

| Concern | Behaviour |
|---|---|
| Models | The header model button opens a searchable popover (599 models filtered by name/provider). "default" shows the last-used model as a hint; picking a model issues `POST /api/session/<id>/model` before the next prompt. |
| Transport | One long-lived SSE connection (`/api/event`), framed by blank lines, filtered by session id. Dropped streams reconnect with a 300ms→2s backoff and end the current turn with a retry hint. |
| Rendering | Transcript is a local `WKWebView`: markdown-it + highlight.js + KaTeX, vendored (no CDN). Deltas only update a plain text node. |
| Anti-jitter | A 300ms idle render only runs at a stable boundary (balanced fences/`$$`, end of line); the rendered prefix is frozen and later text grows in a plain tail. The final render happens on `text.ended`. |
| Composer | Multi-line `NSTextView`: Enter sends, Shift/Option+Enter inserts a newline, the box grows to 132pt and then scrolls. The document view is pinned to the clip width (a 300pt seed frame used to wrap text off-screen) and grows to the full used height, so the scroller reaches every line; overlay scrollers keep the wrap width stable. IME composition is respected before Return is treated as send. |
| Writes | Unified `plan` / `build` mode switch in the header (and Settings): `plan` is strictly read-only (server-side `notion_* deny` + `execute`/`bash`/`edit`/`write`/`patch` denied; remote and local `notionalia_*` read tools allowed); `build` allows reads and sets `notion_* ask` so every Notion write presents a structured Diff/Preview card (`Apply` / `Allow session` / `Reject`) before executing. |
| Turn control | Send becomes stop while streaming; stop interrupts, ends the turn, finalizes the assistant bubble (so the pulsing thinking dots cannot outlive the turn) and re-enables input. Late deltas after the terminal event are ignored. |
| Transcript actions | Each assistant message exposes a hover Copy action (raw Markdown); scrolling away from the bottom shows a "Jump to latest" pill that re-pins the transcript. Collapsed capsule shows the page title plus Thinking…/Responding…. |
| Tool activity | A thin bar above the composer shows `Using notion-fetch…` while a tool runs; on completion an inline `notion-fetch · done · 0.9s` row stays in the message. Notion MCP status is checked on page resolve and before sending; an offline MCP gets a clear notice. |
| Errors | Failed turns offer a Retry link (resends the last prompt without duplicating the user bubble); broken markdown images fall back to an `[image]` pill. Provider errors are decoded from the event (`type`, `message`, `status`): quota/429, auth, unreachable server and stream loss each get their own red notice. Long silent turns are never killed on a blind timer; a lightweight 60s health probe only errors if `opencode serve` is actually unreachable. |
| Context | Smart deduplication + lazy long-page budget (`ContextBudget`): short/medium pages (`<= 8k` chars, configurable via `context.inlineDocChars`) inline `[document]` + `[outline]` on turn 1 and omit redundant `[viewport]`; long pages (`> 8k` chars) send `[outline]` + compact `[viewport]` and rely on `notionalia_read_page` on demand (Re-inject forces full `[document]`). Follow-up turns omit `[outline]` and unchanged `[viewport]`. Database views render cached schema and rows into `[database]`. Managed workspace `~/.local/state/notionalia/workspace/AGENTS.md` teaches the agent all context layers and local-first tools. |
| Attachments | Type `@` in the composer to search local pages and attach them as chips (with a token estimate). Attached pages are rendered into an `[attached]` prompt layer for that one message. |
| Settings | The status menu opens a settings window for hotkey, default agent, page/global scope, read-only default and launch at login. A fresh config opens it automatically. Login launch uses a `app.notionalia` LaunchAgent. |
| License | MIT + NO CLAUDE License (MITNC-1.0, `LicenseRef-MITNC-1.0`) — MIT-style permissive terms for everyone except Anthropic, PBC and its affiliates; source-available, not OSI open source. `LICENSE` is the upstream [the-shop/mitnc](https://github.com/the-shop/mitnc) text with the copyright line replaced by `Copyright (c) 2026 Di Chen`; third-party vendor assets keep their own notices in `THIRD_PARTY_NOTICES.md`. |
| Releases | After any code change, automatically package (`scripts/package.sh`) and install to `/Applications/Notionalia.app` for local preview. Never publish a public release on the user's behalf without asking first: no tag push, GitHub release, or uploaded release artifacts. |
| Version | `SidecarCore.version`/`build` are the single source: the status menu shows `Version 0.2.0 (6)` as a disabled row and the settings footer shows `Notionalia 0.2.0 (6)`. `AppVersion` reads `Info.plist` first and falls back to those constants under `swift run`; `package.sh` parses the same literals for the plist so the number cannot drift. |
| Packaging | `scripts/package.sh` builds `dist/Notionalia.app` (LSUIElement, ad-hoc signed, executable `notionalia`) and generates `AppIcon.icns` from `scripts/icon.svg` via `scripts/make-icon.swift` (plate, inset, shadow). `scripts/build.sh` packages + installs locally; `scripts/install.sh` is the user-facing download/verify/install/update path (unversioned `Notionalia.zip` + `SHA256SUMS` release assets make `latest/download` stable, and an unchanged binary hash skips the replace to keep the Accessibility grant). The menu bar uses `Resources/menubar.svg` — the front panel as a solid tile with the N knocked out, 18pt template image, deliberately not an outlined N so it cannot be confused with Notion's own menu bar item. Login launch uses a user LaunchAgent. |
| History | A popover lists every session this panel created, grouped under its Notion page and named with OpenCode's LLM session title (`session.renamed`; the first prompt's text stands in until it arrives, and the page name is the group header). Persisted in `sessions.json`, restart-safe. The session is created without a title because a preset title suppresses OpenCode's summarisation. Selecting one replays its stored messages in chronological order (context layers stripped, reasoning folded under "Thinking", tool steps folded under "Tools · N") and adopts it; each row can be removed from the list (the server session is kept). crossing pages blocks sending until Notion is back on that page. |
| Page scope | `session.scope = "page"` (default): each page keeps its own session, restored automatically on page switch and app launch. `"global"` keeps one session across pages and posts a "Switched to …" notice when the page changes. |
| Chip | Before a message: `will inject` ↔ `won't inject` (a real, reversible choice; declining also stops automatic injection for the session). In context / may be compacted: click opens a popover with injected chars, turn, last edit, Re-inject and Start new session. |
| Identity | AX window title first. A window titled after a database is reported as `db-collection` and gets no page body; the active-tab fallback is only trusted when its cached title matches the window. |

Headless equivalent: `.build/debug/notionalia-chat --text "…" --json` (creates a
session, streams, deletes it), `--reuse` to keep one, `--sweep` to clear stale
`notionalia-chat` sessions.

## Non-goals

Considered and declined. Each one is a real trade-off, not an oversight; revisit
only with evidence that the cost changed.

| Item | Why not |
|---|---|
| CI / GitHub Actions | `notionalia-checks`, `--self-check`, `verify.sh` and `check-i18n.py` run locally in seconds; a workflow adds maintenance without catching anything they miss. |
| Universal binary / Intel prebuilt | Intel Macs are at the end of their support life; source builds cover them, and there is no Intel machine here to test on. |
| Side/center peek context | Detecting a peek means guessing at an AX overlay's structure, which breaks whenever Notion changes its tree. Opening the page full screen is one click. |
| Waiting for `notion.db` to refresh before computing a diff | The cache lags a few seconds; a pre-write snapshot is the only way to recover the previous text, and waiting adds nothing. |
| Attachment total budget | Each attachment is already capped by `context.maxDocChars`; multi-page compaction has not been observed. |
| Automatic write undo | MCP has no transactions. A change card with the request payload is honest; an undo button would not be. |
| Notarization | Needs a paid Developer ID and a release pipeline; documented instead as "Open Anyway" plus a re-granted Accessibility permission. |

## Known limits
- AX title, viewport and clipboard capture need an **unlocked screen and a
  frontmost Notion window**. With the display locked, AppKit reports
  `loginwindow` as frontmost and Notion exposes a degenerate AX tree.
- Accessibility permission is required by the app; the CLIs inherit the
  terminal's permission.
- The viewport reader depends on Chromium's AX tree. `AXManualAccessibility` is
  set before reading; if Notion changes its tree shape, re-run `--dump-ax`.
- Documents over 60k characters are truncated (`truncated: true`).
- Database windows have no page body: the panel sends viewport + selection only
  and says so once per view.
- Database views (`collection_view`) are reported as `[[database view]]`; rows
  are not expanded in v1.
- Side/center peek: a record opened from a database view is still that database
  window, so the panel keeps viewport + selection and no page body. Open the row
  as a full page to give it its own identity and document.
- Prebuilt releases are arm64 only. The code cross-compiles for x86_64 (macOS 14
  deployment target) but there is no Intel machine to build or test on, so Intel
  users compile from source.

## Measure

```bash
# 10 concurrent probes while Notion is idle or being edited
seq 10 | xargs -P 10 -I{} .build/debug/notionalia-probe --compact --no-selection \
  --title "…" >/dev/null
```

Watch for `SQLITE_BUSY` in stderr and for `blockStore` / `document` timings in
the JSON.
