<script lang="ts">
  // The sidebar (MarskalWeb.NavComponents.sidebar): the views, the folders
  // and projects, the tags, and on a phone the account links. Shell.svelte
  // wraps it in the <aside>.
  //
  // The keys move through the view links and both outlines as one list
  // (ADR 0031), as the LiveView outline hook does; in an outline they also
  // collapse, expand, indent, outdent, and move a row among its siblings.
  import { Link, page } from "@inertiajs/svelte"
  import {
    CalendarDays,
    Coffee,
    Download,
    Flag,
    Gauge,
    Inbox,
    List,
    LogOut,
    Settings,
    Tag,
    User as UserIcon,
  } from "@lucide/svelte"
  import type { Snippet } from "svelte"
  import { isMoved, paths } from "../lib/shell"
  import { t } from "../lib/text"
  import type { Current, Inspector, Nav, User } from "../lib/types"
  import AddSection from "./sidebar/AddSection.svelte"
  import { isCollapsed, toggle } from "./sidebar/collapsed.svelte"
  import NavOutline from "./sidebar/NavOutline.svelte"
  import type { Move, Row, SidebarNav } from "./sidebar/types"
  import { move } from "./sidebar/writes"

  let { nav: rawNav, current }: { nav: Nav; current: Current } = $props()

  const nav = $derived(rawNav as unknown as SidebarNav)
  const user = $derived(page.props.user as User)
  const inspector = $derived((page.props.inspector ?? null) as Inspector)
  const badge = $derived(user.name ? t("%{name} (%{email})", { name: user.name, email: user.email }) : user.email)

  // The task list's keys (ADR 0031), as far as they fit here. Enter is the
  // link's own.
  type Action =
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

  const moves: Partial<Record<Action, Move>> = {
    indent: "indent",
    outdent: "outdent",
    "sibling-up": "up",
    "sibling-down": "down",
  }

  function binding(event: KeyboardEvent): Action | "g" | null {
    const cmd = event.metaKey || event.ctrlKey
    if (event.key === "Tab" && !cmd && !event.altKey) return event.shiftKey ? "outdent" : "indent"
    if (cmd && !event.altKey && event.key === "]") return "indent"
    if (cmd && !event.altKey && event.key === "[") return "outdent"
    if (event.altKey && !cmd && event.key === "ArrowUp") return "sibling-up"
    if (event.altKey && !cmd && event.key === "ArrowDown") return "sibling-down"
    if (cmd || event.altKey) return null
    const action = shared[event.key]
    if (action) return action
    if (user.keymap !== "vim") return null
    if (event.key === "g") return "g"
    return vim[event.key] ?? null
  }

  let scope: HTMLElement | undefined = $state()
  let prefix: "g" | null = null
  let prefixTimer = 0

  function clearPrefix() {
    window.clearTimeout(prefixTimer)
    prefix = null
  }

  // Every link the keys stop at, in order. Collapsed rows are not there.
  const stops = () => Array.from(scope?.querySelectorAll<HTMLElement>("[data-nav-stop]") ?? [])

  function rowFor(el: HTMLElement): Row | undefined {
    const rows = el.dataset.type === "tag" ? nav.tags : nav.projects
    return rows.find((row) => row.type === el.dataset.type && row.id === el.dataset.id)
  }

  function run(name: Action, stop: HTMLElement): boolean {
    const el = stop.closest<HTMLElement>(".nav-row")

    if (name.startsWith("move-")) {
      const all = stops()
      const index = all.indexOf(stop)
      const next =
        name === "move-prev"
          ? all[index - 1]
          : name === "move-next"
            ? all[index + 1]
            : name === "move-first"
              ? all[0]
              : all[all.length - 1]
      next?.focus()
      return true
    }

    if (name === "collapse" || name === "expand") {
      const row = el && rowFor(el)
      if (row?.children && (name === "collapse") === !isCollapsed(row)) {
        toggle(row)
        return true
      }
      // Right with nothing to expand goes to the page's list.
      if (name === "expand") {
        window.dispatchEvent(new CustomEvent("marskal:focus-list"))
        return true
      }
      return false
    }

    const to = moves[name]
    const list = el?.closest<HTMLElement>("ul.nav-outline")
    const row = el && rowFor(el)
    if (!to || !row || !list) return false
    move(list.id, row, to)
    return true
  }

  function onkeydown(event: KeyboardEvent) {
    if (document.querySelector("dialog[open]")) return
    if (!(event.target instanceof HTMLElement)) return
    const stop = event.target.closest<HTMLElement>("[data-nav-stop]")
    if (!stop || !scope?.contains(stop)) return

    let name = binding(event)
    const held = prefix
    if (held) {
      clearPrefix()
      if (name === held) name = "move-first"
    }
    if (name === "g") {
      prefix = name
      prefixTimer = window.setTimeout(clearPrefix, 1000)
      event.preventDefault()
      return
    }
    if (!name) return
    // A view link is not in an outline: Tab leaves it as usual.
    const rearranges = name in moves
    if (rearranges && !stop.closest(".nav-row")) return
    if (run(name, stop) || rearranges) event.preventDefault()
  }

  // The sidebar's current row, else its first. Not while it is a closed
  // drawer. The task outline's Left at the top comes here.
  function focusSidebar() {
    const sidebar = document.getElementById("sidebar")
    if (!sidebar || sidebar.hasAttribute("inert") || sidebar.offsetParent === null) return
    const all = stops()
    ;(all.find((el) => el.classList.contains("is-current")) ?? all[0])?.focus()
  }

  $effect(() => {
    window.addEventListener("marskal:focus-sidebar", focusSidebar)
    return () => {
      window.removeEventListener("marskal:focus-sidebar", focusSidebar)
      clearPrefix()
    }
  })
</script>

{#snippet view(key: string, href: string, here: boolean, label: Snippet, inTabBar = false)}
  {@const className = [inTabBar && "in-tab-bar", here && "is-current"].filter(Boolean).join(" ") || undefined}
  {#if isMoved(key)}
    <Link {href} class={className} aria-current={here ? "page" : undefined} data-nav-stop>{@render label()}</Link>
  {:else}
    <a {href} class={className} aria-current={here ? "page" : undefined} data-nav-stop>{@render label()}</a>
  {/if}
{/snippet}

{#snippet inbox()}
  <Inbox class="icon" />
  {t("Inbox")}
  {#if nav.inbox_count > 0}
    <span class="count" id="sidebar-inbox-count"><span class="sr-only">{t("waiting:")}</span>{nav.inbox_count}</span>
  {/if}
{/snippet}
{#snippet open()}<List class="icon" /> {t("Open")}{/snippet}
{#snippet agenda()}<CalendarDays class="icon" /> {t("Agenda")}{/snippet}
{#snippet flagged()}<Flag class="icon" /> {t("Flagged")}{/snippet}
{#snippet review()}
  <Coffee class="icon" />
  {t("Review")}
  {#if nav.review_due > 0}
    <span class="count" id="sidebar-review-count"><span class="sr-only">{t("due:")}</span>{nav.review_due}</span>
  {/if}
{/snippet}
{#snippet imports()}<Download class="icon" /> {t("Import")}{/snippet}
{#snippet untagged()}<Tag class="icon" /> {t("Untagged")}{/snippet}

<!-- svelte-ignore a11y_no_static_element_interactions -->
<div id="sidebar-nav" bind:this={scope} data-nav-scope {onkeydown}>
  <nav class="sidebar-links">
    {@render view("inbox", paths.inbox(), current.nav === "inbox", inbox, true)}
    {@render view("open", paths.open(), current.nav === "open", open, true)}
    {@render view("agenda", paths.agenda(), current.nav === "agenda", agenda, true)}
    {@render view("flagged", paths.flagged(), current.nav === "flagged", flagged, true)}
    {@render view("review", paths.review(), current.nav === "review", review)}
    {@render view("import", "/imports", false, imports)}
  </nav>

  <AddSection kind="folder" id="new-root-folder" />

  {#if nav.empty}<p class="empty">{t("No projects yet.")}</p>{/if}

  <NavOutline id="sidebar-projects" rows={nav.projects} label={t("Folders and projects")} {current} {inspector} />

  <AddSection kind="tag" id="new-root-tag" />
  <NavOutline id="sidebar-tags" rows={nav.tags} label={t("Tags")} {current} {inspector} />
  <ul class="nav-tree">
    <li class="nav-row">
      {@render view("untagged", paths.untagged(), current.nav === "untagged", untagged)}
    </li>
  </ul>
</div>

<div class="sidebar-account">
  <p class="who">
    <span class="user-badge" data-accent={user.accent} role="img" aria-label={badge} title={badge}>
      {#if user.initials}<span aria-hidden="true">{user.initials}</span>{:else}<UserIcon class="icon" aria-hidden="true" />{/if}
    </span>
    <span>
      {#if user.name}<strong>{user.name}</strong>{/if}
      <span>{user.email}</span>
    </span>
  </p>
  {#if user.superuser}<a href="/dev/dashboard"><Gauge class="icon" /> {t("Dashboard")}</a>{/if}
  <a href="/users/settings"><Settings class="icon" /> {t("Settings")}</a>
  <Link href="/users/log-out" method="delete" as="button"><LogOut class="icon" /> {t("Log out")}</Link>
</div>

<p class="sidebar-version">{t("Marskal %{version}", { version: nav.version })}</p>

<style>
  /* Log out is a DELETE, so Inertia renders it as a button; it looks like
     the account links beside it (app.css styles `.sidebar-account a`). */
  .sidebar-account :global(button) {
    display: flex;
    align-items: center;
    gap: 0.4rem;
    min-height: 2.5rem;
    padding: 0;
    border: 0;
    background: none;
    color: var(--text);
    font: inherit;
    text-align: start;
    cursor: pointer;
  }
</style>
