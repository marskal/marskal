<script lang="ts">
  // The persistent layout every Inertia page renders in (ADR 0043): the
  // header, the sidebar, the page, the inspector, the tab bar, and the
  // dialogs. It stays mounted across visits, so the sidebar keeps its
  // scroll and state. Its layout classes (app-header, sidebar,
  // app-inspector, tab-bar) are styled by app.css, which the LiveView
  // pages' header shares.
  import { Link, page } from "@inertiajs/svelte"
  import { ArrowLeft, CalendarDays, Flag, Inbox, List, Menu, User as UserIcon, X } from "@lucide/svelte"
  import type { Snippet } from "svelte"
  import { drafting } from "../lib/draft.svelte"
  import { closeInspector, inspect, isLiveView, paths } from "../lib/shell"
  import { t } from "../lib/text"
  import type { SharedProps, SelectionType } from "../lib/types"
  import GoTo from "./GoTo.svelte"
  import Inspector from "./Inspector.svelte"
  import KeysHelp from "./KeysHelp.svelte"
  import LogOut from "./LogOut.svelte"
  import QuickCapture from "./QuickCapture.svelte"
  import Sidebar from "./Sidebar.svelte"
  import SidebarResizer from "./SidebarResizer.svelte"
  import TaskMenu from "./TaskMenu.svelte"
  import ThemeToggle from "./ThemeToggle.svelte"
  import Toasts from "./Toasts.svelte"
  import Updated from "./Updated.svelte"
  import VisibilityToggle from "./VisibilityToggle.svelte"

  let { children }: { children: Snippet } = $props()

  const props = $derived(page.props as unknown as SharedProps)
  const user = $derived(props.user)
  const current = $derived(props.current ?? { nav: null })
  // A new task being typed shows in the inspector too (lib/draft.svelte.ts).
  const draft = $derived(drafting.draft)
  const inspectorOpen = $derived((props.inspector !== null && props.inspector !== undefined) || draft !== null)

  // Closing the inspector while it shows a new task drops the task.
  function close() {
    if (draft) draft.cancel()
    else closeInspector()
  }

  const phone = window.matchMedia("(max-width: 720px)")
  const narrow = window.matchMedia("(max-width: 64rem)")
  let isPhone = $state(phone.matches)
  let isNarrow = $state(narrow.matches)
  let navOpen = $state(false)

  let sidebar: HTMLElement | undefined = $state()
  let panel: HTMLElement | undefined = $state()

  $effect(() => {
    const onPhone = () => {
      isPhone = phone.matches
      navOpen = false
    }
    const onNarrow = () => (isNarrow = narrow.matches)
    phone.addEventListener("change", onPhone)
    narrow.addEventListener("change", onNarrow)
    return () => {
      phone.removeEventListener("change", onPhone)
      narrow.removeEventListener("change", onNarrow)
    }
  })

  // On a phone the sidebar is a drawer behind the menu button.
  $effect(() => {
    document.body.classList.toggle("nav-open", navOpen)
    if (navOpen) sidebar?.focus({ preventScroll: true })
  })

  // The tab's title follows the page, as LiveView's live_title does; the
  // root layout sets it only on a full load.
  $effect(() => {
    const title = page.props.title
    document.title = typeof title === "string" && title ? `${title} · Marskal` : "Marskal"
  })

  // A visit closes the drawer.
  $effect(() => {
    void page.url
    navOpen = false
  })

  // Narrow, the inspector is a sheet over the page: it takes focus as it
  // opens. Beside the list, focus stays on the row, so the list keys go on
  // from there (ADR 0031).
  let wasOpen = false
  $effect(() => {
    document.body.classList.toggle("inspector-open", isNarrow && inspectorOpen)
    if (inspectorOpen && !wasOpen && isNarrow) panel?.focus({ preventScroll: true })
    wasOpen = inspectorOpen
  })

  function onkeydown(event: KeyboardEvent) {
    if (event.key !== "Escape" || event.defaultPrevented) return
    if (document.querySelector("dialog[open]")) return
    if (navOpen) {
      event.preventDefault()
      navOpen = false
      return
    }
    // A list's add field and new row handle their own Escape.
    if (event.target instanceof Element && event.target.closest(".add-form, .task-new")) return
    if (!inspectorOpen) return
    event.preventDefault()
    // The new task is only a title so far. Escape drops it, the same as
    // Escape in that title.
    if (draft) return draft.cancel()
    // Closing from inside the inspector hands focus back to its row.
    if (panel?.contains(document.activeElement)) {
      // The row's title is its focus stop; the row comes first in
      // document order, so it is looked for on its own.
      ;(
        document.querySelector<HTMLElement>(".task-row.is-selected button.select") ??
        document.querySelector<HTMLElement>("[data-inspect-id].is-selected")
      )?.focus()
    }
    closeInspector()
  }

  // A click on a row that names a record opens the inspector on it, unless
  // it was on a control or a link inside the row.
  function onclick(event: MouseEvent) {
    if (!(event.target instanceof Element)) return
    if (event.target.closest("a, button, input, select, textarea, label, [data-no-inspect]")) return
    const row = event.target.closest<HTMLElement>("[data-inspect-type][data-inspect-id]")
    if (!row) return
    inspect(row.dataset.inspectType as SelectionType, row.dataset.inspectId!)
  }

  const inspectorTitles: Record<SelectionType, string> = {
    task: t("Task"),
    project: t("Project"),
    folder: t("Folder"),
    tag: t("Tag"),
  }
</script>

<svelte:document {onkeydown} />

<!-- svelte-ignore a11y_click_events_have_key_events, a11y_no_static_element_interactions -->
<div id="app-shell" class={["app", inspectorOpen && "is-inspector-open"]} {onclick}>
  <header class="app-header">
    <button
      type="button"
      class="app-header__menu"
      aria-label={t("Menu")}
      aria-controls="sidebar"
      aria-expanded={navOpen}
      onclick={() => (navOpen = !navOpen)}
    >
      <Menu class="icon" />
    </button>
    <div class="app-header__brand">
      <!-- The user's home view, as / goes to (ADR 0023). -->
      <Link href={paths[user.home]()}>
        <img src="/images/icon.svg" alt="" class="app-header__logo" />
        <span>Marskal</span>
      </Link>
    </div>
    <GoTo button />
    <VisibilityToggle visibility={props.visibility} />
    <ThemeToggle />
    <div class="app-header__account">
      <span
        class="user-badge"
        data-accent={user.accent}
        role="img"
        aria-label={user.name ? t("%{name} (%{email})", { name: user.name, email: user.email }) : user.email}
        title={user.name ? t("%{name} (%{email})", { name: user.name, email: user.email }) : user.email}
      >
        {#if user.initials}<span aria-hidden="true">{user.initials}</span>{:else}<UserIcon class="icon" aria-hidden="true" />{/if}
      </span>
      {#if user.superuser}<a href="/dev/dashboard">{t("Dashboard")}</a>{/if}
      <a href="/users/settings">{t("Settings")}</a>
      <LogOut>{t("Log out")}</LogOut>
    </div>
  </header>

  <div class="app-body has-inspector">
    <!-- A link in the drawer closes it, also one that stays on the page. -->
    <!-- svelte-ignore a11y_click_events_have_key_events, a11y_no_noninteractive_element_interactions -->
    <aside
      bind:this={sidebar}
      id="sidebar"
      class="sidebar"
      tabindex="-1"
      aria-label={t("Projects and tags")}
      inert={isPhone && !navOpen}
      onclick={(event) => {
        if (event.target instanceof Element && event.target.closest("a")) navOpen = false
      }}
    >
      <Sidebar nav={props.nav} {current} />
    </aside>
    <!-- svelte-ignore a11y_click_events_have_key_events, a11y_no_static_element_interactions -->
    <div class="sidebar-backdrop" onclick={() => (navOpen = false)}></div>
    <SidebarResizer />
    <div class="app-main-pane">
      <main class="app-main">
        {@render children()}
      </main>
    </div>
    <!-- svelte-ignore a11y_click_events_have_key_events, a11y_no_static_element_interactions -->
    <div class="app-inspector__backdrop" onclick={close}></div>
    <aside bind:this={panel} class="app-inspector" tabindex="-1" aria-label={t("Inspector")} inert={isNarrow && !inspectorOpen}>
      <div class="app-inspector__chrome">
        <button type="button" class="app-inspector__close" onclick={close}
          aria-label={draft ? t("Cancel new task") : t("Close inspector")}
        >
          <ArrowLeft class="icon app-inspector__back" />
          <X class="icon app-inspector__x" />
        </button>
        <h2 class="app-inspector__title">
          {draft ? t("New task") : props.inspector ? inspectorTitles[props.inspector.type] : t("Details")}
        </h2>
      </div>
      <Inspector inspector={props.inspector} />
    </aside>
  </div>

  <nav class="tab-bar" aria-label={t("Views")}>
    {#snippet tab(key: string, href: string, here: boolean, label: Snippet)}
      {#if !isLiveView(key)}
        <Link {href} class={here ? "is-current" : undefined} aria-current={here ? "page" : undefined}>{@render label()}</Link>
      {:else}
        <a {href} class={here ? "is-current" : undefined} aria-current={here ? "page" : undefined}>{@render label()}</a>
      {/if}
    {/snippet}
    {#snippet inboxLabel()}
      <Inbox class="icon" />
      <span>
        {t("Inbox")}
        {#if props.nav.inbox_count > 0}
          <span class="count"><span class="sr-only">{t("waiting:")}</span>{props.nav.inbox_count}</span>
        {/if}
      </span>
    {/snippet}
    {#snippet openLabel()}<List class="icon" /> {t("Open")}{/snippet}
    {#snippet agendaLabel()}<CalendarDays class="icon" /> {t("Agenda")}{/snippet}
    {#snippet flaggedLabel()}<Flag class="icon" /> {t("Flagged")}{/snippet}
    {@render tab("inbox", paths.inbox(), current.nav === "inbox", inboxLabel)}
    {@render tab("open", paths.open(), current.nav === "open", openLabel)}
    {@render tab("agenda", paths.agenda(), current.nav === "agenda", agendaLabel)}
    {@render tab("flagged", paths.flagged(), current.nav === "flagged", flaggedLabel)}
  </nav>

  <KeysHelp keymap={user.keymap} />
  <GoTo />
  {#if current.nav !== "inbox"}<QuickCapture />{/if}
</div>

<TaskMenu />
<Toasts />
<Updated />
