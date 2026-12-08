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
work (M6/M6.5), `@` attachments (M7) and local packaging (M9) are in place;
write diffs/undo (M8) and hardening/CI (M10) are not.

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
| Identity | AX window title → `notion.db` title index. URL only disambiguates duplicates or fills a miss. |
| `notion.db` | Always `mode=ro` + `PRAGMA query_only=1` + `busy_timeout=2000`. |
| Cache boundary | Pages never opened locally have no children. Rendering returns what exists; it does not invent content. |
| Mention `‣` | Decoded (page / user / date / equation); unknown refs become `⟦ref⟧`, never a bare `‣`. |
| Selection | Clipboard capture with full pasteboard snapshot + restore, tagged `org.nspasteboard.TransientType`. |
| Paste noise | Notion's own ⌘C is still recorded by clipboard managers. One extra history entry per capture; this cannot be removed from our side. |
| Frontmost | Selection is only captured when Notion is already frontmost. The probe never activates Notion unless `--activate` is passed (test only). |
| Block matching | SQLite `instr()` narrows candidates, then exact / contains matching in memory, with mention-aware plain text. |

## Write guard (M1 finding)

MCP tools are **not** individually permission-gated by default: OpenCode wraps
them in Code Mode, so the agent calls `execute` → `tools.notion["notion-update-page"](…)`
and the permission system only sees `execute`. A `plan` agent therefore still
writes to Notion with no card.

Notionalia makes the gate real by writing its own workspace a project config
(`WorkspaceGuard.swift`, installed to `~/.local/state/notionalia/workspace/opencode.jsonc`):

- `mcp.servers.notion.codemode = false` exposes the tools as first-class
  functions named `notion_<tool>` (e.g. `notion_notion-update-page`).
- the bundled agent sets `notion_* → ask`.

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
| Visibility | Notion activates → show; another app activates → fade out, unless pinned or the user was typing in the panel at that moment. That typing exception lasts one switch and ends when Notion returns. |
| Focus | The panel takes key focus without activating the app, so `⌥Space` over Chrome never pulls Notion to the front. |
| Hotkey | Carbon `RegisterEventHotKey` (no Input Monitoring permission). Configured by `hotkey` in `config.json`; restart to apply. |
| Drag/resize | Header drags the panel; the left 6pt edge resizes between 360 and 720pt. Offsets and widths are remembered per app + window size bucket. |
| Collapse | `Esc` hides everything but a capsule at the window's top-right; clicking it expands. |
| Text entry | Native `NSTextField`, so IME candidate windows anchor normally. |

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
| Composer | Multi-line `NSTextView`: Enter sends, Shift/Option+Enter inserts a newline, the box grows to 132pt and then scrolls. IME composition is respected before Return is treated as send. |
| Writes | The lock is the gate, enforced server-side via the session's `permissions` ruleset: read-only sets `notion_* deny` (reads re-allowed), write mode sets `notion_* allow`. No per-write card, and another client cannot approve a denied write. Non-Notion tool requests still show an Allow / Always allow / Deny card. |
| Turn control | Send becomes stop while streaming; stop interrupts, ends the turn and re-enables input. Late deltas after the terminal event are ignored. |
| Transcript actions | Each assistant message exposes a hover Copy action (raw Markdown); scrolling away from the bottom shows a "Jump to latest" pill that re-pins the transcript. Collapsed capsule shows the page title plus Thinking…/Responding…. |
| Tool activity | A thin bar above the composer shows `Using notion-fetch…` while a tool runs; on completion an inline `notion-fetch · done · 0.9s` row stays in the message. Notion MCP status is checked on page resolve and before sending; an offline MCP gets a clear notice. |
| Errors | Failed turns offer a Retry link (resends the last prompt without duplicating the user bubble); broken markdown images fall back to an `[image]` pill. Provider errors are decoded from the event (`type`, `message`, `status`): quota/429, auth, unreachable server and stream loss each get their own red notice. A 45s silence watchdog prevents a hung turn. |
| Context | Every turn: `[page]` (+lastEdited), `[outline]` (headings with block IDs), `[viewport]` (AX visible text). `[document]` only on the first turn for a page, when `lastEdited` changed, or after Re-inject. |
| Attachments | Type `@` in the composer to search local pages and attach them as chips (with a token estimate). Attached pages are rendered into an `[attached]` prompt layer for that one message. |
| Settings | The status menu opens a settings window for hotkey, default agent, page/global scope, read-only default and launch at login. A fresh config opens it automatically. Login launch uses a `app.notionalia` LaunchAgent. |
| Packaging | `scripts/package.sh` builds `dist/Notionalia.app` (LSUIElement, ad-hoc signed, executable `notionalia`) and generates `AppIcon.icns` from `scripts/icon.svg` via `scripts/make-icon.swift` (plate, inset, shadow). The menu bar uses `Resources/menubar.svg` — the front panel as a solid tile with the N knocked out, 18pt template image, deliberately not an outlined N so it cannot be confused with Notion's own menu bar item. Login launch uses a user LaunchAgent. |
| History | A popover lists every session this panel created, grouped by page and labelled with its last user message (persisted in `sessions.json`, restart-safe). Selecting one replays its stored messages in chronological order (context layers stripped, reasoning folded under "Thinking", tool steps folded under "Tools · N") and adopts it; each row can be removed from the list (the server session is kept). crossing pages blocks sending until Notion is back on that page. |
| Page scope | `session.scope = "page"` (default): each page keeps its own session, restored automatically on page switch and app launch. `"global"` keeps one session across pages and posts a "Switched to …" notice when the page changes. |
| Chip | Before a message: `will inject` ↔ `won't inject` (a real, reversible choice; declining also stops automatic injection for the session). In context / may be compacted: click opens a popover with injected chars, turn, last edit, Re-inject and Start new session. |
| Identity | AX window title first. A window titled after a database is reported as `db-collection` and gets no page body; the active-tab fallback is only trusted when its cached title matches the window. |

Headless equivalent: `.build/debug/notionalia-chat --text "…" --json` (creates a
session, streams, deletes it), `--reuse` to keep one, `--sweep` to clear stale
`notionalia-chat` sessions.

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

## Measure

```bash
# 10 concurrent probes while Notion is idle or being edited
seq 10 | xargs -P 10 -I{} .build/debug/notionalia-probe --compact --no-selection \
  --title "…" >/dev/null
```

Watch for `SQLITE_BUSY` in stderr and for `blockStore` / `document` timings in
the JSON.
