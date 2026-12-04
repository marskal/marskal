<script lang="ts">
  // Spike: the project page (MarskalWeb.ProjectLive) as an Inertia page.
  // Props come from MarskalWeb.ProjectPageController.show/2, and are live:
  // Inertia reloads them when a change arrives from elsewhere. Task writes
  // are JSON calls that answer with fresh props (lib/live.ts); project
  // writes are Inertia visits.
  import { combine } from "@atlaskit/pragmatic-drag-and-drop/combine"
  import { draggable, dropTargetForElements, monitorForElements } from "@atlaskit/pragmatic-drag-and-drop/element/adapter"
  import {
    attachInstruction,
    extractInstruction,
    type Instruction,
    type ItemMode,
  } from "@atlaskit/pragmatic-drag-and-drop-hitbox/tree-item"
  import { router } from "@inertiajs/svelte"
  import { tick } from "svelte"
  import { flip } from "svelte/animate"
  import type { Attachment } from "svelte/attachments"
  import { write } from "../../lib/live"
  import { nt, t } from "../../lib/text"
  import { SvelteMap, SvelteSet } from "svelte/reactivity"
  import { keepResolved, placeTask, tree, within, type Node, type Place, type Task } from "../../lib/outline"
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
    counts: { to_do: number; done: number; dropped: number; total: number }
    tasks: Task[]
  }

  let { project, counts, tasks }: Props = $props()

  const base = $derived(`/spike/projects/${project.id}`)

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

  // --- Moving tasks: drag, indent, outdent, up and down ---------------------

  // Each shown task's sibling list, as the tree has it.
  const siblings = $derived.by(() => {
    const groups = new Map<string, Node[]>()
    const walk = (nodes: Node[]) => {
      for (const node of nodes) {
        groups.set(node.task.id, nodes)
        walk(node.children)
      }
    }
    walk(roots)
    return groups
  })
  const byId = $derived(new Map(rows.map((task) => [task.id, task])))

  function neighbors(task: Task) {
    const group = siblings.get(task.id) ?? []
    const index = group.findIndex((node) => node.task.id === task.id)
    return { group, index, above: group[index - 1], below: group[index + 1] }
  }

  // Shown at once; the server's answer, the same order, takes its place.
  function move(task: Task, place: Place) {
    const { above } = neighbors(task)
    if (place.parent_id === task.parent_id && place.after_id === (above?.task.id ?? null)) return

    if (place.parent_id) collapsed.delete(place.parent_id)
    router.replaceProp("tasks", (old: Task[]) => placeTask(old, task.id, place))
    write(`${base}/tasks/${task.id}/place`, place).then((result) => {
      if (!result.ok) router.reload({ only: ["tasks", "counts"] })
    })
    // A row that changes lists is a new element: give it focus back.
    tick().then(() => document.querySelector<HTMLElement>(`[data-row="${task.id}"]`)?.focus())
  }

  // The same moves as the LiveView outline (MarskalWeb.Tasks.Outline).
  function indent(task: Task) {
    const { above } = neighbors(task)
    if (above) move(task, { parent_id: above.task.id, after_id: above.children.at(-1)?.task.id ?? null })
  }

  function outdent(task: Task) {
    const parent = task.parent_id ? byId.get(task.parent_id) : undefined
    if (parent) move(task, { parent_id: parent.parent_id, after_id: parent.id })
  }

  function moveUp(task: Task) {
    const { group, index } = neighbors(task)
    if (index > 0) move(task, { parent_id: task.parent_id, after_id: group[index - 2]?.task.id ?? null })
  }

  function moveDown(task: Task) {
    const { below } = neighbors(task)
    if (below) move(task, { parent_id: task.parent_id, after_id: below.task.id })
  }

  // One level of the outline: the nested list's padding.
  const indentPx = () => parseFloat(getComputedStyle(document.documentElement).fontSize) * 1.5

  let dragging: string | null = $state(null)
  let indicator: { id: string; instruction: Instruction } | null = $state(null)

  // What a drop on `target` asks for, as a place. Pragmatic's tree hitbox
  // reads the pointer: the top or bottom edge of a row, its middle (a
  // subtask), or, below the last of a group, how far left (out a level).
  function placeFor(target: Task, instruction: Instruction, dragged: string): Place | null {
    switch (instruction.type) {
      case "reorder-above": {
        const { group, index } = neighbors(target)
        const before = group.slice(0, index).filter((node) => node.task.id !== dragged)
        return { parent_id: target.parent_id, after_id: before.at(-1)?.task.id ?? null }
      }
      case "reorder-below":
        return { parent_id: target.parent_id, after_id: target.id }
      case "make-child":
        return { parent_id: target.id, after_id: null }
      case "reparent": {
        let ancestor = target
        for (let level = instruction.currentLevel; level > instruction.desiredLevel; level--) {
          const parent = ancestor.parent_id ? byId.get(ancestor.parent_id) : undefined
          if (!parent) break
          ancestor = parent
        }
        return { parent_id: ancestor.parent_id, after_id: ancestor.id }
      }
      case "instruction-blocked":
        return null
    }
  }

  // An expanded row's lower half means its first subtask; the last of a
  // group can also be dropped below at a shallower level.
  function modeOf(node: Node, group: Node[], index: number): ItemMode {
    if (node.children.length && !collapsed.has(node.task.id)) return "expanded"
    return index === group.length - 1 ? "last-in-group" : "standard"
  }

  function dnd(task: Task, depth: number, mode: ItemMode): Attachment<HTMLElement> {
    return (element) =>
      combine(
        draggable({
          element,
          getInitialData: () => ({ id: task.id }),
          onDragStart: () => (dragging = task.id),
          onDrop: () => (dragging = null),
        }),
        dropTargetForElements({
          element,
          // Not onto itself or into its own subtree.
          canDrop: ({ source }) => typeof source.data.id === "string" && !within(rows, task.id, source.data.id),
          getData: ({ input, element }) =>
            attachInstruction({ id: task.id }, { input, element, currentLevel: depth, indentPerLevel: indentPx(), mode }),
          onDrag: ({ self }) => {
            const instruction = extractInstruction(self.data)
            indicator = instruction ? { id: task.id, instruction } : null
          },
          onDragLeave: () => {
            if (indicator?.id === task.id) indicator = null
          },
          onDrop: () => (indicator = null),
        }),
      )
  }

  $effect(() =>
    monitorForElements({
      onDrop: ({ source, location }) => {
        const target = location.current.dropTargets[0]
        const dragged = typeof source.data.id === "string" ? byId.get(source.data.id) : undefined
        const onto = typeof target?.data.id === "string" ? byId.get(target.data.id) : undefined
        const instruction = target && extractInstruction(target.data)
        if (!dragged || !onto || !instruction) return
        const place = placeFor(onto, instruction, dragged.id)
        if (place) move(dragged, place)
      },
    }),
  )

  const reducedMotion = window.matchMedia("(prefers-reduced-motion: reduce)").matches

  // Arrow keys move between rows and x completes, without the server. Tab
  // and Shift-Tab indent and outdent, Alt-arrows move among siblings, as
  // on the LiveView page (ADR 0031).
  function onKey(event: KeyboardEvent, task: Task) {
    const items = [...document.querySelectorAll<HTMLElement>(".row [data-row]")]
    const index = items.indexOf(event.currentTarget as HTMLElement)

    if (event.altKey && event.key === "ArrowUp") moveUp(task)
    else if (event.altKey && event.key === "ArrowDown") moveDown(task)
    else if (event.key === "Tab") event.shiftKey ? outdent(task) : indent(task)
    else if (event.key === "ArrowDown" || event.key === "j") items[index + 1]?.focus()
    else if (event.key === "ArrowUp" || event.key === "k") items[index - 1]?.focus()
    else if (event.key === "x") setTaskState(task, task.state === "to_do" ? "done" : "to_do")
    else return
    event.preventDefault()
  }
</script>

{#snippet outline(nodes: Node[], depth: number)}
  <ul class="outline" class:nested={depth > 0} role={depth > 0 ? "group" : "tree"}>
    {#each nodes as node, index (node.task.id)}
      {@const { task, children } = node}
      {@const drop = indicator?.id === task.id ? indicator.instruction : null}
      <li
        class="row"
        class:resolved={task.state !== "to_do"}
        class:unavailable={task.unavailable}
        animate:flip={{ duration: reducedMotion ? 0 : 160 }}
      >
        <div
          class="line"
          class:dragging={dragging === task.id}
          data-row={task.id}
          data-drop={drop?.type}
          style:--shift={drop?.type === "reparent" ? drop.currentLevel - drop.desiredLevel : null}
          tabindex="0"
          role="treeitem"
          aria-selected="false"
          aria-expanded={children.length ? !collapsed.has(task.id) : undefined}
          onkeydown={(event) => onKey(event, task)}
          {@attach dnd(task, depth, modeOf(node, nodes, index))}
        >
          {#if children.length}
            <button
              type="button"
              class="disclosure"
              aria-expanded={!collapsed.has(task.id)}
              aria-label={collapsed.has(task.id) ? t("Expand") : t("Collapse")}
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
          {#if task.flagged}<span class="flag" title={t("Flagged")}>⚑</span>{/if}
          {#if task.repeating}<span class="meta" title={t("Repeats")}>↻</span>{/if}
          {#if task.due}<span class="meta" class:overdue={task.overdue}>{t("Due %{date}", { date: task.due })}</span>{/if}
          {#if task.planned && !task.due}<span class="meta">{t("Planned %{date}", { date: task.planned })}</span>{/if}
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
    Inertia + Svelte spike · <a href={project.live_path}>{t("Open the LiveView page")}</a>
  </p>

  {#if project.folder}
    <p class="lede"><a href={project.folder.path}>{project.folder.name}</a></p>
  {/if}

  <header>
    <h1>{project.title}</h1>
    <span class="summary">
      {nt("1 task", "%{count} tasks", counts.total)}
      {#if counts.total > 0}
        {t("(%{open} open / %{done} done / %{dropped} dropped)", { open: counts.to_do, done: counts.done, dropped: counts.dropped })}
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
    <input bind:this={input} bind:value={title} name="title" placeholder={t("Add a task")} aria-label={t("Add a task")} autocomplete="off" />
    <button type="submit">{t("Add")}</button>
    {#if titleError}<p class="error">{titleError}</p>{/if}
  </form>

  {#if !open && project.state !== "to_do"}
    <section class="empty">
      <h2>{project.state === "done" ? t("This project is done") : t("This project is dropped")}</h2>
      <button type="button" onclick={() => setProjectState("to_do")}>{t("Reopen")}</button>
    </section>
  {:else if !open && counts.total > 0 && counts.to_do === 0}
    <section class="empty">
      <h2>{t("Nothing left to do")}</h2>
      <p>{t("Every task here is resolved. Is the project done too?")}</p>
      <button type="button" class="btn-primary" onclick={() => setProjectState("done")}>{t("Mark project done")}</button>
      <button type="button" onclick={() => setProjectState("dropped")}>{t("Drop project")}</button>
    </section>
  {:else if counts.total === 0}
    <section class="empty">
      <h2>{t("No tasks yet")}</h2>
      <p>{t("What is the next thing to do? Add it above.")}</p>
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

  .line {
    position: relative;
  }

  .line.dragging {
    opacity: 0.4;
  }

  /* Where a drop lands: a line above or below the row, indented one level
     for a subtask, or out by --shift levels below the last of a group. */
  .line[data-drop]::after {
    content: "";
    position: absolute;
    right: 0;
    left: 0;
    height: 2px;
    background: var(--accent);
    pointer-events: none;
  }

  .line[data-drop="reorder-above"]::after {
    top: -1px;
  }

  .line[data-drop="reorder-below"]::after,
  .line[data-drop="make-child"]::after,
  .line[data-drop="reparent"]::after {
    bottom: -1px;
  }

  .line[data-drop="make-child"]::after {
    left: 1.5rem;
  }

  .line[data-drop="reparent"]::after {
    left: calc(var(--shift, 0) * -1.5rem);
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
