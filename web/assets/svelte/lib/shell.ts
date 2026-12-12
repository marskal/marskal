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

export const paths = {
  inbox: () => "/inbox",
  open: () => "/open",
  agenda: () => "/agenda",
  flagged: () => "/flagged",
  review: () => "/review",
  untagged: () => "/tags/untagged",
  project: (id: string) => `/projects/${id}`,
  folder: (id: string) => `/folders/${id}`,
  tag: (id: string) => `/tags/${id}`,
}

/** Pages that stay LiveView (ADR 0043): a link to one loads the page whole. */
const liveView = new Set(["import", "settings"])
export const isLiveView = (page: string) => liveView.has(page)
