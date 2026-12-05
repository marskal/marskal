// The keys of a folder, project, and tag outline (ADR 0031): the task
// list's, as far as they fit. Enter is the link's own. The sidebar and the
// outlines on the folder and tag pages share them.
import type { Keymap } from "../../lib/keymap"
import type { Move } from "./types"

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

const shared: Record<string, Action> = {
  ArrowUp: "move-prev",
  ArrowDown: "move-next",
  Home: "move-first",
  End: "move-last",
  ArrowLeft: "collapse",
  ArrowRight: "expand",
}

const vim: Record<string, Action> = {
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
}

/** The actions that rearrange, as the server's moves. */
export const moves: Partial<Record<Action, Move>> = {
  indent: "indent",
  outdent: "outdent",
  "sibling-up": "up",
  "sibling-down": "down",
}

/** The action a key press asks for, or `g`, the first of `g g`. */
export function binding(event: KeyboardEvent, keymap: Keymap | string): Action | "g" | null {
  const cmd = event.metaKey || event.ctrlKey
  if (event.key === "Tab" && !cmd && !event.altKey) return event.shiftKey ? "outdent" : "indent"
  if (cmd && !event.altKey && event.key === "]") return "indent"
  if (cmd && !event.altKey && event.key === "[") return "outdent"
  if (event.altKey && !cmd && event.key === "ArrowUp") return "sibling-up"
  if (event.altKey && !cmd && event.key === "ArrowDown") return "sibling-down"
  if (cmd || event.altKey) return null
  const action = shared[event.key]
  if (action) return action
  if (keymap !== "vim") return null
  if (event.key === "g") return "g"
  return vim[event.key] ?? null
}
