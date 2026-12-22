import { Plugin } from "@opencode/plugin"
import {
  consumeAttachments,
  currentContext,
  queryDatabase,
  readPage,
  searchLocal,
} from "./shared.js"

export default Plugin.define({
  id: "notionalia.pages",
  async setup(ctx) {
    // 1. Register fast local read-only tools backed by Notion's local SQLite cache.
    await ctx.tool.transform((editor) => {
      editor.add({
        name: "notionalia_read_page",
        description:
          "Read a Notion page's Markdown content from Notionalia's local Notion cache (<5ms, read-only). Prefer this over remote Notion MCP fetch when you have a page_id. If the page is not cached locally, fall back to Notion MCP notion-fetch.",
        input: {
          type: "object",
          properties: {
            page_id: {
              type: "string",
              description: "Notion page UUID (from [page], [database], attached_notion_pages, or user prompt)",
            },
          },
          required: ["page_id"],
          additionalProperties: false,
        },
        options: {
          codemode: false,
        },
        async execute(input) {
          const pageID = String((input as { page_id?: string }).page_id ?? "").trim()
          if (!pageID) {
            throw new Error("page_id is required")
          }
          const doc = await readPage(pageID)
          const note = doc.truncated ? "\n\n[Note: page content was truncated at the cache limit.]" : ""
          return {
            content: `# ${doc.title}\n\n${doc.markdown}${note}`,
            metadata: {
              pageID: doc.pageID,
              title: doc.title,
              chars: doc.chars,
              truncated: doc.truncated,
            },
          }
        },
      })

      editor.add({
        name: "notionalia_query_database",
        description:
          "Read a Notion database's schema and cached rows (with row pageIDs) from Notionalia's local Notion cache (<5ms, read-only). Accepts a collectionID, collection://<id>, or database pageID. Fall back to Notion MCP notion-query-data-sources if uncached or complex filtering is needed.",
        input: {
          type: "object",
          properties: {
            id: {
              type: "string",
              description: "Database collectionID, collection://<id>, or collection_view_page UUID",
            },
            limit: {
              type: "number",
              description: "Maximum cached rows to return (default 40, max 200)",
            },
          },
          required: ["id"],
          additionalProperties: false,
        },
        options: {
          codemode: false,
        },
        async execute(input) {
          const params = input as { id?: string; limit?: number }
          const id = String(params.id ?? "").trim()
          if (!id) throw new Error("id is required")
          const db = await queryDatabase(id, params.limit ?? 40)
          return {
            content: db.markdown,
            metadata: {
              collectionID: db.collectionID,
              pageID: db.pageID,
              name: db.name,
              totalRows: db.totalRows,
            },
          }
        },
      })

      editor.add({
        name: "notionalia_search_local",
        description:
          "Fast local search across cached Notion pages, databases, and blocks in notion.db (read-only). Prefer this before remote notion-search to find pageIDs, collectionIDs, or blockIDs; fall back to remote notion-search if nothing relevant is cached locally.",
        input: {
          type: "object",
          properties: {
            query: {
              type: "string",
              description: "Substring query to match against cached page titles, database names, and block text",
            },
            limit: {
              type: "number",
              description: "Maximum hits to return (default 20, max 50)",
            },
          },
          required: ["query"],
          additionalProperties: false,
        },
        options: {
          codemode: false,
        },
        async execute(input) {
          const params = input as { query?: string; limit?: number }
          const query = String(params.query ?? "").trim()
          if (!query) throw new Error("query is required")
          const hits = await searchLocal(query, params.limit ?? 20)
          if (hits.length === 0) {
            return {
              content: `No local cache matches for "${query}". Try remote Notion MCP notion-search if needed.`,
              metadata: { count: 0 },
            }
          }
          const lines = hits.map((h) => {
            const loc = h.blockID ? `pageID=${h.pageID}, blockID=${h.blockID}` : `pageID=${h.pageID}`
            return `- [${h.kind}] ${h.pageTitle} (${loc}): ${h.snippet}`
          })
          return {
            content: lines.join("\n"),
            metadata: { count: hits.length },
          }
        },
      })

      editor.add({
        name: "notionalia_current_context",
        description:
          "Inspect the currently open Notion Desktop window in real time (pageID, collectionID, blockID, title, and visible viewport text).",
        input: {
          type: "object",
          properties: {},
          additionalProperties: false,
        },
        options: {
          codemode: false,
        },
        async execute() {
          const info = await currentContext()
          const lines = [
            info.title ? `title: ${info.title}` : null,
            info.pageID ? `pageID: ${info.pageID}` : null,
            info.collectionID ? `collectionID: ${info.collectionID}` : null,
            info.collectionID ? `dataSourceURL: collection://${info.collectionID}` : null,
            info.blockID ? `blockID: ${info.blockID}` : null,
            info.source ? `source: ${info.source}` : null,
          ].filter(Boolean)
          if (info.viewport) {
            lines.push("", "[viewport]", info.viewport)
          }
          return {
            content: lines.join("\n") || "Notion window context unavailable.",
            metadata: info,
          }
        },
      })
    })

    // 2. Attach pending Notion page references to the submitted prompt without eagerly dumping full content.
    await ctx.session.hook("prompt", async (event) => {
      const sessionID = event.sessionID
      if (!sessionID) return

      const attached = consumeAttachments(sessionID)
      if (attached.length === 0) return

      const lines = [
        "",
        "<attached_notion_pages>",
        "The user attached the following Notion page(s) as optional context. Fetch their content only if needed to answer the request, using `notionalia_read_page` (fast local cache) or Notion MCP `notion-fetch`:",
        ...attached.map((page) => `- "${page.title}" (page_id: ${page.id})`),
        "</attached_notion_pages>",
      ]

      event.prompt.text = `${event.prompt.text}${lines.join("\n")}`
    })
  },
})
