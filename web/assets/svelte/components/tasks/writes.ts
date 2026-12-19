// A task list's writes (MarskalWeb.TaskWrites, under the page's own path).
// Each shows at once on the page's `tasks` prop and is one round trip: the
// answer carries the page's fresh props, which `write` swaps in. A refused
// write says so and reloads what the page shows.
import { router } from "@inertiajs/svelte"
import { reloadLive, write, type WriteResult } from "../../lib/live"
import { t } from "../../lib/text"
import { toast } from "../../lib/toast.svelte"
import { uuidv7 } from "../../lib/uuidv7"
import { draftRow, insertRow, placeRow, type NewPlace, type Place, type Row, type State } from "./rows"

export type TaskWrites = ReturnType<typeof taskWrites>

const patchRows = (change: (rows: Row[]) => Row[]) => router.replaceProp("tasks", (old: Row[]) => change(old))

function settle(result: WriteResult, fallback: string, { own = false } = {}): WriteResult {
  if (!result.ok) {
    toast("error", (!own && Object.values(result.errors)[0]) || fallback)
    reloadLive()
  }
  return result
}

/** The writes of a list whose page takes them at `base` (`${base}/tasks…`). */
export function taskWrites(base: string) {
  return {
    async setState(row: Row, state: State) {
      patchRows((rows) => rows.map((other) => (other.id === row.id ? { ...other, state } : other)))
      return settle(await write(`${base}/tasks/${row.id}/state`, { state }), t("Could not update task."))
    },

    async setFlag(row: Row, own: boolean) {
      // A project's flag still flags the task (ADR 0025).
      const flagged = own || (row.flagged && !row.own_flag)
      patchRows((rows) => rows.map((other) => (other.id === row.id ? { ...other, own_flag: own, flagged } : other)))
      return settle(await write(`${base}/tasks/${row.id}/flag`, { flagged: own }), t("Could not update task."))
    },

    /** A move; `failure` is what a refused one says (a drop's, by default). */
    async place(row: Pick<Row, "id">, place: Place, failure = t("Could not move that task there.")) {
      patchRows((rows) => placeRow(rows, row.id, place))
      return settle(await write(`${base}/tasks/${row.id}/place`, place), failure, { own: true })
    },

    /**
     * Adds a task under the client's id, shown at once at `place` (last,
     * with none). A refused add takes the row away again, and answers so
     * the caller can give the title back.
     */
    async create(id: string, title: string, place: NewPlace | null, base_row: Partial<Row> = {}) {
      const filed = place?.section_id === undefined || place.parent_id ? {} : { section_id: place.section_id }
      const row = draftRow(id, title, place?.parent_id ?? null, { ...base_row, ...filed })
      patchRows((rows) => insertRow(rows, row, place))
      const result = await write(`${base}/tasks`, {
        task_id: id,
        title,
        command_id: uuidv7(),
        parent_id: place?.parent_id ?? null,
        after_id: place?.after_id ?? null,
        before_id: place?.before_id ?? null,
        ...(place?.section_id === undefined ? {} : { section_id: place.section_id }),
      })
      if (!result.ok) patchRows((rows) => rows.filter((other) => other.id !== id))
      return result
    },
  }
}

