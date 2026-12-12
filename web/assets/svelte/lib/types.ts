// The shared props every Inertia page gets (MarskalWeb.InertiaShared),
// beside its own. The shell reads them from `page.props`.

export type Visibility = "done" | "dropped" | "deferred"

export type User = {
  id: string
  email: string
  name: string | null
  initials: string | null
  accent: string
  superuser: boolean
  keymap: "standard" | "vim"
  week_start: number
  locale: string
  timezone: string
  /** The page the logo and / open (ADR 0023). */
  home: "inbox" | "open" | "agenda" | "flagged"
}

export type SelectionType = "task" | "project" | "folder" | "tag"

/** The sidebar (MarskalWeb.Shell.NavProps). */
export type Nav = {
  inbox_count: number
  review_due: number
  [key: string]: unknown
}

/** The inspector (MarskalWeb.Shell.InspectorProps): nil when closed. */
export type Inspector = {
  type: SelectionType
  id: string
  [key: string]: unknown
} | null

/**
 * Where the page is, for the sidebar and the tab bar to mark: set by each
 * page's controller as the `current` prop.
 */
export type Current = {
  nav: "inbox" | "open" | "agenda" | "flagged" | "review" | "project" | "folder" | "tag" | "untagged" | null
  id?: string | null
}

export type SharedProps = {
  /** A digest of the page's assets: a new one means a deploy (shell/Updated.svelte). */
  assets: string
  user: User
  visibility: Visibility[]
  nav: Nav
  inspector: Inspector
  current?: Current
}
