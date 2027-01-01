// The keyboard keymap (ADR 0031, ADR 0033), as data: what each key does in
// the standard map and what Vim-style adds. The keys help (shell/KeysHelp)
// lists these tables, the shell binds the global keys, and the pages' task
// lists bind the row keys from the same tables.
//
// Keys never fire while typing in a field or with a dialog open; Cmd-K is
// the one key that works in a field.
import { t } from "./text"

export type Keymap = "standard" | "vim"

/** The first key of a two-key sequence: `gg` and `dd`, Vim-style only. */
export type Prefix = "g" | "d"

/** What a row key does on a task list. */
export type Action =
  | "move-prev"
  | "move-next"
  | "move-first"
  | "move-last"
  | "collapse"
  | "expand"
  | "indent"
  | "outdent"
  | "sibling-up"
  | "sibling-down"
  | "check"
  | "drop"
  | "flag"
  | "new-below"
  | "new-above"
  | "open"

/** Row keys both maps have, by `KeyboardEvent.key`, with no modifier. */
export const shared: Record<string, Action> = {
  ArrowUp: "move-prev",
  ArrowDown: "move-next",
  Home: "move-first",
  End: "move-last",
  ArrowLeft: "collapse",
  ArrowRight: "expand",
  " ": "check",
  Delete: "drop",
  Backspace: "drop",
  f: "flag",
  n: "new-below",
  Enter: "open",
}

/** The letters Vim-style adds, only while a row is focused. */
export const vim: Record<string, Action> = {
  k: "move-prev",
  j: "move-next",
  G: "move-last",
  h: "collapse",
  l: "expand",
  ">": "indent",
  "<": "outdent",
  L: "indent",
  H: "outdent",
  K: "sibling-up",
  J: "sibling-down",
  x: "check",
  o: "new-below",
  O: "new-above",
}

/** What a completed sequence does. */
export const sequences: Record<Prefix, Action> = { g: "move-first", d: "drop" }

/** How long a sequence waits for its second key, in milliseconds. */
export const sequenceWait = 1000

/** Actions only an outline has: indent, outdent, and reordering. */
export const outlineOnly: Action[] = ["indent", "outdent", "sibling-up", "sibling-down"]

/** Cmd on a Mac, Ctrl elsewhere: either counts. */
export const command = (event: KeyboardEvent) => event.metaKey || event.ctrlKey

/** No Cmd, Ctrl, or Alt held. */
export const plain = (event: KeyboardEvent) => !event.metaKey && !event.ctrlKey && !event.altKey

/** Whether the key went to a text field, where keys type instead. */
export function typing(target: EventTarget | null): boolean {
  return (
    target instanceof HTMLElement &&
    Boolean(target.closest("input, textarea, select, [contenteditable]:not([contenteditable='false'])"))
  )
}

/**
 * The row action (or the start of a sequence) a key press means on a task
 * row in `map`. The chords come first: Tab and Shift-Tab, Cmd-] and Cmd-[,
 * Alt-Up and Alt-Down. Any other modifier means no row key.
 */
export function binding(event: KeyboardEvent, map: Keymap): Action | Prefix | null {
  const cmd = command(event)

  if (event.key === "Tab" && !cmd && !event.altKey) return event.shiftKey ? "outdent" : "indent"
  if (cmd && !event.altKey && event.key === "]") return "indent"
  if (cmd && !event.altKey && event.key === "[") return "outdent"
  if (event.altKey && !cmd && event.key === "ArrowUp") return "sibling-up"
  if (event.altKey && !cmd && event.key === "ArrowDown") return "sibling-down"
  if (cmd || event.altKey) return null

  const action = shared[event.key]
  if (action) return action
  if (map !== "vim") return null
  if (event.key === "g" || event.key === "d") return event.key
  return vim[event.key] ?? null
}

/** What a key does on a board's card or a section heading (ADR 0041). */
export type BoardAction = Action | "column-prev" | "column-next"

/**
 * The action a key press means on a board card or a section heading in
 * `map`. Tab moves browser focus there, and does not indent. Alt-Left and
 * Alt-Right (`H` and `L` Vim-style) move the card a column, or the heading
 * among the sections; Alt-Up and Alt-Down (`K`, `J`) reorder.
 */
export function boardBinding(event: KeyboardEvent, map: Keymap): BoardAction | Prefix | null {
  const cmd = command(event)
  if (event.key === "Tab") return null
  if (event.altKey && !cmd) {
    if (event.key === "ArrowUp") return "sibling-up"
    if (event.key === "ArrowDown") return "sibling-down"
    if (event.key === "ArrowLeft") return "column-prev"
    if (event.key === "ArrowRight") return "column-next"
    return null
  }
  if (cmd || event.altKey) return null

  const action = shared[event.key]
  if (action) return action
  if (map !== "vim") return null
  if (event.key === "g" || event.key === "d") return event.key
  if (event.key === "H") return "column-prev"
  if (event.key === "L") return "column-next"
  if (event.key === ">" || event.key === "<") return null
  return vim[event.key] ?? null
}

/** `s` adds a section on a project page, outside a field (ADR 0041). */
export const addSectionKey = (event: KeyboardEvent) => event.key === "s" && plain(event) && !typing(event.target)

// The global keys, on any page.

/** Go to (ADR 0033): Cmd-K anywhere, even in a field; `/` outside one. */
export function goToKey(event: KeyboardEvent): "chord" | "slash" | null {
  if (event.altKey || event.shiftKey) return null
  if (command(event) && event.key.toLowerCase() === "k") return "chord"
  if (event.key === "/" && !command(event) && !typing(event.target)) return "slash"
  return null
}

/** `?` opens the keys help, outside a field. */
export const helpKey = (event: KeyboardEvent) => event.key === "?" && plain(event) && !typing(event.target)

/** With nothing focused, the key that goes to the list: Down, or `j` Vim-style. */
export const listKey = (event: KeyboardEvent, map: Keymap) =>
  event.key === "ArrowDown" || (map === "vim" && event.key === "j")

/**
 * New task where the page has no outline: the page's own add field wins,
 * so a project's task is not captured into the inbox. Anywhere else, the
 * inbox capture opens (shell/QuickCapture).
 */
export function focusNew() {
  const target = document.querySelector<HTMLElement>("[data-new-task]")
  // A closed add row opens (components/AddRow.svelte).
  if (target instanceof HTMLButtonElement) target.click()
  else if (target) target.querySelector<HTMLElement>("input[type='text']")?.focus()
  else window.dispatchEvent(new CustomEvent("marskal:quick-capture"))
}

// The keys help's table.

/** A key, keys held together (`chord`), or keys pressed in turn (`seq`). */
export type Key = string | { chord: string[] } | { seq: string[] }

export type HelpRow = { action: string; keys: Key[]; vim: Key[] }

/**
 * The rows the keys help lists: an action, its keys in both maps, and the
 * keys Vim-style adds. Built per call, so the text is the current locale's.
 */
export function helpRows(): HelpRow[] {
  return [
    { action: t("Previous and next row"), keys: ["↑", "↓"], vim: ["k", "j"] },
    { action: t("First and last row"), keys: [t("Home"), t("End")], vim: [{ seq: ["g", "g"] }, "G"] },
    { action: t("Collapse and expand"), keys: ["←", "→"], vim: ["h", "l"] },
    {
      action: t("Indent and outdent"),
      keys: [t("Tab"), { chord: [t("Shift"), t("Tab")] }, { chord: ["Cmd", "]"] }, { chord: ["Cmd", "["] }],
      vim: [">", "<", "L", "H"],
    },
    { action: t("Move among siblings"), keys: [{ chord: ["Alt", "↑"] }, { chord: ["Alt", "↓"] }], vim: ["K", "J"] },
    { action: t("Complete or reopen"), keys: [t("Space")], vim: ["x"] },
    { action: t("Drop"), keys: [t("Delete")], vim: [{ seq: ["d", "d"] }] },
    { action: t("Flag"), keys: ["f"], vim: [] },
    { action: t("New task below"), keys: ["n"], vim: ["o"] },
    { action: t("New task above"), keys: [], vim: ["O"] },
    { action: t("Edit in the inspector"), keys: [t("Enter")], vim: [] },
    { action: t("Open the task menu"), keys: [{ chord: [t("Shift"), "F10"] }], vim: [] },
    {
      action: t("Move a card to the previous or next column"),
      keys: [{ chord: ["Alt", "←"] }, { chord: ["Alt", "→"] }],
      vim: ["H", "L"],
    },
    { action: t("Add a section"), keys: ["s"], vim: [] },
    { action: t("Rename a focused section"), keys: [t("Enter")], vim: [] },
    { action: t("Go to the list"), keys: ["↓", t("Esc")], vim: ["j"] },
    { action: t("Go to the sidebar, from a top row"), keys: ["←"], vim: ["h"] },
    { action: t("Back from the sidebar"), keys: ["→"], vim: ["l"] },
    { action: t("Go to a view, project, folder, or tag"), keys: ["/", { chord: ["Cmd", "K"] }], vim: [] },
    { action: t("Show this help"), keys: ["?"], vim: [] },
  ]
}
