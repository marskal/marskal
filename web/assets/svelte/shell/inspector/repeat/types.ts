// The repeat panel's props (MarskalWeb.Shell.RepeatProps) and what its
// endpoints answer (MarskalWeb.Shell.RepeatController).

export type RepeatKind = "task" | "project"

export type Repeat =
  | { status: "none" | "deleted"; kind: RepeatKind; title: string }
  | {
      status: "repeating"
      kind: RepeatKind
      title: string
      series_id: string
      paused: boolean
      summary: string
      /** The latest slot and the two after it, as day labels. */
      upcoming: string[]
      previous_id: string | null
    }

export type RepeatValue = "daily" | "weekly" | "monthly" | "yearly" | "hourly" | "minutely" | "after"
export type Unit = "minutes" | "hours" | "days" | "weeks" | "months" | "years"
export type Anchor = "due" | "planned" | "defer"
export type Ends = "never" | "date" | "count"
export type DayKind =
  | "day"
  | "monday"
  | "tuesday"
  | "wednesday"
  | "thursday"
  | "friday"
  | "saturday"
  | "sunday"
  | "work_day"
  | "weekend_day"

export type Row = { month: number | null; ordinal: number; kind: DayKind }

/** The draft as the server keeps it (RepeatDraft.to_json/1). */
export type Draft = {
  repeat: RepeatValue
  interval: number | string | null
  unit: Unit
  anchor: Anchor
  next: string | null
  ends: Ends
  ends_on: string | null
  end_count: number | string | null
  weekdays: number[]
  rows: Row[]
}

export type Dialog = {
  draft: Draft
  /** Day labels: the first date and the three after it. */
  preview: string[]
  /** Whether the series runs already; then Next is not edited. */
  running: boolean
  /** ISO weekdays in the order the week starts on. */
  week: number[]
  ordinals: Record<DayKind, { value: number; label: string }[]>
}

export type HistoryEntry =
  | { type: "occurrence"; id: string; state: "to_do" | "done" | "dropped"; slot: string; when: string | null }
  | { type: "missed"; count: number; first: string; last: string }
  | { type: "paused"; count: number }

export type History = {
  title: string
  anchor: Anchor
  strength: string
  trend: number[]
  streak: number
  best_streak: number
  done: number
  dropped: number
  missed: number
  rate: string | null
  /** Seconds after the anchor date it is usually done; negative is before. */
  lateness: number | null
  entries: HistoryEntry[]
  more: boolean
}
