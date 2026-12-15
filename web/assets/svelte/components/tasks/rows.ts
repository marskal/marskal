// A task list's rows (MarskalWeb.TaskProps), and the outline arithmetic the
// list does on them: depth, collapse, the window, kept resolved rows, and
// where a move puts a task, so a write shows before the server answers.

export type State = "to_do" | "done" | "dropped"

export type RowTag = { id: string; path: string[]; state: "active" | "on_hold" | "dropped"; inherited: boolean }

export type Row = {
  id: string
  title: string
  state: State
  parent_id: string | null
  /** The parent's title, for a flat list's breadcrumb. */
  crumb: string | null
  inbox: boolean
  project_id: string | null
  /** The section a project's root task is filed in (ADR 0041). */
  section_id: string | null
  url: string | null
  url_safe: boolean
  notes_html: string | null
  /** The task's own flag; `flagged` counts its project's too (ADR 0025). */
  own_flag: boolean
  flagged: boolean
  repeating: boolean
  unavailable: boolean
  /** Resolved along with a task or project above (ADR 0009). */
  resolved_above: boolean
  tags: RowTag[]
  /** Deferred (ADR 0006); `until` is set when it ends at a time. */
  deferred: { until: string | null } | null
  planned: { text: string; today: boolean; inherited: boolean } | null
  due: { text: string; overdue: boolean; inherited: boolean } | null
}

/** How a list orders and nests its rows (MarskalWeb.TaskProps.rows/3). */
export type Mode = "flat" | "outline" | "nested"

/** A row as the list shows it: its depth, and whether it has subtasks. */
export type Shown = { row: Row; depth: number; children: boolean }

/**
 * Where a task goes: under `parent_id`, right after `after_id` (nil:
 * first). At the top of a project, first goes in `section_id` when it is
 * given (nil: the backlog), and `state` reopens a Done card (ADR 0041).
 */
export type Place = { parent_id: string | null; after_id: string | null; section_id?: string | null; state?: "to_do" }

/**
 * A new task's place: as `Place`, or right before `before_id`. A root with
 * neither goes last.
 */
export type NewPlace = {
  parent_id: string | null
  after_id?: string | null
  before_id?: string | null
  section_id?: string | null
}

/** A row for a task the client is adding, until the server's takes its place. */
export function draftRow(id: string, title: string, parent_id: string | null, base: Partial<Row> = {}): Row {
  return {
    id,
    title,
    state: "to_do",
    parent_id,
    crumb: null,
    inbox: false,
    project_id: null,
    section_id: null,
    url: null,
    url_safe: false,
    notes_html: null,
    own_flag: false,
    flagged: false,
    repeating: false,
    unavailable: false,
    resolved_above: false,
    tags: [],
    deferred: null,
    planned: null,
    due: null,
    ...base,
  }
}

/**
 * Each row with its depth and whether it has subtasks, in list order. A
 * flat list has none. In an outline a row is one deeper than its parent,
 * which comes before it; a row whose parent is not listed starts at the top.
 */
export function shape(rows: Row[], mode: Mode): Shown[] {
  if (mode === "flat") return rows.map((row) => ({ row, depth: 0, children: false }))
  const depth = new Map<string, number>()
  const parents = new Set(rows.map((row) => row.parent_id))
  return rows.map((row) => {
    const above = row.parent_id ? depth.get(row.parent_id) : undefined
    const d = above === undefined ? 0 : above + 1
    depth.set(row.id, d)
    return { row, depth: d, children: parents.has(row.id) }
  })
}

/** `shown` without what a collapsed row holds. */
export function uncollapsed(shown: Shown[], collapsed: Set<string>): Shown[] {
  const out: Shown[] = []
  let hideBelow = Infinity
  for (const item of shown) {
    if (item.depth > hideBelow) continue
    hideBelow = Infinity
    out.push(item)
    if (item.children && collapsed.has(item.row.id)) hideBelow = item.depth
  }
  return out
}

/**
 * The top `limit` rows, and whether more follow. The cut stops before the
 * next row, unless that row is inside the subtree of the last one shown:
 * an expanded parent keeps the subtasks that follow it.
 */
export function windowed(shown: Shown[], limit: number | null): { rows: Shown[]; more: boolean } {
  if (limit === null || shown.length <= limit) return { rows: shown, more: false }
  const last = shown[limit - 1]
  let end = limit
  if (last) while (end < shown.length && shown[end]!.depth > last.depth) end++
  return { rows: shown.slice(0, end), more: end < shown.length }
}

/**
 * `fresh`, with the rows the user resolved on this page put back after the
 * row they followed in `shown`, so a slip can be undone in place. The same
 * rule as `MarskalWeb.TaskList.merge/4`, kept on the client.
 */
export function keepResolved<T extends Row>(shown: T[], fresh: T[], resolved: Map<string, T>): T[] {
  const freshIds = new Set(fresh.map((row) => row.id))
  const after = new Map<string, T[]>()
  let anchor = ""

  for (const row of shown) {
    const kept = !freshIds.has(row.id) && resolved.get(row.id)
    if (kept) after.set(anchor, [...(after.get(anchor) ?? []), kept])
    else if (freshIds.has(row.id)) anchor = row.id
  }

  if (after.size === 0) return fresh
  return [...(after.get("") ?? []), ...fresh.flatMap((row) => [row, ...(after.get(row.id) ?? [])])]
}

/** Whether `id` is `ancestor` or below it. */
export function within(rows: Row[], id: string, ancestor: string): boolean {
  const parents = new Map(rows.map((row) => [row.id, row.parent_id]))
  for (let at: string | null | undefined = id; at; at = parents.get(at)) if (at === ancestor) return true
  return false
}

/** `id` and the rows below it, in outline order. */
export function subtree(rows: Row[], id: string): Row[] {
  const ids = new Set([id])
  const out: Row[] = []
  for (const row of rows) {
    if (ids.has(row.id) || (row.parent_id && ids.has(row.parent_id))) {
      ids.add(row.id)
      out.push(row)
    }
  }
  return out
}

/** Where the row after `after_id`'s subtree is in `rows` (or the parent's first child's). */
function indexAfter(rows: Row[], parent_id: string | null, after_id: string | null | undefined): number {
  if (after_id) {
    const below = new Set([after_id])
    let index = rows.findIndex((row) => row.id === after_id) + 1
    while (index > 0 && index < rows.length && below.has(rows[index]!.parent_id ?? "")) below.add(rows[index++]!.id)
    return index
  }
  return parent_id ? rows.findIndex((row) => row.id === parent_id) + 1 : 0
}

/**
 * `rows`, in outline order, with `id` and its subtree moved to `place`:
 * what the server will answer, shown before it does.
 */
export function placeRow(rows: Row[], id: string, { parent_id, after_id, section_id, state }: Place): Row[] {
  const moving = new Set(subtree(rows, id).map((row) => row.id))
  const after = after_id ? rows.find((row) => row.id === after_id) : undefined
  // At the top of a project the section goes with the place; below, none.
  const section = parent_id ? null : after ? after.section_id : section_id
  const moved = (row: Row): Row => ({
    ...row,
    parent_id,
    ...(section === undefined ? {} : { section_id: section }),
    ...(state ? { state } : {}),
  })
  const block = rows.filter((row) => moving.has(row.id)).map((row) => (row.id === id ? moved(row) : row))
  const rest = rows.filter((row) => !moving.has(row.id))
  const index = indexAfter(rest, parent_id, after_id)
  return [...rest.slice(0, index), ...block, ...rest.slice(index)]
}

/** `rows` with a new one at `place`; with no place given, last. */
export function insertRow(rows: Row[], row: Row, place: NewPlace | null): Row[] {
  if (!place || (!place.parent_id && !place.after_id && !place.before_id)) return [...rows, row]
  let index: number
  if (place.before_id) index = rows.findIndex((other) => other.id === place.before_id)
  else index = indexAfter(rows, place.parent_id, place.after_id)
  if (index < 0) index = rows.length
  return [...rows.slice(0, index), row, ...rows.slice(index)]
}

/** A row and the sibling list it sits in, as the outline has them. */
export type Node = { row: Row; children: Node[] }

export function tree(rows: Row[]): Node[] {
  const nodes = new Map(rows.map((row) => [row.id, { row, children: [] as Node[] }]))
  const roots: Node[] = []
  for (const node of nodes.values()) {
    const parent = node.row.parent_id && nodes.get(node.row.parent_id)
    if (parent) parent.children.push(node)
    else roots.push(node)
  }
  return roots
}

/** Each row's sibling list, by id. */
export function siblingGroups(rows: Row[]): Map<string, Node[]> {
  const groups = new Map<string, Node[]>()
  const walk = (nodes: Node[]) => {
    for (const node of nodes) {
      groups.set(node.row.id, nodes)
      walk(node.children)
    }
  }
  walk(tree(rows))
  return groups
}

/**
 * `rows`, in outline order, by the section each root is filed in: `null`
 * for the backlog, and for a section not in `sections`, such as one just
 * removed. Subtasks go with their root (ADR 0041).
 */
export function bySection(rows: Row[], sections: string[]): Map<string | null, Row[]> {
  const known = new Set(sections)
  const groups = new Map<string | null, Row[]>([[null, []], ...sections.map((id): [string, Row[]] => [id, []])])
  const of = new Map<string, string | null>()
  for (const row of rows) {
    const parent = row.parent_id ? of.get(row.parent_id) : undefined
    const key = parent !== undefined ? parent : row.section_id && known.has(row.section_id) ? row.section_id : null
    of.set(row.id, key)
    groups.get(key)!.push(row)
  }
  return groups
}
