// The task menu: what a right-click on a task row or card opens, or the
// menu key (Shift-F10) on a focused one. A list says which row and what its
// actions do there; shell/TaskMenu.svelte draws the one menu there is.
//
// The browser's own menu stays for a link, a text field, and Shift with a
// right-click. It stays for touch too, where a long press drags the row.
import type { Row } from "../components/tasks/rows"

export type TaskMenuActions = {
  check: (row: Row) => void
  flag: (row: Row) => void
  drop: (row: Row) => void
}

export type OpenTaskMenu = {
  row: Row
  actions: TaskMenuActions
  /** Where its corner goes, in the viewport. */
  x: number
  y: number
  /** Opened with the keyboard, so its first item takes focus. */
  keyboard: boolean
}

export const taskMenu: { open: OpenTaskMenu | null } = $state({ open: null })

// A contextmenu event does not say reliably what caused it: Ctrl-click on
// a Mac and the menu key can look the same. The press before it does.
let last: "key" | "touch" | "pointer" = "pointer"
window.addEventListener("keydown", () => (last = "key"), true)
window.addEventListener("pointerdown", (event) => (last = event.pointerType === "touch" ? "touch" : "pointer"), true)

/** A list's `contextmenu` handler: opens the menu on the row `find` knows by id. */
export function openTaskMenu(event: MouseEvent, find: (id: string) => Row | undefined, actions: TaskMenuActions) {
  if (!(event.target instanceof Element) || last === "touch") return
  const keyboard = last === "key"
  if (event.shiftKey && !keyboard) return
  if (event.target.closest("a, input, textarea, select")) return
  const el = event.target.closest<HTMLElement>("[data-inspect-type='task']")
  const row = el?.dataset.inspectId ? find(el.dataset.inspectId) : undefined
  if (!el || !row) return
  event.preventDefault()

  // With the keyboard there is no pointer to open at: below the title.
  const box = el.querySelector("button.select")?.getBoundingClientRect()
  const at = keyboard && box ? { x: box.left, y: box.bottom } : { x: event.clientX, y: event.clientY }
  taskMenu.open = { row, actions, keyboard, ...at }
}
