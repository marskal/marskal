<script lang="ts">
  // The project page: its folder, the review bar
  // when it is opened from the Review view (`?review=1`, ADR 0026), the
  // heading with its counts and the List / Board switch, the URL and notes,
  // the tasks as a list (with a heading per section) or a board (ADR 0041),
  // and the empty and resolved states. The key `s` adds a section.
  //
  // Props come from MarskalWeb.ProjectPageController.show/2, and are live:
  // Inertia reloads them when a change arrives from elsewhere. Writes are
  // JSON calls that answer with the fresh props (lib/live.ts).
  import { page, router } from "@inertiajs/svelte"
  import {
    Archive,
    CircleCheckBig,
    Columns3,
    Info,
    List,
    ListChecks,
    Square,
    SquareCheckBig,
    SquareOff,
  } from "@lucide/svelte"
  import Board from "../../components/board/Board.svelte"
  import ProjectList from "../../components/board/ProjectList.svelte"
  import { sectionWrites as makeSectionWrites, type Section } from "../../components/board/sections"
  import EmptyState from "../../components/EmptyState.svelte"
  import Notes from "../../components/Notes.svelte"
  import type { Row, State } from "../../components/tasks/rows"
  import { taskWrites } from "../../components/tasks/writes"
  import { addSectionKey } from "../../lib/keymap"
  import { reloadLive, write } from "../../lib/live"
  import { inspect, paths } from "../../lib/shell"
  import { nt, t } from "../../lib/text"
  import { toast } from "../../lib/toast.svelte"
  import type { SharedProps } from "../../lib/types"
  import UrlLink from "../../shell/inspector/UrlLink.svelte"

  type Counts = { to_do: number; done: number; dropped: number; total: number }
  type Layout = "list" | "board"
  type Props = {
    project: {
      id: string
      title: string
      state: State
      layout: Layout
      url: string | null
      url_safe: boolean
      notes_html: string | null
      folder: { id: string; name: string } | null
      review: { due: boolean; next: string | null }
    } | null
    counts: Counts
    tasks: Row[]
    sections: Section[]
    /** The board's Done column (ADR 0041); a list has none. */
    done: Row[]
  }

  let { project, counts, tasks, sections, done }: Props = $props()

  const shared = $derived(page.props as unknown as SharedProps)
  const base = $derived(project ? `/projects/${project.id}` : "")
  const writes = $derived(taskWrites(base))
  const sectionWrites = $derived(makeSectionWrites(base))
  const board = $derived(project?.layout === "board")
  const place = $derived({ project_id: project?.id ?? null, inbox: false })

  // `?review=1` is the project opened from the Review view (ADR 0026).
  const reviewing = $derived(new URL(page.url, window.location.origin).searchParams.get("review") === "1")
  const inspected = $derived(shared.inspector?.type === "project" && shared.inspector.id === project?.id)
  const open = $derived(tasks.length > 0)

  // A project deleted elsewhere leaves the page.
  $effect(() => {
    if (project === null) window.location.assign(paths.open())
  })

  let view: { addSection: () => void } | undefined = $state()

  // `s` adds a section, on either layout.
  function onkeydown(event: KeyboardEvent) {
    if (event.defaultPrevented || document.querySelector("dialog[open]") || !addSectionKey(event)) return
    if (!view) return
    event.preventDefault()
    view.addSection()
  }

  async function setLayout(layout: Layout) {
    if (!project || project.layout === layout) return
    router.replaceProp("project", (old: NonNullable<Props["project"]>) => ({ ...old, layout }))
    const result = await write(`${base}/layout`, { layout })
    if (!result.ok) {
      toast("error", result.errors.message ?? t("Could not update project."))
      reloadLive()
    }
  }

  async function setProjectState(state: State) {
    if (!project) return
    const result = await write(`${base}/state`, { state })
    if (!result.ok) toast("error", result.errors.message ?? t("Could not update project."))
  }

  // Marking it reviewed moves on to the next project due, or back to the
  // Review view after the last.
  async function markReviewed() {
    const result = await write(`${base}/reviewed`, {})
    if (!result.ok) {
      toast("error", result.errors.message ?? t("Could not mark it reviewed."))
      return
    }
    router.visit(result.data.to as string)
  }

  // The folder's page with the inspector open on it; where the inspector
  // would be a sheet over the page, only the page.
  const narrow = window.matchMedia("(max-width: 64rem)")
  function folderHref(id: string) {
    return `${paths.folder(id)}?folder=${encodeURIComponent(id)}`
  }
  function onFolderClick(event: MouseEvent, id: string) {
    if (narrow.matches) {
      event.preventDefault()
      window.location.assign(paths.folder(id))
    } else {
      event.preventDefault()
      router.visit(folderHref(id))
    }
  }

  const shownCounts = $derived(
    [
      { state: "open", n: counts.to_do, label: t("Open") },
      { state: "dropped", n: counts.dropped, label: t("Dropped") },
      { state: "done", n: counts.done, label: t("Done") },
    ].filter((part) => part.n > 0),
  )

  // What a screen reader hears for the counts: one whole sentence each.
  function summaryLabel({ total, to_do: o, dropped: dr, done: dn }: Counts): string {
    const n = { open: o, dropped: dr, done: dn }
    if (o > 0 && dr > 0 && dn > 0)
      return nt(
        "1 task: %{open} open, %{dropped} dropped, and %{done} done",
        "%{count} tasks: %{open} open, %{dropped} dropped, and %{done} done",
        total,
        n,
      )
    if (o > 0 && dr > 0 && dn === 0)
      return nt("1 task: %{open} open and %{dropped} dropped", "%{count} tasks: %{open} open and %{dropped} dropped", total, n)
    if (o > 0 && dr === 0 && dn > 0)
      return nt("1 task: %{open} open and %{done} done", "%{count} tasks: %{open} open and %{done} done", total, n)
    if (o === 0 && dr > 0 && dn > 0)
      return nt("1 task: %{dropped} dropped and %{done} done", "%{count} tasks: %{dropped} dropped and %{done} done", total, n)
    if (o > 0 && dr === 0 && dn === 0) return nt("1 task: %{open} open", "%{count} tasks: %{open} open", total, n)
    if (o === 0 && dr > 0 && dn === 0) return nt("1 task: %{dropped} dropped", "%{count} tasks: %{dropped} dropped", total, n)
    if (o === 0 && dr === 0 && dn > 0) return nt("1 task: %{done} done", "%{count} tasks: %{done} done", total, n)
    return nt("1 task", "%{count} tasks", total)
  }
</script>

<svelte:window {onkeydown} />

{#if project}
  {#if project.folder}
    <p class="lede">
      <a href={folderHref(project.folder.id)} data-opens-inspector onclick={(event) => onFolderClick(event, project.folder!.id)}
        >{project.folder.name}</a
      >
    </p>
  {/if}

  {#if reviewing}
    <section id="project-review" class="review-bar" aria-label={t("Review")}>
      <span class="text">
        {#if project.review.due}
          {t("Due for review. Look over its tasks, then mark it reviewed.")}
        {:else if project.review.next}
          {t("Next review %{day}.", { day: project.review.next })}
        {:else}
          {t("This project is not reviewed.")}
        {/if}
      </span>
      {#if project.review.due}
        <button type="button" id="project-reviewed" class="btn-primary" onclick={markReviewed}>{t("Mark reviewed")}</button>
      {/if}
      <a href={paths.review()}>{t("Back to Review")}</a>
    </section>
  {/if}

  <div class="page-heading">
    <div class="page-heading__main">
      <h1>{project.title}</h1>
      <span id="project-summary" class="project-summary">
        <span class="sr-only">{summaryLabel(counts)}</span>
        <span class="line" aria-hidden="true">
          <span class="total">{nt("1 task", "%{count} tasks", counts.total)}</span>
          {#if shownCounts.length > 0}
            <span class="counts">
              <span class="paren">(</span>
              {#each shownCounts as part, index (part.state)}
                <span class="part">
                  {#if index > 0}<span class="sep">/</span>{/if}
                  <span class={["count", `count--${part.state}`]} title={part.label}>
                    {#if part.state === "open"}<Square class="icon" />{:else if part.state === "dropped"}<SquareOff
                        class="icon"
                      />{:else}<SquareCheckBig class="icon" />{/if}
                    <span class="n">{part.n}</span>
                  </span>
                </span>
              {/each}
              <span class="paren">)</span>
            </span>
          {/if}
        </span>
      </span>
    </div>
    <div id="project-layout" class="layout-switch" role="group" aria-label={t("Layout")}>
      <button type="button" id="project-layout-list" aria-pressed={!board} onclick={() => setLayout("list")}>
        <List class="icon" aria-hidden="true" />
        <span class="layout-switch__name">{t("List")}</span>
      </button>
      <button type="button" id="project-layout-board" aria-pressed={board} onclick={() => setLayout("board")}>
        <Columns3 class="icon" aria-hidden="true" />
        <span class="layout-switch__name">{t("Board")}</span>
      </button>
    </div>
    {#if !inspected}
      <button type="button" class="page-heading__details" onclick={() => inspect("project", project.id)}>
        <Info class="icon" />
        {t("Details")}
      </button>
    {/if}
  </div>

  {#if project.url && project.url_safe}
    <p class="lede"><UrlLink url={project.url} safe={project.url_safe} text /></p>
  {/if}
  {#if project.notes_html}<Notes html={project.notes_html} class="lede notes" />{/if}

  {#key project.id}
    {#if board}
      <Board bind:this={view} projectId={project.id} {tasks} {done} {sections} {writes} {sectionWrites} {place} />
    {:else}
      <ProjectList bind:this={view} projectId={project.id} {tasks} {sections} {writes} {sectionWrites} {place} />
    {/if}
  {/key}

  {#if !open && project.state !== "to_do"}
    <EmptyState id="project-resolved" title={project.state === "done" ? t("This project is done") : t("This project is dropped")}>
      {#snippet icon()}<Archive class="icon" />{/snippet}
      {t("Its tasks are resolved along with it.")}
      {#snippet actions()}
        <button type="button" onclick={() => setProjectState("to_do")}>{t("Reopen")}</button>
      {/snippet}
    </EmptyState>
  {:else if !open && counts.to_do > 0}
    <p id="project-hidden" class="empty">{t("Its tasks still to do are deferred. Show deferred to see them.")}</p>
  {:else if !open && counts.total > 0}
    <EmptyState id="project-finished" title={t("Nothing left to do")}>
      {#snippet icon()}<CircleCheckBig class="icon" />{/snippet}
      {t("Every task here is resolved. Is the project done too?")}
      {#snippet actions()}
        <button type="button" class="btn-primary" onclick={() => setProjectState("done")}>{t("Mark project done")}</button>
        <button type="button" onclick={() => setProjectState("dropped")}>{t("Drop project")}</button>
      {/snippet}
    </EmptyState>
  {:else if !open && !board && sections.length === 0}
    <EmptyState id="project-empty" title={t("No tasks yet")}>
      {#snippet icon()}<ListChecks class="icon" />{/snippet}
      {t("What is the next thing to do? Add it above.")}
    </EmptyState>
  {/if}
{/if}

<style>
  /* A board takes the width there is; it scrolls inside itself. */
  :global(.app-main:has(#project-board)) {
    max-width: none;
    min-width: 0;
  }

  .layout-switch {
    display: inline-flex;
    flex: 0 0 auto;
    align-self: center;
    gap: 0.1rem;
    padding: 0.15rem;
    border: 1px solid var(--border);
    border-radius: 8px;
  }

  .layout-switch button {
    display: inline-flex;
    align-items: center;
    gap: 0.3rem;
    height: 1.75rem;
    padding: 0 0.5rem;
    border: 0;
    border-radius: 6px;
    background: transparent;
    color: var(--muted);
    font-size: 0.875rem;
  }

  .layout-switch button:hover {
    color: var(--text);
  }

  .layout-switch button[aria-pressed="true"] {
    background: var(--accent-tint-strong);
    color: var(--accent);
  }

  @media (max-width: 48rem) {
    .layout-switch__name {
      display: none;
    }
  }

  .review-bar {
    display: flex;
    flex-wrap: wrap;
    align-items: center;
    gap: 0.5rem 1rem;
    margin-bottom: 1rem;
    padding: 0.6rem 0.9rem;
    border: 1px solid var(--border);
    border-radius: var(--radius);
    background: var(--notice-bg);
  }

  .review-bar .text {
    flex: 1 1 auto;
  }

  .project-summary {
    display: flex;
    flex: 0 0 auto;
    align-items: baseline;
    max-width: 100%;
    min-width: 0;
    color: var(--muted);
    font-size: 1rem;
    font-weight: 400;
    line-height: 1.5;
    font-variant-numeric: tabular-nums;
  }

  .line,
  .counts,
  .part,
  .count {
    display: inline-flex;
    align-items: center;
    max-width: 100%;
  }

  .line {
    flex-wrap: wrap;
    gap: 0.35rem 0.5rem;
  }

  .counts,
  .part {
    gap: 0.15rem;
  }

  .count {
    gap: 0.2rem;
  }

  .count :global(.icon) {
    width: 1rem;
    height: 1rem;
  }

  .count--open {
    color: var(--text);
  }

  .count--dropped {
    color: var(--muted);
  }

  .count--done {
    color: var(--accent);
  }
</style>
