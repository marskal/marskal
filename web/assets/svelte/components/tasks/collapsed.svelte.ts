// Collapsed tasks are kept per browser, one set for every task outline
// and board card (ADR 0041). The set never reaches the server.
import { SvelteSet } from "svelte/reactivity"

const key = "marskal:outline:collapsed"

function load(): string[] {
  try {
    const ids: unknown = JSON.parse(localStorage.getItem(key) ?? "[]")
    return Array.isArray(ids) ? ids.filter((value) => typeof value === "string") : []
  } catch {
    return []
  }
}

export const collapsed = new SvelteSet<string>(load())

export function toggleCollapsed(id: string) {
  if (!collapsed.delete(id)) collapsed.add(id)
  try {
    // Saved afresh from storage, so another tab's rows are kept too.
    const others = load().filter((other) => other !== id)
    localStorage.setItem(key, JSON.stringify(collapsed.has(id) ? [...others, id] : others))
  } catch {
    // Private windows may refuse storage; the outline still works.
  }
}
