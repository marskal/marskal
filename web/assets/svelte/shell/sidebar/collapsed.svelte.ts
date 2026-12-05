// Collapsed folders and tags are kept per browser and never reach the
// server. The saved set holds "folder:<id>" and "tag:<id>", under the same
// key as the LiveView outlines (MarskalWeb.NavOutline), so both agree.
import { SvelteSet } from "svelte/reactivity"
import type { Row } from "./types"

const key = "marskal:nav:collapsed"

function load(): string[] {
  try {
    const ids: unknown = JSON.parse(localStorage.getItem(key) ?? "[]")
    return Array.isArray(ids) ? ids.filter((id) => typeof id === "string") : []
  } catch {
    return []
  }
}

const collapsed = new SvelteSet<string>(load())

export const keyOf = (row: Pick<Row, "type" | "id">) => `${row.type}:${row.id}`

export const isCollapsed = (row: Pick<Row, "type" | "id">) => collapsed.has(keyOf(row))

export function toggle(row: Pick<Row, "type" | "id">) {
  const id = keyOf(row)
  if (!collapsed.delete(id)) collapsed.add(id)
  try {
    localStorage.setItem(key, JSON.stringify([...collapsed]))
  } catch {
    // Private windows may refuse storage; the toggles still work.
  }
}

/** The rows a collapsed row above does not hide. */
export function visible(rows: Row[]): Row[] {
  const shown: Row[] = []
  // The depth of the collapsed row whose contents are being passed, if any.
  let under = Infinity
  for (const row of rows) {
    if (row.depth <= under) under = Infinity
    if (under !== Infinity) continue
    shown.push(row)
    if (row.children && isCollapsed(row)) under = row.depth
  }
  return shown
}
