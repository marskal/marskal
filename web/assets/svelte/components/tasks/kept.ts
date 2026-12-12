// Rows a list keeps after they are resolved, until the user leaves
// (MarskalWeb.TaskList): how such a row shows at once, and the server's
// fresh copy of it after (MarskalWeb.TaskListController).
import { request } from "../../lib/live"
import type { Mode, Row, State } from "./rows"

/**
 * `row` resolved to `state`, as it shows before the server answers: the
 * today and overdue marks are for open tasks only (ADR 0006).
 */
export function resolvedRow<T extends Row>(row: T, state: State): T {
  const open = state === "to_do"
  return {
    ...row,
    state,
    planned: row.planned && { ...row.planned, today: open && row.planned.today },
    due: row.due && { ...row.due, overdue: open && row.due.overdue },
  }
}

/** A row below one resolved to `state`, which counts as resolved with it (ADR 0009). */
export function belowResolved<T extends Row>(row: T, state: State): T {
  return { ...row, resolved_above: state !== "to_do" }
}

/**
 * The rows among `ids` that are resolved, by their own state or along with
 * a task or project above, as the server has them now. Rows not resolved
 * (moved, reopened, deleted) are left out.
 */
export async function lingering(ids: string[], mode: Mode): Promise<Row[]> {
  const result = await request("/next/tasks/lingering", { ids, mode })
  return result.ok ? (result.data as { rows: Row[] }).rows : []
}
