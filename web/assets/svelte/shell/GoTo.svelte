<script lang="ts">
  // Go to a view, folder, project, or tag by typing part of its name
  // (ADR 0033). Cmd-K or Ctrl-K, or `/`, opens it from any page, and so
  // does the button in the header (`<GoTo button />`, which asks the
  // dialog to open). Opening loads the targets on the server, which matches
  // and ranks each query in memory (MarskalWeb.SearchChannel); a blank
  // query lists the views.
  //
  // The dialog is a combobox: focus stays in the field, and the arrow keys
  // move the selected option, which Enter follows.
  import { page as inertiaPage, router } from "@inertiajs/svelte"
  import {
    CalendarDays,
    Circle,
    CircleCheckBig,
    CircleOff,
    Coffee,
    Download,
    Flag,
    Folder,
    Inbox,
    List,
    Search,
    Settings,
    Tag,
  } from "@lucide/svelte"
  import { lightDismiss } from "../lib/dialog"
  import { goToKey } from "../lib/keymap"
  import { search as searchFor } from "../lib/search"
  import { isMoved, paths } from "../lib/shell"
  import { t } from "../lib/text"
  import type { SharedProps } from "../lib/types"
  import type { Target } from "./goto/types"

  let { button = false }: { button?: boolean } = $props()

  const openEvent = "marskal:go-to"

  // Where the inspector is a pane beside the page: a record opens with it
  // there, and alone where it would be a sheet over the page.
  const narrow = window.matchMedia("(max-width: 64rem)")

  let dialog: HTMLDialogElement | undefined = $state()
  let input: HTMLInputElement | undefined = $state()
  let query = $state("")
  let results: Target[] = $state([])
  let loaded = $state(false)
  let active: string | null = $state(null)
  // The views, as the last open answered them: a new open shows them at once.
  let views: Target[] = []
  const goTo = searchFor<{ results: Target[] }>("go_to")

  const optionId = (target: Target) => `go-to-${target.type}-${target.id}`

  // A record's page and the key that says whether it has moved to Inertia.
  function place(target: Target): { href: string; page: string } {
    switch (target.type) {
      case "view":
        switch (target.id) {
          case "inbox":
            return { href: paths.inbox(), page: "inbox" }
          case "open":
            return { href: paths.open(), page: "open" }
          case "agenda":
            return { href: paths.agenda(), page: "agenda" }
          case "flagged":
            return { href: paths.flagged(), page: "flagged" }
          case "review":
            return { href: paths.review(), page: "review" }
          case "untagged":
            return { href: paths.untagged(), page: "untagged" }
          case "import":
            return { href: "/imports", page: "import" }
          default:
            return { href: "/users/settings", page: "settings" }
        }
      case "project":
        return { href: withInspector(paths.project(target.id), "project", target.id), page: "project" }
      case "folder":
        return { href: withInspector(paths.folder(target.id), "folder", target.id), page: "folder" }
      case "tag":
        return { href: withInspector(paths.tag(target.id), "tag", target.id), page: "tag" }
    }
  }

  // As the sidebar's link does: the page with the inspector on the record.
  function withInspector(path: string, key: string, id: string) {
    return narrow.matches ? path : `${path}?${new URLSearchParams({ [key]: id })}`
  }

  function show(found: Target[]) {
    results = found
    loaded = true
    // New results keep the selected option if it is still there.
    if (!results.some((target) => optionId(target) === active)) active = results[0] ? optionId(results[0]) : null
  }

  // Offline, or overtaken by a newer query: the last results stay.
  async function search(text: string) {
    const answer = await goTo.query(text)
    if (answer) show(answer.results)
  }

  async function open() {
    if (!dialog || !input) return
    query = ""
    active = null
    results = views
    loaded = views.length > 0
    dialog.showModal()
    input.focus()
    const visibility = (inertiaPage.props as unknown as SharedProps).visibility.join(",")
    const answer = await goTo.open({ visibility })
    if (!answer) return
    views = answer.results
    // Typed before the targets loaded: match it now.
    if (query.trim() === "") show(answer.results)
    else search(query)
  }

  // Follows a result as a link would: an Inertia visit to a page that has
  // moved, a full load of one that has not.
  function go(target: Target) {
    const { href, page } = place(target)
    dialog?.close()
    if (isMoved(page)) router.visit(href)
    else window.location.assign(href)
  }

  function onDocumentKeydown(event: KeyboardEvent) {
    if (event.defaultPrevented) return
    const key = goToKey(event)
    if (!key) return
    if (key === "slash" && document.querySelector("dialog[open]")) return
    event.preventDefault()
    if (dialog?.open) input?.select()
    else open()
  }

  $effect(() => {
    if (button) return
    window.addEventListener(openEvent, open)
    document.addEventListener("keydown", onDocumentKeydown)
    return () => {
      window.removeEventListener(openEvent, open)
      document.removeEventListener("keydown", onDocumentKeydown)
    }
  })

  // The selected option stays in view.
  $effect(() => {
    if (active) document.getElementById(active)?.scrollIntoView({ block: "nearest" })
  })

  function onkeydown(event: KeyboardEvent) {
    if (event.key === "ArrowDown" || event.key === "ArrowUp") {
      event.preventDefault()
      const index = results.findIndex((target) => optionId(target) === active)
      const step = event.key === "ArrowDown" ? 1 : -1
      const next = results[(index + step + results.length) % results.length]
      if (next) active = optionId(next)
    } else if (event.key === "Enter") {
      event.preventDefault()
      // An Enter that confirms IME input is not a choice. Safari clears
      // isComposing first, but sends keyCode 229.
      if (event.isComposing || event.keyCode === 229) return
      const target = results.find((each) => optionId(each) === active)
      if (target) go(target)
    }
  }

  // A plain click follows the result here; one that opens a new tab or
  // window is the browser's.
  function onclick(event: MouseEvent, target: Target) {
    if (event.button !== 0 || event.metaKey || event.ctrlKey || event.shiftKey || event.altKey) {
      dialog?.close()
      return
    }
    event.preventDefault()
    go(target)
  }

  // A resolved target says so; a deferred one, or one in a dropped folder,
  // is only dimmed.
  function stateLabel(target: Target): string | null {
    if (!target.hidden) return null
    if (target.state === "done") return t("Done")
    if (target.state === "dropped") return t("Dropped")
    return null
  }

  const viewIcons = {
    inbox: Inbox,
    open: List,
    agenda: CalendarDays,
    flagged: Flag,
    review: Coffee,
    untagged: Tag,
    import: Download,
    settings: Settings,
  }

  function icon(target: Target) {
    if (target.type === "view") return viewIcons[target.id as keyof typeof viewIcons] ?? Circle
    if (target.type === "folder") return Folder
    if (target.type === "tag") return Tag
    if (target.state === "done") return CircleCheckBig
    if (target.state === "dropped") return CircleOff
    return Circle
  }
</script>

{#if button}
  <button type="button" class="go-to-button" title={t("Go to")} onclick={() => window.dispatchEvent(new Event(openEvent))}>
    <Search class="icon" />
    <span class="label">{t("Go to…")}</span>
    <kbd aria-hidden="true">/</kbd>
  </button>
{:else}
  <div id="go-to" class="go-to">
    <dialog bind:this={dialog} id="go-to-dialog" aria-label={t("Go to")} closedby="any" {@attach lightDismiss}>
      <form id="go-to-form" onsubmit={(event) => event.preventDefault()}>
        <Search class="icon" />
        <input
          bind:this={input}
          bind:value={query}
          oninput={() => search(query)}
          {onkeydown}
          type="text"
          id="go-to-query"
          name="query"
          placeholder={t("Go to a view, project, folder, or tag")}
          aria-label={t("Go to")}
          role="combobox"
          aria-expanded="true"
          aria-controls="go-to-results"
          aria-autocomplete="list"
          aria-activedescendant={active ?? undefined}
          autocomplete="off"
          autocapitalize="off"
          spellcheck="false"
          enterkeyhint="go"
        />
      </form>
      <ul id="go-to-results" role="listbox" aria-label={t("Places")}>
        {#each results as target (optionId(target))}
          {@const Icon = icon(target)}
          {@const label = stateLabel(target)}
          <li
            id={optionId(target)}
            role="option"
            class={target.hidden ? "is-hidden" : undefined}
            aria-selected={optionId(target) === active}
            onpointermove={() => (active = optionId(target))}
          >
            <a href={place(target).href} tabindex="-1" onclick={(event) => onclick(event, target)}>
              <Icon class="icon" />
              <span class="path">
                {#each target.path.slice(0, -1) as segment, index (index)}
                  <span class="ancestor">{segment}</span>
                  <span class="sep" aria-hidden="true">›</span>
                {/each}
                <span class="name">{target.path[target.path.length - 1]}</span>
              </span>
              {#if label}<span class="state">{label}</span>{/if}
            </a>
          </li>
        {/each}
      </ul>
      {#if loaded && results.length === 0}<p class="empty">{t("Nothing matches.")}</p>{/if}
    </dialog>
  </div>
{/if}

<style>
  .go-to dialog {
    width: min(100% - 2rem, 36rem);
    max-height: min(100% - 4rem, 32rem);
    margin: 4rem auto auto;
    padding: 0;
    border: 1px solid var(--border);
    border-radius: 12px;
    background: var(--surface);
    color: var(--text);
  }

  .go-to dialog[open] {
    display: flex;
    flex-direction: column;
  }

  .go-to dialog::backdrop {
    background: var(--scrim);
  }

  form {
    display: flex;
    align-items: center;
    gap: 0.5rem;
    padding: 0.5rem 0.75rem;
    border-bottom: 1px solid var(--border);
  }

  form :global(.icon) {
    flex-shrink: 0;
    color: var(--muted);
  }

  input {
    flex: 1;
    min-width: 0;
    padding: 0.5rem 0;
    border: 0;
    background: transparent;
    color: inherit;
    font: inherit;
    font-size: 1.0625rem;
  }

  input:focus {
    outline: none;
  }

  ul {
    margin: 0;
    padding: 0.375rem;
    overflow-y: auto;
    list-style: none;
  }

  a {
    display: flex;
    align-items: center;
    gap: 0.5rem;
    min-height: 2.5rem;
    padding: 0.25rem 0.625rem;
    border-radius: var(--radius);
    color: var(--text);
    text-decoration: none;
  }

  a > :global(.icon) {
    flex-shrink: 0;
    color: var(--muted);
  }

  [aria-selected="true"] > a {
    background: var(--accent-tint-strong);
  }

  .path {
    display: inline-flex;
    flex-wrap: wrap;
    align-items: baseline;
    gap: 0 0.3em;
    min-width: 0;
  }

  .ancestor,
  .sep,
  .state {
    color: var(--muted);
  }

  .is-hidden .name {
    color: var(--muted);
  }

  .state {
    margin-left: auto;
    font-size: 0.875em;
  }

  .empty {
    margin: 0;
    padding: 1rem;
    color: var(--muted);
  }

  .go-to-button {
    display: inline-flex;
    align-items: center;
    gap: 0.5rem;
    min-width: 12rem;
    padding: 0.25rem 0.375rem 0.25rem 0.625rem;
    border: 1px solid var(--border);
    border-radius: var(--radius);
    background: var(--bg);
    color: var(--muted);
    font: inherit;
  }

  .go-to-button:hover {
    color: var(--text);
  }

  kbd {
    margin-left: auto;
    padding: 0 0.4em;
    border: 1px solid var(--border);
    border-radius: 0.3em;
    font: inherit;
    font-size: 0.875em;
  }

  @media (max-width: 720px) {
    .go-to dialog {
      margin-top: 1rem;
    }

    .go-to-button {
      justify-content: center;
      min-width: 0;
      width: 2.75rem;
      height: 2.75rem;
      margin: -0.25rem 0;
      padding: 0;
      border: 0;
      background: transparent;
      color: var(--text);
    }

    .label,
    kbd {
      display: none;
    }
  }
</style>
