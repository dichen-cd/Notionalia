import { execFile } from "node:child_process"
import { existsSync, mkdirSync, readFileSync, writeFileSync } from "node:fs"
import { homedir } from "node:os"
import { dirname, join } from "node:path"
import { promisify } from "node:util"

const execFileAsync = promisify(execFile)

export interface NotionPageRef {
  id: string
  title: string
}

export interface NotionPageContent {
  pageID: string
  title: string
  markdown: string
  chars: number
  truncated: boolean
}

export interface NotionDatabaseContent {
  collectionID: string
  pageID?: string
  name: string
  totalRows: number
  markdown: string
}

export interface NotionLocalSearchHit {
  pageID: string
  blockID?: string
  pageTitle: string
  snippet: string
  kind: string
}

export interface NotionCurrentContext {
  pageID?: string
  collectionID?: string
  blockID?: string
  title?: string
  source?: string
  viewport?: string
  warnings?: string[]
}

type AttachmentStore = Record<string, NotionPageRef[]>

export const DRAFT_KEY = "__draft__"
const STATE_PATH = join(homedir(), ".local", "state", "notionalia", "opencode-attachments.json")
const CACHE_TTL_MS = 15_000
const PROBE_TIMEOUT_MS = 10_000

let cachedPages: { at: number; pages: NotionPageRef[] } | null = null

export function resolveProbeBinary(): string {
  const envBin = process.env.NOTIONALIA_PROBE_BIN?.trim()
  if (envBin && existsSync(envBin)) return envBin

  const candidates = [
    join(homedir(), ".local", "bin", "notionalia-probe"),
    "/Applications/Notionalia.app/Contents/MacOS/notionalia-probe",
    join(homedir(), "Desktop", "sandbox", "sidecar", ".build", "release", "notionalia-probe"),
    join(homedir(), "Desktop", "sandbox", "sidecar", ".build", "debug", "notionalia-probe"),
  ]
  for (const candidate of candidates) {
    if (existsSync(candidate)) return candidate
  }
  return "notionalia-probe"
}

export async function loadPages(forceRefresh = false): Promise<NotionPageRef[]> {
  const now = Date.now()
  if (!forceRefresh && cachedPages && now - cachedPages.at < CACHE_TTL_MS) {
    return cachedPages.pages
  }

  const bin = resolveProbeBinary()
  const { stdout } = await execFileAsync(bin, ["--dictionary", "--compact"], {
    timeout: PROBE_TIMEOUT_MS,
    maxBuffer: 16 * 1024 * 1024,
  })

  const raw = JSON.parse(stdout) as Array<{ id?: string; title?: string }>
  const seen = new Set<string>()
  const pages: NotionPageRef[] = []

  for (const item of raw) {
    const id = item.id?.trim()
    const title = item.title?.trim()
    if (!id || !title || seen.has(id)) continue
    seen.add(id)
    pages.push({ id, title })
  }

  pages.sort((a, b) => a.title.localeCompare(b.title, undefined, { sensitivity: "base" }))
  cachedPages = { at: now, pages }
  return pages
}

export async function readPage(pageID: string): Promise<NotionPageContent> {
  const bin = resolveProbeBinary()
  const { stdout } = await execFileAsync(
    bin,
    ["--page-id", pageID, "--no-selection", "--no-viewport", "--compact"],
    {
      timeout: PROBE_TIMEOUT_MS,
      maxBuffer: 16 * 1024 * 1024,
    },
  )

  const report = JSON.parse(stdout) as {
    identity?: { pageID?: string; title?: string }
    document?: { markdown?: string; chars?: number; truncated?: boolean }
    errors?: string[]
  }

  const markdown = report.document?.markdown ?? ""
  if (!markdown) {
    const detail = report.errors?.length ? ` (${report.errors.join("; ")})` : ""
    throw new Error(
      `Page ${pageID} has no cached content in local notion.db${detail}. Try fetching it via Notion MCP instead.`,
    )
  }

  return {
    pageID: report.identity?.pageID ?? pageID,
    title: report.identity?.title ?? "Untitled",
    markdown,
    chars: report.document?.chars ?? markdown.length,
    truncated: Boolean(report.document?.truncated),
  }
}

export async function queryDatabase(id: string, limit = 40): Promise<NotionDatabaseContent> {
  const bin = resolveProbeBinary()
  const capped = Math.max(1, Math.min(200, Math.floor(limit || 40)))
  const { stdout } = await execFileAsync(
    bin,
    ["--database-id", id, "--limit", String(capped), "--compact"],
    {
      timeout: PROBE_TIMEOUT_MS,
      maxBuffer: 16 * 1024 * 1024,
    },
  )

  const snap = JSON.parse(stdout) as {
    collectionID?: string
    pageID?: string
    name?: string
    totalRows?: number
    markdown?: string
  }

  return {
    collectionID: snap.collectionID ?? id,
    pageID: snap.pageID,
    name: snap.name ?? "Database",
    totalRows: snap.totalRows ?? 0,
    markdown: snap.markdown ?? "",
  }
}

export async function searchLocal(query: string, limit = 20): Promise<NotionLocalSearchHit[]> {
  const bin = resolveProbeBinary()
  const capped = Math.max(1, Math.min(50, Math.floor(limit || 20)))
  const { stdout } = await execFileAsync(
    bin,
    ["--search", query, "--limit", String(capped), "--compact"],
    {
      timeout: PROBE_TIMEOUT_MS,
      maxBuffer: 8 * 1024 * 1024,
    },
  )
  return JSON.parse(stdout) as NotionLocalSearchHit[]
}

export async function currentContext(): Promise<NotionCurrentContext> {
  const bin = resolveProbeBinary()
  const { stdout } = await execFileAsync(
    bin,
    ["--no-selection", "--no-document", "--compact"],
    {
      timeout: PROBE_TIMEOUT_MS,
      maxBuffer: 8 * 1024 * 1024,
    },
  )
  const report = JSON.parse(stdout) as {
    identity?: {
      pageID?: string
      collectionID?: string
      urlBlockID?: string
      title?: string
      source?: string
      warnings?: string[]
    }
    block?: { blockID?: string }
    viewport?: { text?: string }
  }
  return {
    pageID: report.identity?.pageID,
    collectionID: report.identity?.collectionID,
    blockID: report.block?.blockID ?? report.identity?.urlBlockID,
    title: report.identity?.title,
    source: report.identity?.source,
    viewport: report.viewport?.text,
    warnings: report.identity?.warnings,
  }
}

function readStore(): AttachmentStore {
  try {
    if (!existsSync(STATE_PATH)) return {}
    const parsed = JSON.parse(readFileSync(STATE_PATH, "utf8"))
    if (parsed && typeof parsed === "object" && !Array.isArray(parsed)) {
      return parsed as AttachmentStore
    }
  } catch {
    // Corrupted or mid-write file; treat as empty.
  }
  return {}
}

function writeStore(store: AttachmentStore): void {
  mkdirSync(dirname(STATE_PATH), { recursive: true })
  writeFileSync(STATE_PATH, JSON.stringify(store, null, 2), "utf8")
}

export function getAttachments(sessionID?: string): NotionPageRef[] {
  const store = readStore()
  const key = sessionID || DRAFT_KEY
  const list = store[key] ?? []
  if (sessionID && store[DRAFT_KEY]?.length) {
    const seen = new Set(list.map((p) => p.id))
    return [...list, ...store[DRAFT_KEY].filter((p) => !seen.has(p.id))]
  }
  return list
}

export function toggleAttachment(sessionID: string | undefined, page: NotionPageRef): {
  attached: boolean
  pages: NotionPageRef[]
} {
  const store = readStore()
  const key = sessionID || DRAFT_KEY
  const current = store[key] ?? []
  const exists = current.some((p) => p.id === page.id)
  const next = exists ? current.filter((p) => p.id !== page.id) : [...current, page]

  if (next.length === 0) {
    delete store[key]
  } else {
    store[key] = next
  }
  writeStore(store)
  return { attached: !exists, pages: next }
}

export function clearAttachments(sessionID?: string): void {
  const store = readStore()
  const key = sessionID || DRAFT_KEY
  let changed = false
  if (store[key]) {
    delete store[key]
    changed = true
  }
  if (sessionID && store[DRAFT_KEY]) {
    delete store[DRAFT_KEY]
    changed = true
  }
  if (changed) writeStore(store)
}

export function consumeAttachments(sessionID: string): NotionPageRef[] {
  const store = readStore()
  const merged: NotionPageRef[] = []
  const seen = new Set<string>()

  for (const key of [sessionID, DRAFT_KEY]) {
    const list = store[key]
    if (!list?.length) continue
    for (const page of list) {
      if (seen.has(page.id)) continue
      seen.add(page.id)
      merged.push(page)
    }
    delete store[key]
  }

  if (merged.length > 0) {
    writeStore(store)
  }
  return merged
}
