import { Plugin } from "@opencode/plugin/tui"
import { createElement, createTextNode, insert, insertNode, setProp } from "@opentui/solid"
import { createSignal } from "solid-js"
import {
  clearAttachments,
  getAttachments,
  loadPages,
  toggleAttachment,
  type NotionPageRef,
} from "./shared.js"

const CLEAR_ACTION = "__notionalia_clear__"
const REFRESH_ACTION = "__notionalia_refresh__"

export default Plugin.define({
  id: "notionalia.pages.tui",
  setup(context) {
    const [revision, setRevision] = createSignal(0)
    const bump = () => setRevision((n) => n + 1)

    const currentSessionID = (): string | undefined => {
      const route = context.ui.router.current()
      return route.type === "session" ? route.sessionID : undefined
    }

    const openPicker = async (rawInput?: string, forceRefresh = false) => {
      const query = rawInput?.trim() ?? ""
      const sessionID = currentSessionID()

      if (query.toLowerCase() === "clear") {
        clearAttachments(sessionID)
        bump()
        context.ui.toast.show({
          message: "Cleared attached Notion pages",
          variant: "info",
        })
        return
      }

      if (query.toLowerCase() === "refresh") {
        await openPicker("", true)
        return
      }

      let pages: NotionPageRef[]
      try {
        pages = await loadPages(forceRefresh)
      } catch (error) {
        const message = error instanceof Error ? error.message : String(error)
        context.ui.toast.show({
          title: "Notionalia",
          message: `Failed to load Notion pages: ${message}`,
          variant: "error",
        })
        return
      }

      const attached = getAttachments(sessionID)
      const attachedIDs = new Set(attached.map((p) => p.id))
      const needle = query.toLowerCase()
      const filtered = needle
        ? pages.filter((p) => p.title.toLowerCase().includes(needle))
        : pages

      const options: Array<{
        title: string
        value: string
        description?: string
        category?: string
      }> = []

      if (attached.length > 0) {
        options.push({
          title: `Clear all attached pages (${attached.length})`,
          value: CLEAR_ACTION,
          category: "Actions",
        })
      }

      options.push({
        title: "Refresh Notion page index",
        value: REFRESH_ACTION,
        description: `${pages.length} cached pages`,
        category: "Actions",
      })

      for (const page of filtered) {
        const isAttached = attachedIDs.has(page.id)
        options.push({
          title: isAttached ? `✓ ${page.title}` : page.title,
          value: page.id,
          description: isAttached ? "attached · select to remove" : page.id.slice(0, 8),
          category: isAttached ? "Attached" : "Notion Pages",
        })
      }

      const selected = await context.ui.dialog.select<string>({
        title: attached.length > 0 ? `Notion Pages (${attached.length} attached)` : "Attach Notion Page",
        placeholder: "Search Notion pages…",
        options,
      })

      if (!selected) return

      if (selected === CLEAR_ACTION) {
        clearAttachments(sessionID)
        bump()
        context.ui.toast.show({
          message: "Cleared attached Notion pages",
          variant: "info",
        })
        return
      }

      if (selected === REFRESH_ACTION) {
        await openPicker(query, true)
        return
      }

      const picked = pages.find((p) => p.id === selected)
      if (!picked) return

      const result = toggleAttachment(sessionID, picked)
      bump()
      context.ui.toast.show({
        message: result.attached ? `Attached "${picked.title}"` : `Removed "${picked.title}"`,
        variant: result.attached ? "success" : "info",
      })
    }

    // Register /notion (and /np) slash command + palette entry + Ctrl+Alt+N shortcut.
    context.keymap.layer(() => ({
      commands: [
        {
          id: "notionalia.attach",
          title: "Attach Notion page",
          description: "Search local Notion pages and attach to the next prompt",
          group: "Notion",
          bind: "ctrl+alt+n",
          palette: true,
          slash: {
            name: "notion",
            aliases: ["np"],
            arguments: true,
          },
          run: async (input) => {
            await openPicker(input)
          },
        },
        {
          id: "notionalia.clear",
          title: "Clear attached Notion pages",
          description: "Remove all pending Notion page attachments for this session",
          group: "Notion",
          palette: true,
          run: () => {
            clearAttachments(currentSessionID())
            bump()
            context.ui.toast.show({
              message: "Cleared attached Notion pages",
              variant: "info",
            })
          },
        },
      ],
    }))

    // Refresh chip bar when server events arrive (e.g. after prompt is submitted and attachments consumed).
    const unlisten = context.data.listen(() => {
      bump()
    })

    // Show attached Notion pages above the session composer.
    const unslot = context.ui.slot({
      prepend: "session.composer.top",
      render(input) {
        const container = createElement("box")
        setProp(container, "flexDirection", "row")
        setProp(container, "paddingLeft", 1)
        setProp(container, "paddingRight", 1)

        insert(container, () => {
          revision()
          const pages = getAttachments(input.sessionID)
          if (pages.length === 0) return null

          const text = createElement("text")
          setProp(text, "fg", context.theme.textMuted)
          const labels = pages.map((p) => `[${p.title}]`).join(" ")
          insertNode(text, createTextNode(`Notion: ${labels}  (/notion to edit · /notion clear)`))
          return text
        })

        return container
      },
    })

    return () => {
      unlisten()
      unslot()
    }
  },
})
