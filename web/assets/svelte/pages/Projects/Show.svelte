<script lang="ts">
  // Spike: the project page (MarskalWeb.ProjectLive) as an Inertia page.
  // Props come from MarskalWeb.ProjectPageController.show/2. Task writes are
  // JSON calls that answer with fresh props (lib/live.ts); project writes
  // are Inertia visits.
  import { router } from "@inertiajs/svelte"
  import { listen, write } from "../../lib/live"
  import { SvelteMap, SvelteSet } from "svelte/reactivity"
  import { keepResolved, tree, type Node, type Task } from "../../lib/outline"
  import { uuidv7 } from "../../lib/uuidv7"

  type State = Task["state"]
  type Props = {
    project: {
      id: string
      title: string
      state: State
      url: string | null
      notes_html: string | false | null
      folder: { id: string; name: string; path: string } | null
      live_path: string
    }
    counts: { to_do: number; done: number; dropped: number; total: number; label: string }
    tasks: Task[]
    t: Record<string, string>
  }

  let { project, counts, tasks, t }: Props = $props()

  const base = $derived(`/spike/projects/${project.id}`)

  // Changes from elsewhere reload what may show them.
  $effect(() => listen(["project", "tasks", "counts"]))

  // Rows changed on this page stay until the user leaves it, as in
  // MarskalWeb.TaskList. `previous` is what was on screen last time.
  const kept = new SvelteMap<string, Task>()
  let previous: Task[] = []
  const rows = $derived.by(() => {
    const merged = keepResolved(previous, tasks, kept)
    previous = merged
    return merged
  })
  const roots = $derived(tree(rows))
  const open = $derived(rows.some((task) => task.state === "to_do"))
  const collapsed = new SvelteSet<string>()

  function descendants(id: string): Task[] {
    const children = rows.filter((task) => task.parent_id === id)
    return children.flatMap((child) => [child, ...descendants(child.id)])
  }

  function setTaskState(task: Task, state: State) {
    // A row changed here stays, with its latest state, whatever order the
    // responses come back in: reopened, it must not vanish while an older
    // response still leaves it out. Its subtasks leave the server's list
    // with it when it is resolved; keep them too.
    for (const row of descendants(task.id)) if (!kept.has(row.id)) kept.set(row.id, row)
    kept.set(task.id, { ...task, state })

    router.replaceProp("tasks", (old: Task[]) => old.map((row) => (row.id === task.id ? { ...row, state } : row)))
    write(`${base}/tasks/${task.id}/state`, { state }).then((result) => {
      if (!result.ok) router.reload({ only: ["tasks", "counts"] })
    })
  }

  function setProjectState(state: State) {
    router.post(`${base}/state`, { state }, { preserveScroll: true })
  }

  let title = $state("")
  let titleError = $state("")
  let input: HTMLInputElement | undefined = $state()

  function addTask(event: SubmitEvent) {
    event.preventDefault()
    const text = title.trim()
    if (!text) return
    // The client names the task (ADR 0011), so the draft row is the real one.
    const id = uuidv7()
    const command_id = uuidv7()

    // Shown at once; the server's row, same id, takes its place.
    const draft: Task = {
      id,
      title: text,
      state: "to_do",
      parent_id: null,
      url: null,
      flagged: false,
      repeating: false,
      deferred: false,
      unavailable: false,
      tags: [],
      due: null,
      overdue: false,
      planned: null,
    }

    router.replaceProp("tasks", (old: Task[]) => [...old, draft])
    title = ""
    titleError = ""

    write(`${base}/tasks`, { task_id: id, title: text, command_id }).then((result) => {
      if (result.ok) return
      router.replaceProp("tasks", (old: Task[]) => old.filter((row) => row.id !== id))
      title = text
      titleError = result.errors.title ?? ""
      input?.focus()
    })
  }

  // Arrow keys move between rows and x completes, without the server.
  function onKey(event: KeyboardEvent, task: Task) {
    const items = [...document.querySelectorAll<HTMLElement>(".row [data-row]")]
    const index = items.indexOf(event.currentTarget as HTMLElement)

    if (event.key === "ArrowDown" || event.key === "j") items[index + 1]?.focus()
    else if (event.key === "ArrowUp" || event.key === "k") items[index - 1]?.focus()
    else if (event.key === "x") setTaskState(task, task.state === "to_do" ? "done" : "to_do")
    else return
    event.preventDefault()
  }
</script>

{#snippet outline(nodes: Node[], depth: number)}
  <ul class="outline" class:nested={depth > 0} role={depth > 0 ? "group" : "tree"}>
    {#each nodes as { task, children } (task.id)}
      <li class="row" class:resolved={task.state !== "to_do"} class:unavailable={task.unavailable}>
        <div class="line" data-row tabindex="0" role="treeitem" aria-selected="false" aria-expanded={children.length ? !collapsed.has(task.id) : undefined} onkeydown={(event) => onKey(event, task)}>
          {#if children.length}
            <button
              type="button"
              class="disclosure"
              aria-expanded={!collapsed.has(task.id)}
              aria-label={collapsed.has(task.id) ? t.expand : t.collapse}
              onclick={() => (collapsed.has(task.id) ? collapsed.delete(task.id) : collapsed.add(task.id))}
            >{collapsed.has(task.id) ? "▸" : "▾"}</button>
          {:else}
            <span class="disclosure"></span>
          {/if}
          <input
            type="checkbox"
            checked={task.state === "done"}
            aria-label={task.title}
            onchange={(event) => setTaskState(task, event.currentTarget.checked ? "done" : "to_do")}
          />
          <span class="title">
            {#if task.url}<a href={task.url} rel="noopener noreferrer">{task.title}</a>{:else}{task.title}{/if}
          </span>
          {#if task.flagged}<span class="flag" title="Flagged">⚑</span>{/if}
          {#if task.repeating}<span class="meta" title="Repeats">↻</span>{/if}
          {#if task.due}<span class="meta" class:overdue={task.overdue}>{t.due} {task.due}</span>{/if}
          {#if task.planned && !task.due}<span class="meta">{t.planned} {task.planned}</span>{/if}
          {#each task.tags as tag (tag.id)}
            <span class="tag" class:inherited={tag.inherited}>{tag.name}</span>
          {/each}
        </div>
        {#if children.length && !collapsed.has(task.id)}
          {@render outline(children, depth + 1)}
        {/if}
      </li>
    {/each}
  </ul>
{/snippet}

<main class="page">
  <p class="spike">
    Inertia + Svelte spike · <a href={project.live_path}>{t.live_view}</a>
  </p>

  {#if project.folder}
    <p class="lede"><a href={project.folder.path}>{project.folder.name}</a></p>
  {/if}

  <header>
    <h1>{project.title}</h1>
    <span class="summary">
      {counts.label}
      {#if counts.total > 0}
        ({counts.to_do} {t.open} / {counts.done} {t.done} / {counts.dropped} {t.dropped})
      {/if}
    </span>
  </header>

  {#if project.url}<p class="lede"><a href={project.url} rel="noopener noreferrer">{project.url}</a></p>{/if}
  {#if project.notes_html}
    <!-- Marskal.Notes.html/1 sanitizes; the LiveView page uses it the same way. -->
    <div class="lede notes">{@html project.notes_html}</div>
  {/if}

  {@render outline(roots, 0)}

  <form class="add" onsubmit={addTask}>
    <input bind:this={input} bind:value={title} name="title" placeholder={t.add_task} aria-label={t.add_task} autocomplete="off" />
    <button type="submit">{t.add}</button>
    {#if titleError}<p class="error">{titleError}</p>{/if}
  </form>

  {#if !open && project.state !== "to_do"}
    <section class="empty">
      <h2>{project.state === "done" ? t.resolved_done : t.resolved_dropped}</h2>
      <button type="button" onclick={() => setProjectState("to_do")}>{t.reopen}</button>
    </section>
  {:else if !open && counts.total > 0 && counts.to_do === 0}
    <section class="empty">
      <h2>{t.nothing_left}</h2>
      <p>{t.nothing_left_body}</p>
      <button type="button" class="btn-primary" onclick={() => setProjectState("done")}>{t.mark_done}</button>
      <button type="button" onclick={() => setProjectState("dropped")}>{t.drop}</button>
    </section>
  {:else if counts.total === 0}
    <section class="empty">
      <h2>{t.no_tasks}</h2>
      <p>{t.no_tasks_body}</p>
    </section>
  {/if}
</main>

<style>
  .page {
    max-width: 52rem;
    margin: 0 auto;
    padding: 1.5rem 1rem 4rem;
  }

  .spike {
    margin: 0 0 1rem;
    padding: 0.35rem 0.75rem;
    border: 1px dashed var(--border);
    border-radius: var(--radius);
    color: var(--muted);
    font-size: 0.85rem;
  }

  header {
    display: flex;
    flex-wrap: wrap;
    align-items: baseline;
    gap: 0.25rem 1rem;
  }

  h1 {
    margin: 0;
  }

  .summary {
    color: var(--muted);
    font-variant-numeric: tabular-nums;
  }

  .outline {
    margin: 1rem 0 0;
    padding: 0;
    list-style: none;
  }

  .outline.nested {
    margin: 0;
    padding-left: 1.5rem;
  }

  .line {
    display: flex;
    align-items: center;
    gap: 0.5rem;
    padding: 0.3rem 0.25rem;
    border-radius: var(--radius);
  }

  .line:focus-visible {
    outline: 2px solid var(--accent);
  }

  .line:hover {
    background: color-mix(in srgb, var(--text) 4%, transparent);
  }

  .disclosure {
    width: 1.25rem;
    padding: 0;
    border: 0;
    background: none;
    color: var(--muted);
  }

  .title {
    flex: 1 1 auto;
    min-width: 0;
  }

  .resolved > .line .title {
    color: var(--muted);
    text-decoration: line-through;
  }

  .unavailable > .line .title {
    color: var(--muted);
  }

  .meta,
  .flag {
    color: var(--muted);
    font-size: 0.85rem;
    white-space: nowrap;
  }

  .flag,
  .overdue {
    color: var(--danger, #b42318);
  }

  .tag {
    padding: 0 0.4rem;
    border: 1px solid var(--border);
    border-radius: 999px;
    font-size: 0.8rem;
  }

  .tag.inherited {
    border-style: dashed;
    color: var(--muted);
  }

  .add {
    display: flex;
    flex-wrap: wrap;
    gap: 0.5rem;
    margin-top: 0.75rem;
  }

  .add input {
    flex: 1 1 16rem;
  }

  .error {
    flex-basis: 100%;
    margin: 0;
    color: var(--danger, #b42318);
  }

  .empty {
    margin-top: 2rem;
    text-align: center;
  }
</style>
