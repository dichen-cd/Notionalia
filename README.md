<p align="center">
  <img src="docs/icon.png" width="128" alt="Notionalia app icon">
</p>

# Notionalia

**A local-first replacement for Notion AI, powered by OpenCode.**

Notionalia brings your local OpenCode agent directly into Notion for macOS —
working both as a **floating side panel** beside the page you are reading and
as a **full-content Canvas** that takes over Notion's AI tab (`/chat`) while
keeping Notion's tab bar and sidebar intact. Page context stays local, and
every edit goes through Notion's MCP server behind an explicit Plan / Build
gate with diff previews.

### Full-Content Canvas

<p align="center">
  <img src="docs/canvas-hero.png" width="840" alt="Notionalia full-content Canvas takeover: branded empty hero, resizable session history sidebar, and centered two-layer composer">
</p>

<p align="center">
  <img src="docs/canvas.png" width="840" alt="Notionalia full-content Canvas conversation: resizable history sidebar on the left and a centered reading column aligned with the composer">
</p>

### Floating Side Panel

<p align="center">
  <img src="docs/panel.png" width="420" alt="Notionalia side panel beside a Notion page: a selected sentence with quick actions, a question, a streamed answer, and the two-layer composer with Plan/Build and Auto model pills">
</p>

## What it does

- **Two native modes — Side Panel & Full-Content Canvas** — work beside the
  current page in a floating Notion-flat panel, or press **⌘⇧F** (or open
  Notion's native AI `/chat` tab) to expand into a full-content Canvas over
  Notion's main pane without covering its tab bar or sidebar. Switching pages,
  tabs, or pressing `⌘K` / `Esc` automatically steps back to the side panel.
- **Reads Notion locally, on demand** — selection, visible viewport, outline,
  and page body from Notion's local cache (`notion.db`), opened strictly
  read-only. Short pages inline on turn 1; longer pages send an outline +
  compact viewport and fetch sections on demand to avoid redundant tokens.
- **Unified Notion-style composer** — a two-layer card with a docked Context
  Status Cap (`in context`, `will inject`, `may be compacted`, or `on-demand`
  workspace mode), multi-line auto-growing input, `@` page mentions, `/` slash
  commands, single-click **Plan / Build** pill, and searchable **Auto (model)**
  picker with pinned models.
- **Streams rich answers** with Markdown, syntax highlighting, KaTeX, copyable
  code blocks, folded *Thinking*, and inline tool cards — aligned to a centered
  reading column in Canvas mode.
- **Keeps conversation history** per page or across your workspace, with a
  resizable history sidebar (`220–420pt`) in Canvas mode and a grouped history
  popover in Side Panel mode.
- **Safe writes via Notion MCP** — **Plan** mode denies all Notion writes
  server-side; **Build** mode lets the agent edit through Notion's MCP tools
  with interactive diff/preview approval cards (`Apply` / `Allow session` /
  `Reject`).
- **Stays out of the way** — follows the Notion window, never activates it on
  the hotkey, and minimizes on `Esc` to a draggable frosted-glass floating orb
  anchored dynamically above Notion's native AI button.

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
  before the panel takes focus and surfaces quick actions (*Summarize*,
  *Improve*, *Translate*, *Fix grammar*) directly inside the composer cap.
- Or press **⌥Space** with no selection to ask about the visible page.
- Short pages inline the full body on turn 1; longer pages send an `[outline]`
  plus compact `[viewport]` and fetch sections on demand. The docked Context
  Status Cap above the input shows whether the page is **in context**,
  **will inject**, **may be compacted**, **not in context**, or workspace
  **on-demand**; clicking it opens details with 1-click copy for `PAGE` /
  `BLOCK` IDs, **Re-inject**, and **New session**.
- **Enter** sends; **Shift+Enter** inserts a newline; the composer grows
  smoothly with the prompt up to 152pt before scrolling. IME composition is
  respected before Enter sends. **⌘C / ⌘V / ⌘X / ⌘A** work in the composer and
  in the transcript. Type `/` at the start of an empty composer for slash
  commands.

### Full-Content Canvas & Notion AI Takeover

- Press **⌘⇧F** (or click the expand button in the top right) to switch between
  the floating **Side Panel** and **Full-Content Canvas** mode.
- When **Take over Notion AI tab (`/chat`)** is enabled in Settings (on by
  default), opening Notion's native AI tab automatically hands the content area
  to Notionalia in workspace `on-demand` mode while leaving Notion's tab bar
  and sidebar untouched.
- Clicking another Notion tab/page in the sidebar, opening Notion's search
  overlay (`⌘K` / `⌘P`), or pressing `Esc` automatically exits Canvas back to
  the Side Panel so it never blocks reading.
- In Canvas mode, the left **History Sidebar** can be dragged wider or narrower
  (`220–420pt`, double-click the divider to reset to `280pt`) and toggled from
  the top-left sidebar button; the centered reading column and two-layer
  composer stay aligned at every width (scaling proportionally up to `780pt`).

### Move and resize (Side Panel)

Drag the header to move the side panel. Drag either vertical edge to resize it
between 360 and 720pt, or the top/bottom edge to change the height; the
opposite edge stays anchored. Width, height and offset are remembered per
Notion window size, and Pin / Collapse / Settings live under the top-right `⋯`
menu.

### Attach other pages with `@`

Type `@` at the start of a word (or click `+` in the composer). Notionalia
opens a searchable picker over your real Notion pages and full-page databases
(filtering out AI prompt fragments, templates, and archived items). Picking a
page:

- inserts an accented **@Page title** mention in the composer;
- adds a removable chip with an estimated token count;
- includes the page's Markdown in an `[attached]` prompt layer for that message
  only.

In Workspace mode, the Context Cap also offers a one-click `+ <Recent page>`
pill to attach the last Notion page you visited.

### Plan & Build modes (write control)

A single-click pill inside the composer replaces the old separate lock and
agent controls, matching OpenCode's TUI conventions:

- **Plan** (warm amber pill) — read-only discussion. Server-side session
  permission rules deny all Notion writes while reads remain allowed. Other
  OpenCode clients cannot approve a denied write.
- **Build** (blue pill) — read & write. Notion edits run through the MCP server
  and present a diff/preview card (**Apply**, **Allow session**, **Reject**)
  before writing.

Non-Notion tool requests (for example a shell command) also show an
Allow / Always allow / Deny card. The tool bar above the composer shows what
the agent is running, and a finished tool leaves an inline `tool · done · 0.9s`
row.

### Models

The model pill next to the Send button opens a searchable picker covering every
model OpenCode knows about, with a **Pinned** section (`model.pinnedModels`) at
the top. **Auto** follows OpenCode's active default model and displays it in
parentheses — e.g. `Auto (DeepSeek V4.1)`.

### History

- In **Canvas** mode, sessions appear in the resizable left sidebar; in **Side
  Panel** mode, click the clock icon for the grouped history popover.
- Each row is named by OpenCode's LLM summary of the conversation (falling back
  to the last user prompt until the summary arrives).
- Clicking a session replays it (reasoning folded under *Thinking*, tools under
  *Tools*) and restores its agent and model without reordering the list; a
  session only moves to the top when you send a new prompt. Rows can be removed
  from the local list without deleting the server session.

### Settings

Status menu → **Settings…** (or on first launch):

- hotkey (for example `alt+space`)
- default mode: **Plan (read-only)** or **Build (read & write)**
- session scope: **Page** (one conversation per page) or **Global** (one
  conversation across pages)
- take over Notion's native AI tab (`/chat`) in full-content Canvas mode
- launch at login (user LaunchAgent; takes effect at the next login)

Config lives at
`~/Library/Application Support/Notionalia/config.json`:

| Key | Meaning |
|---|---|
| `hotkey` | Hotkey spec, e.g. `alt+space` |
| `panel.width` / `minWidth` / `maxWidth` | Side panel width and resize limits |
| `panel.heightRatio` / `minHeight` | Height relative to Notion, height floor |
| `panel.gap` | Gap between the side panel and the Notion window |
| `panel.pinned` | Start pinned (never auto-hide) |
| `panel.takeoverAIChat` | Auto-enter Canvas when Notion opens `/chat` or `/ai` (default `true`) |
| `panel.historySidebarWidth` | Canvas history sidebar width (`220–420`, default `280`) |
| `agent.default` | Default mode: `plan` (read-only) or `build` (read & write) |
| `session.scope` | `page` or `global` |
| `context.maxDocChars` | Document truncation budget |
| `context.inlineDocChars` | Max page size inlined on turn 1 before switching to outline + on-demand |
| `mcpServer` | Name of the Notion MCP server in OpenCode (default `notion`) |
| `model.id` / `model.providerID` | Optional explicit model (`null` uses Auto) |
| `model.pinnedModels` | Array of `"providerID/modelID"` keys pinned at the top of the model picker |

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
- `scripts/demo-shot.sh` — regenerate `docs/panel.png`, `docs/canvas.png`, and
  `docs/canvas-hero.png` from the real panel and Canvas views with canned demo
  copy (no Notion reads, reproducible and personal-data-free).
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
| Writes are blocked | Switch the composer pill from **Plan** (read-only) to **Build**; session permissions update immediately. |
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

Milestones M1–M9 (including write diffs/previews, `@` attachments, smart
context deduplication, full-content Canvas takeover, and the Notion-style UI
redesign) are complete; see [AGENTS.md](AGENTS.md) for architecture notes and
what is deliberately out of scope.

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
