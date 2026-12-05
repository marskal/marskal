// The sidebar's writes (MarskalWeb.Shell.NavController). Each answers with
// the fresh `nav` prop, which `write` swaps in; the page's live props
// reload too, since a move or a new record may show there.
import { write, type WriteResult } from "../../lib/live"
import { t } from "../../lib/text"
import { toast } from "../../lib/toast.svelte"
import type { Move, Place, Row } from "./types"

/**
 * The row a move took focus from: a moved row is put back in the DOM,
 * which drops focus, so its outline focuses it again once its rows are
 * the server's (`refocus`).
 */
let moving: { list: string; type: string; id: string } | null = null

function report(result: WriteResult) {
  if (result.ok) return
  toast("error", Object.values(result.errors)[0] ?? t("Could not move that there."))
}

/**
 * Puts focus back on the moved row, if `list` holds it and focus has not
 * gone elsewhere meanwhile. Call after `list`'s rows update.
 */
export function refocus(list: HTMLElement) {
  if (moving?.list !== list.id) return
  const { type, id } = moving
  moving = null
  const active = document.activeElement
  if (active && active !== document.body && !list.contains(active)) return
  const el = list.querySelector<HTMLElement>(`:scope > .nav-row[data-type="${type}"][data-id="${CSS.escape(id)}"] [data-nav-stop]`)
  if (el && active !== el) el.focus()
}

function start(list: string, row: Row) {
  moving = { list, type: row.type, id: row.id }
}

export async function move(list: string, row: Row, move: Move) {
  start(list, row)
  report(await write("/next/shell/nav/move", { move, type: row.type, id: row.id }, { reload: true }))
}

export async function place(list: string, row: Row, { parent_id, after }: Place) {
  start(list, row)
  report(
    await write(
      "/next/shell/nav/place",
      { type: row.type, id: row.id, parent_id, after_type: after?.type ?? null, after_id: after?.id ?? null },
      { reload: true },
    ),
  )
}
