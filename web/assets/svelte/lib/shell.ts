// The shell's navigation helpers: the inspector selection, which lives in
// the URL's query (?task=, ?project=, ?folder=, ?tag=), and the paths of
// pages, Inertia or still LiveView (ADR 0043).
import { router } from "@inertiajs/svelte"
import type { SelectionType } from "./types"

const selectionKeys: SelectionType[] = ["task", "project", "folder", "tag"]

function withSelection(selection: { type: SelectionType; id: string } | null): string {
  const url = new URL(window.location.href)
  for (const key of selectionKeys) url.searchParams.delete(key)
  if (selection) url.searchParams.set(selection.type, selection.id)
  return url.pathname + url.search + url.hash
}

/**
 * Opens the inspector on a record. Only the inspector prop reloads; the
 * history entry is replaced when the list keys move the selection (ADR 0031).
 */
export function inspect(type: SelectionType, id: string, { replace = false } = {}) {
  router.visit(withSelection({ type, id }), {
    only: ["inspector"],
    preserveState: true,
    preserveScroll: true,
    replace,
  })
}

export function closeInspector() {
  router.visit(withSelection(null), { only: ["inspector"], preserveState: true, preserveScroll: true })
}

/**
 * The pages that have moved to Inertia live under /next until the switch;
 * the rest are LiveView. A link goes to whichever the page is now.
 */
const moved = new Set<string>([
  "project",
  "open",
  "flagged",
  "inbox",
  "agenda",
  "tag",
  "untagged",
  "folder",
  "review",
])

export const paths = {
  inbox: () => (moved.has("inbox") ? "/next/inbox" : "/inbox"),
  open: () => (moved.has("open") ? "/next/open" : "/open"),
  agenda: () => (moved.has("agenda") ? "/next/agenda" : "/agenda"),
  flagged: () => (moved.has("flagged") ? "/next/flagged" : "/flagged"),
  review: () => (moved.has("review") ? "/next/review" : "/review"),
  untagged: () => (moved.has("untagged") ? "/next/tags/untagged" : "/tags/untagged"),
  project: (id: string) => (moved.has("project") ? `/next/projects/${id}` : `/projects/${id}`),
  folder: (id: string) => (moved.has("folder") ? `/next/folders/${id}` : `/folders/${id}`),
  tag: (id: string) => (moved.has("tag") ? `/next/tags/${id}` : `/tags/${id}`),
}

/** Whether a page has moved, so a link to it can be an Inertia visit. */
export const isMoved = (page: string) => moved.has(page)
