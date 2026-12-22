<p align="center">
  <img src="docs/icon.png" width="128" alt="Notionalia app icon">
</p>

# Notionalia

**Marginalia for Notion, powered by OpenCode.**

A macOS floating panel that sits beside Notion, understands the page you are
looking at, and delegates questions and edits to a local OpenCode agent. It is
a personal replacement for Notion AI: page context stays local, and every write
is routed through Notion's MCP tools behind an explicit lock.

<p align="center">
  <img src="docs/panel.png" width="440" alt="The panel beside a Notion page: a selected sentence, a question, and a streamed answer with a rewrite and a list">
</p>

## What it does

- **Reads the page you are on** — selection, visible viewport, outline and the
  whole page body — from Notion's local cache, read-only.
- **Streams answers** in a Notion-flat panel with Markdown, syntax
  highlighting, KaTeX and copyable code.
- **Keeps conversation per page** and restores it when you come back, or after
  a restart.
- **Attaches other pages with `@`** so a question can span more than the current
  page.
- **Delegates writes** to the Notion MCP server through OpenCode. A lock in the
  header is the gate: read-only denies Notion writes server-side; write mode
  lets the agent edit through MCP.
- **Stays out of the way** — follows the Notion window, never activates it on
  the hotkey, and collapses to a small capsule.

## Requirements

- macOS 14 or newer — prebuilt releases are Apple silicon only; Intel Macs can
  [build from source](#intel-macs)
- Notion desktop app, signed in
- [OpenCode](https://opencode.ai) installed, with a Notion MCP server configured
  and authenticated (`opencode mcp auth notion` or the TUI `/mcps` flow)
- `opencode serve` running (the panel reads `~/.config/opencode/service.json`)
- Accessibility permission for Notionalia

## Install

### One line

```bash
curl -fsSL https://raw.githubusercontent.com/dichen-cd/Notionalia/main/scripts/install.sh | bash
```

The script downloads the latest release, verifies its SHA-256, quits a running
copy, replaces `/Applications/Notionalia.app`, clears the quarantine flag and
opens the Accessibility pane. Run it again to update. It also accepts
`--version 0.1.0`, `--dry-run`, `--uninstall` and `--no-open`; download the file
first (`curl -fsSLO …/install.sh && bash install.sh`) if you would rather read it
before running it.

### Download

Download the latest `Notionalia-*.zip` from [Releases](../../releases), unzip it
and move `Notionalia.app` to **Applications**.

Release builds are not notarized yet. If macOS blocks the first launch, open
**System Settings → Privacy & Security**, choose **Open Anyway**, or run
`xattr -dr com.apple.quarantine /Applications/Notionalia.app`.

### Intel Macs

Prebuilt releases are Apple silicon only: the maintainer has no Intel machine to
build or test on. From source, the same code builds for x86_64 with a macOS 14
deployment target:

```bash
git clone https://github.com/dichen-cd/Notionalia && cd Notionalia
./scripts/build.sh
```

That compiles a release build, packages `dist/Notionalia.app` and copies it to
**Applications**. Use `./scripts/build.sh --no-install` to stop after packaging.

### From source

```bash
git clone <repository-url> Notionalia
cd Notionalia
swift build
.build/debug/notionalia
```

### Build the app bundle

```bash
./scripts/build.sh            # release build, dist/Notionalia.app, install, launch
./scripts/package.sh          # bundles only, no install
```

Or drag `dist/Notionalia.app` to `/Applications` yourself.

The bundle is ad-hoc signed for local use. For distribution you need a
Developer ID signature and notarization; the app is not notarized.

On first launch macOS asks for Accessibility access. Grant it in
**System Settings → Privacy & Security → Accessibility**. The packaged app is a
different binary path from the development build, so it needs its own grant.

### Launch and the menu bar

Notionalia is a menu bar app (`LSUIElement`): it has no Dock icon. After launch,
its N mark appears in the menu bar. Its menu contains **Show Panel**, **Pin**,
**Settings…**, **Accessibility**, **Config**, **Diagnostics…** and the current
version (for example `Version 0.2.0 (6)`), followed by **Quit Notionalia**. The
same version line sits at the bottom of the settings window. The first launch
also opens Settings with a short welcome.

If the panel is hidden, use the hotkey (⌥Space by default), the menu bar **Show
Panel**, or launch Notionalia again from Spotlight/Applications. The panel's ×
button hides it; it does not quit the app.

The menu bar image is a monochrome version of the app mark: the icon's front
panel as a solid tile with the N knocked out, drawn as a template image so it
follows light and dark menu bars. If you use a menu bar manager (Ice, Bartender,
Hidden Bar), new items often start in its hidden section — ⌘-drag the icon where
you want it, or allow it in the manager's settings.

## Start the backend

Make sure OpenCode is serving:

```bash
opencode serve
```

The panel connects to the host/port in `~/.config/opencode/service.json`
(usually `127.0.0.1:49374`) with HTTP Basic auth. If the service is not
running, the panel says so instead of hanging.

On first launch Notionalia writes a workspace guard at
`~/.local/state/notionalia/workspace/opencode.jsonc`. It exposes Notion MCP tools
individually (not inside Code Mode) and marks `notion_*` as `ask`, so writes can
be controlled. The file is created once and is not overwritten silently.

Because the lock depends on it, the guard is checked at launch and by
`--doctor`. If it was edited into a state that would weaken the lock (Code Mode
back on, the `notion_*` rule removed, invalid JSON), the panel shows a red bar
with **Repair**, which rewrites the file and keeps the old one as
`opencode.jsonc.bak-<timestamp>`.

## Usage

### Ask

- Select text in Notion, then press **⌥Space** — the selection is captured
  before the panel takes focus.
- Or press **⌥Space** with no selection to ask about the visible page.
- The first message on a page includes the full page body; later messages send
  the outline and the visible viewport only. The chip shows whether the page is
  **in context**, **may be compacted**, or **not in context**.
- **Enter** sends; **Shift+Enter** inserts a newline; the composer wraps and
  grows with the prompt, then scrolls past 132pt. IME composition is respected
  before Enter sends. **⌘C / ⌘V / ⌘X / ⌘A** work in the composer and in the
  transcript.

### Move and resize

Drag the header to move the panel. Drag either vertical edge to resize it
between 360 and 720pt, or the top/bottom edge to change the height; the
opposite edge stays anchored. Width, height and offset are remembered per
Notion window size, and a long page title truncates instead of setting a
minimum width.

### Attach other pages with `@`

Type `@` at the start of a word. Notionalia opens a searchable page picker from
the local Notion index. Picking a page:

- inserts an accented **@Page title** mention in the composer;
- adds a removable chip with an estimated token count;
- includes the page's Markdown in an `[attached]` prompt layer for that message
  only.

### Control writes

The lock at the top left is the gate:

- **Locked (read-only)** — the session's server-side permission rules deny all
  Notion writes, while reads remain allowed. Other OpenCode clients cannot
  approve a denied write.
- **Unlocked (write mode)** — Notion writes are allowed and executed through the
  agent.

Non-Notion tool requests (for example a shell command) still show an
Allow / Always allow / Deny card. The tool bar above the composer shows what the
agent is running, and a finished tool leaves an inline `tool · done · 0.9s` row.

### Models and agents

- The model button opens a searchable list of every model OpenCode knows about
  (hundreds). `default` follows OpenCode's last used model; picking a model
  applies it to the next turn.
- **plan** discusses; **build** can execute. Both are constrained by the write
  lock.

### History

The clock button lists this panel's sessions, grouped under the Notion page
they were started on. Each row is named by OpenCode's LLM summary of the
conversation (the last user message stands in until the first reply arrives).
Selecting one replays it (reasoning folded under *Thinking*, tools under
*Tools*), restores the agent/model, and lets you continue. Rows can be removed
from the panel list without deleting the server session.

### Settings

Status menu → **Settings…** (or on first launch):

- hotkey (for example `alt+space`)
- default agent
- session scope: **Page** (one conversation per page) or **Global** (one
  conversation across pages)
- start in read-only mode
- launch at login (user LaunchAgent; takes effect at the next login)

Config lives at
`~/Library/Application Support/Notionalia/config.json`:

| Key | Meaning |
|---|---|
| `hotkey` | Hotkey spec, e.g. `alt+space` |
| `panel.width` / `minWidth` / `maxWidth` | Panel width and resize limits |
| `panel.heightRatio` / `minHeight` | Height relative to Notion, height floor |
| `panel.gap` | Gap between the panel and the Notion window |
| `panel.pinned` | Start pinned (never auto-hide) |
| `agent.default` | `plan` or `build` |
| `session.scope` | `page` or `global` |
| `write.defaultMode` | `readonly` or `write` |
| `context.maxDocChars` | Document truncation budget |
| `mcpServer` | Name of the Notion MCP server in OpenCode (default `notion`) |
| `model.id` / `model.providerID` | Optional explicit model |

If your Notion MCP server is named something else, set `mcpServer` to that name.
The workspace guard, the session permission rules and the tool classifier all
follow it, so `my-notion_notion-update-page` is still treated as a write.

## Privacy and security

- `notion.db` is opened **read-only** (`?mode=ro`, `PRAGMA query_only=1`).
- Notionalia never talks to Notion's write API directly. All edits go through the
  Notion MCP server configured in OpenCode, and only when the lock is unlocked.
- The read-only lock is enforced by session-level permission rules on the
  OpenCode server, not just by the UI.
- The panel reads Notion's Accessibility tree and clipboard only when asked. It
  does not activate Notion or move your focus.
- Logs stay local at
  `~/Library/Application Support/Notionalia/logs/notionalia.log`. There is no
  telemetry.

## Development

```bash
swift build                          # app, CLIs
.build/debug/notionalia-checks       # pure-logic assertions
.build/debug/notionalia --self-check # headless Auto Layout + assets
./scripts/verify.sh                  # M1–M3 acceptance (live where possible)
python3 scripts/check-i18n.py        # L10n keys + bare UI strings
```

Useful tools:

- `scripts/fake-opencode.py` — deterministic SSE server for UI tests
  (`normal`, `SLOW`, `CODE`, `BOLD`, `ERROR`, `WRITE`, `SHELL`, `TOOL`, `MULTI`, `FLAKY`, `IMAGE`, `COMPACT`, `WAIT`).
- `.build/debug/notionalia-chat --text "…" --json` — headless one-turn client.
- `scripts/package.sh` + `scripts/make-icon.swift` — local `.app` bundle.
- `scripts/build.sh` — package and install to `/Applications`.
- `scripts/install.sh` — download, verify and install/update from Releases.
- `scripts/demo-shot.sh` — regenerate `docs/panel.png` from the real panel views
  with demo copy (no Notion reads, so the image is reproducible and personal).
- `.build/debug/notionalia --doctor` — config, workspace guard, OpenCode, MCP,
  `notion.db`, Accessibility and Notion in one report.
- `NOTIONALIA_CONFIG_DIR` / `NOTIONALIA_SERVICE_FILE` — point a test instance at a
  throwaway config or a fake server.

Layout:

```
Sources/SidecarCore       read-only notion.db, renderer, AX, identity, SSE, prompts
Sources/SidecarApp        the panel, chat session, settings, transcript web view
Sources/NotionaliaChat    headless chat harness
Sources/NotionaliaProbe   perception probe
Sources/SidecarChecks     dependency-free assertions
```

Agent and milestone notes live in [AGENTS.md](AGENTS.md).

## Troubleshooting

| Symptom | Check |
|---|---|
| Anything looks broken | Run `/Applications/Notionalia.app/Contents/MacOS/notionalia --doctor` (or the menu's **Diagnostics…**): guard, OpenCode, MCP, `notion.db`, Accessibility and Notion in one report. |
| Panel does not appear | Is Notion frontmost? Try ⌥Space. Grant Accessibility. Check the status menu. |
| “Cannot reach opencode serve” | Start `opencode serve`; verify host/port/password in `service.json`. |
| Model list is empty | The server could not resolve a location; restart OpenCode and reopen the picker. |
| Notion MCP is not connected | Reconnect it in OpenCode (`opencode mcp auth notion`); page reading still works, writes will fail. |
| Writes are blocked | The lock is read-only. Unlock it; the session permissions switch to allow. |
| Free usage limit (429) | Pick another model in the model picker, then Retry. |
| Packaged app has no permissions | Grant Accessibility to `dist/Notionalia.app` separately; TCC is per binary path. |

## Limits

These are deliberate, not TODO items (see [AGENTS.md](AGENTS.md) for the
reasoning):

- **Apple silicon only** for prebuilt releases. Intel Macs build from source,
  and the maintainer has no Intel machine to test on.
- **No notarization.** The app is ad-hoc signed, so Gatekeeper asks once and
  Accessibility has to be granted again after every update.
- **No auto-updater.** Updating means running `install.sh` again.
- **Database views, including side/center peek,** get the viewport and selection
  only — no page body. Open the row as a full page to ask about it.
- **No Dock icon.** The app lives in the menu bar, where a menu bar manager may
  hide it; ⌘-drag it into view.
- **No undo for writes.** Write mode edits Notion through MCP, which has no
  transactions.

## License

[![License: MITNC-1.0](https://img.shields.io/badge/License-MITNC--1.0-red.svg)](https://github.com/the-shop/mitnc/blob/main/LICENSE)

[MIT + NO CLAUDE License (MITNC-1.0)](https://github.com/the-shop/mitnc) — MIT-style
permissive terms for everyone except Anthropic, PBC and its affiliates. Source-available,
not OSI open source. See [LICENSE](LICENSE) for the full terms (including the
flow-down and exclusion clauses), or the upstream template at
[the-shop/mitnc](https://github.com/the-shop/mitnc). Bundled third-party assets
are covered by their own licenses in [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).

## Credits

Rendering is powered by [markdown-it](https://github.com/markdown-it/markdown-it),
[highlight.js](https://github.com/highlightjs/highlight.js) and
[KaTeX](https://github.com/KaTeX/KaTeX); see
[THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md). The app talks to
[OpenCode](https://opencode.ai) and Notion. Notionalia is an independent
personal project, not affiliated with either.

## Status and design notes

Milestones M1–M5 are complete; M6.5 (stability), M7 (`@` attachments), M9
(local packaging, login launch, first-run settings) and the write-guard
hardening are done. M8 (write diffs, page-scoped writes) remains; see
[AGENTS.md](AGENTS.md) for what is deliberately out of scope.

The app icon combines the OpenCode square with a Notion-style **N** and is drawn
as a vector source (`scripts/icon.svg`). `scripts/make-icon.swift` adds the
macOS plate, inset and shadow, `scripts/package.sh` builds `AppIcon.icns`, and
the menu bar uses a monochrome variant of the same front panel — a solid tile
with the N knocked out — in `Sources/SidecarApp/Resources/menubar.svg`. Edit the
SVGs and re-package to change the marks. Both source marks belong to their owners, so this is a
personal-use combination; see `THIRD_PARTY_NOTICES.md`. The OpenCode mark also
appears in message avatars, where it identifies the agent.

Notion and OpenCode are trademarks of their respective owners. This is a
personal project, not affiliated with either.
