// The sidebar's props (MarskalWeb.Shell.NavProps).

export type RowType = "folder" | "project" | "tag"

/** A folder, project, or tag in a flat outline, in outline order. */
export type Row = {
  type: RowType
  id: string
  label: string
  depth: number
  /** Whether the rows below it, one level deeper, are in it. */
  children: boolean
  tone: "done" | "dropped" | "deferred" | null
}

export type SidebarNav = {
  inbox_count: number
  review_due: number
  empty: boolean
  projects: Row[]
  tags: Row[]
  version: string
}

/** The moves the outline keys make (MarskalWeb.Shell.NavController.move/2). */
export type Move = "indent" | "outdent" | "up" | "down"

/** Where a dropped row goes: under `parent_id`, right after `after` (nil: first). */
export type Place = { parent_id: string | null; after: Row | null }
