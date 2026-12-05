// The inspector's props (MarskalWeb.Shell.InspectorProps.build/2), by the
// kind of record selected.

export type State = "to_do" | "done" | "dropped"

/** A tag: its path's segments, its own name last. */
export type TagRef = { id: string; path: string[] }

export type Meta = { created: string | null; updated: string | null; resolved: string | null }

export type DateKey = "defer" | "planned" | "due"

export type DateField = {
  /** What the field shows for the stored instant, or "". */
  text: string
  /** The stored day, ISO, in the user's zone; the calendar marks it. */
  date: string | null
  /** What a blank field goes by instead, from above. */
  inherited: string | null
}

export type Dates = Record<DateKey, DateField> & {
  deferred_indefinitely: boolean
  /** The time a day with no time starts at, per field, for the hint. */
  default_times: string
}

export type Tags = { direct: TagRef[]; inherited: TagRef[] }

export type TaskInspector = {
  type: "task"
  id: string
  title: string
  url: string | null
  url_safe: boolean
  notes: string
  notes_html: string | null
  state: State
  resolved_above: boolean
  flagged: boolean
  flagged_by_project: boolean
  series_open: boolean
  location: { value: string; text: string }
  parent: { id: string; title: string } | null
  tags: Tags
  dates: Dates
  meta: Meta
  repeat: Record<string, unknown> | null
}

export type Review = {
  count: string | null
  unit: string
  words: string | null
  next: string | null
  last: string
}

export type ProjectInspector = {
  type: "project"
  id: string
  title: string
  url: string | null
  url_safe: boolean
  notes: string
  notes_html: string | null
  state: State
  flagged: boolean
  series_open: boolean
  folder_id: string | null
  folders: { id: string; name: string }[]
  tags: Tags
  dates: Dates
  review: Review
  meta: Meta
  repeat: Record<string, unknown> | null
}

export type FolderInspector = {
  type: "folder"
  id: string
  name: string
  state: "active" | "dropped"
  parent_id: string | null
  parents: { id: string; name: string }[]
  meta: Meta
}

export type TagInspector = {
  type: "tag"
  id: string
  name: string
  state: "active" | "on_hold" | "dropped"
  parent_id: string | null
  parents: TagRef[]
  meta: Meta
}

export type AnyInspector = TaskInspector | ProjectInspector | FolderInspector | TagInspector

/** A place a task can move to, from the location field's search. */
export type Location = {
  type: "view" | "project"
  value: string
  path: string[]
  state: State | null
  hidden: boolean
}

export type CalendarMonth = {
  key: DateKey
  month: string
  label: string
  today: string
  weekdays: { short: string; long: string }[]
  weeks: { date: string; day: number; outside: boolean; label: string }[][]
}
