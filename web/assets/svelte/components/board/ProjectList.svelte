<script lang="ts">
  // A project's tasks as a list (ADR 0041). Without sections, the outline
  // and the add field below it, as always. With sections, a Backlog heading
  // and one heading per section, each with its own outline and add field;
  // empty headings stay. Indent, outdent, and reorder work in each
  // heading's outline; a task moves to another heading by drag and drop or
  // by Alt-Up and Alt-Down past the end of its own.
  //
  // - Drag a task onto a row under another heading, onto a heading (first
  //   under it), or onto the space under a heading (last under it).
  // - Drag a section's heading to put the section before or after another;
  //   onto Backlog's space, it goes first.
  //
  // Up and Down go on from one outline to the next heading. On a focused
  // heading: Enter renames it, Alt-Left and Alt-Right (or Alt-Up and
  // Alt-Down; `H`, `L` Vim-style) move it among the sections, and Delete,
  // Backspace, or `dd` removes it, with no confirmation.
  import { combine } from "@atlaskit/pragmatic-drag-and-drop/combine"
  import { draggable, dropTargetForElements, monitorForElements } from "@atlaskit/pragmatic-drag-and-drop/element/adapter"
  import { attachClosestEdge, extractClosestEdge, type Edge } from "@atlaskit/pragmatic-drag-and-drop-hitbox/closest-edge"
  import { page } from "@inertiajs/svelte"
  import { Heading } from "@lucide/svelte"
  import AddForm from "../AddForm.svelte"
  import { openAdder } from "../../lib/adder.svelte"
  import { tick } from "svelte"
  import type { Attachment } from "svelte/attachments"
  import type { DraftPlace } from "../../lib/draft.svelte"
  import { draggedOf, dragData } from "../../lib/drag"
  import { boardBinding, sequences, sequenceWait, typing, type Prefix } from "../../lib/keymap"
  import { inspect } from "../../lib/shell"
  import { t } from "../../lib/text"
  import type { SharedProps } from "../../lib/types"
  import AddTask from "../tasks/AddTask.svelte"
  import { bySection, type Row } from "../tasks/rows"
  import TaskList from "../tasks/TaskList.svelte"
  import type { TaskWrites } from "../tasks/writes"
  import SectionHeading from "./SectionHeading.svelte"
  import { afterForDrop, type Section, type SectionWrites } from "./sections"

  type Props = {
    projectId: string
    tasks: Row[]
    sections: Section[]
    writes: TaskWrites
    sectionWrites: SectionWrites
    place: DraftPlace
  }

  let { projectId, tasks, sections, writes, sectionWrites, place }: Props = $props()

  const shared = $derived(page.props as unknown as SharedProps)
  const groups = $derived(
    bySection(
      tasks,
      sections.map((section) => section.id),
    ),
  )
  const rowBase = $derived({ project_id: projectId })
  const narrow = window.matchMedia("(max-width: 64rem)")

  let root: HTMLElement | undefined = $state()
  let editing: string | null = $state(null)

  /** Opens the new section's name field: the key `s`. */
  export function addSection() {
    openAdder("add-section")
  }

  // --- Moving focus across headings -------------------------------------------

  // Headings and rows, in page order.
  function stops(): HTMLElement[] {
    if (!root) return []
    return Array.from(root.querySelectorAll<HTMLElement>("[data-section-stop], .task-list > .task-row button.select"))
  }

  function focusStop(stop: HTMLElement | undefined): boolean {
    if (!stop) return false
    stop.focus()
    const row = stop.closest<HTMLElement>(".task-row")
    if (row?.dataset.inspectId && !narrow.matches) inspect("task", row.dataset.inspectId, { replace: true })
    return true
  }

  function step(direction: "up" | "down"): boolean {
    const all = stops()
    const index = all.findIndex((stop) => stop === document.activeElement)
    if (index < 0) return false
    return focusStop(all[direction === "up" ? index - 1 : index + 1])
  }

  // --- Tasks across headings -------------------------------------------------

  // Backlog (null), then the sections; each heading's outline has an element id.
  const keys = $derived([null, ...sections.map((section) => section.id)])
  const listId = (key: string | null) => (key === null ? "project-tasks" : `section-tasks-${key}`)
  const listIds = $derived(new Set(keys.map(listId)))
  const accepts = (from: string) => listIds.has(from)

  /** Files a task first or last under the heading `key`, its subtasks along. */
  function file(taskId: string, key: string | null, where: "first" | "last") {
    const roots = (groups.get(key) ?? []).filter((row) => !row.parent_id && row.id !== taskId)
    const after_id = where === "last" ? (roots.at(-1)?.id ?? null) : null
    writes.place({ id: taskId }, { parent_id: null, after_id, section_id: key })
  }

  // Alt-Up on a heading's first root makes it the last of the heading
  // above; Alt-Down on its last, the first of the next. It keeps focus.
  function cross(row: Row, direction: "up" | "down"): boolean {
    const from = keys.findIndex((key) => groups.get(key)?.some((other) => other.id === row.id))
    const to = from < 0 ? undefined : keys[direction === "up" ? from - 1 : from + 1]
    if (to === undefined) return false
    refocus = { id: row.id, key: to }
    clearTimeout(refocusTimer)
    refocusTimer = window.setTimeout(() => (refocus = null), 2000)
    file(row.id, to, direction === "up" ? "last" : "first")
    return true
  }

  // The moved row's element is new, so focus is lost; it comes back once
  // the row shows under its heading, unless the user went on elsewhere.
  let refocus: { id: string; key: string | null } | null = $state(null)
  let refocusTimer = 0

  $effect(() => {
    void groups
    const moved = refocus
    if (!moved) return
    tick().then(() => {
      const active = document.activeElement
      if (active !== null && active !== document.body) return
      const button = document.querySelector<HTMLElement>(
        `#${listId(moved.key)} .task-row[data-inspect-id="${moved.id}"] button.select`,
      )
      if (button) button.focus()
    })
  })

  $effect(() => () => clearTimeout(refocusTimer))

  // --- Drag (headings, and tasks onto them) ------------------------------------

  let draggingSection: string | null = $state(null)
  // A task over a heading goes first under it.
  let firstIn: { key: string | null } | null = $state(null)
  // Over a heading's space: a section's edge, or a task going last ("end").
  let over: { key: string | null; edge: Edge | "end" } | null = $state(null)

  const taskHere = (data: Record<string | symbol, unknown>) => {
    const task = draggedOf(data, "task")
    return task !== null && accepts(task.from)
  }
  const ownSection = (data: Record<string | symbol, unknown>) => {
    const moving = draggedOf(data, "section")
    return moving !== null && sections.some((section) => section.id === moving.id) ? moving : null
  }

  function headingDnd(key: string | null): Attachment<HTMLElement> {
    return (element) => {
      const target = dropTargetForElements({
        element,
        canDrop: ({ source }) => taskHere(source.data),
        getData: () => ({ type: "heading", key }),
        onDragEnter: () => (firstIn = { key }),
        onDragLeave: () => {
          if (firstIn?.key === key) firstIn = null
        },
        onDrop: () => (firstIn = null),
      })
      // Backlog stays first.
      if (key === null) return target
      return combine(
        draggable({
          element,
          canDrag: ({ input }) => !document.elementFromPoint(input.clientX, input.clientY)?.closest("input"),
          getInitialData: () => dragData({ kind: "section", id: key }),
          onDragStart: () => (draggingSection = key),
          onDrop: () => (draggingSection = null),
        }),
        target,
      )
    }
  }

  function blockDnd(key: string | null): Attachment<HTMLElement> {
    return (element) =>
      dropTargetForElements({
        element,
        canDrop: ({ source }) => {
          if (taskHere(source.data)) return true
          const moving = ownSection(source.data)
          return moving !== null && moving.id !== key
        },
        getData: ({ input, element, source }) => {
          const data = { type: "block", key }
          if (!ownSection(source.data)) return data
          // Nothing goes above Backlog.
          return attachClosestEdge(data, { input, element, allowedEdges: key === null ? ["bottom"] : ["top", "bottom"] })
        },
        // Only while no row or heading in it takes the drop.
        onDrag: ({ self, source, location }) => {
          const innermost = location.current.dropTargets[0]?.element === element
          const edge = innermost ? (extractClosestEdge(self.data) ?? (taskHere(source.data) ? "end" : null)) : null
          if (edge) over = { key, edge }
          else if (over?.key === key) over = null
        },
        onDragLeave: () => {
          if (over?.key === key) over = null
        },
        onDrop: () => (over = null),
      })
  }

  $effect(() =>
    monitorForElements({
      canMonitor: ({ source }) => taskHere(source.data) || ownSection(source.data) !== null,
      onDrop: ({ source, location }) => {
        const target = location.current.dropTargets[0]
        if (!target || (target.data.type !== "heading" && target.data.type !== "block")) return
        const key = target.data.key as string | null
        const task = draggedOf(source.data, "task")
        if (task) return file(task.id, key, target.data.type === "heading" ? "first" : "last")
        const moving = ownSection(source.data)
        if (!moving || target.data.type !== "block") return
        const after =
          key === null
            ? sections[0]?.id === moving.id
              ? undefined
              : null
            : afterForDrop(sections, moving.id, key, extractClosestEdge(target.data) === "top")
        if (after !== undefined) sectionWrites.move(moving.id, after)
      },
    }),
  )

  // --- Heading keys ---------------------------------------------------------

  let prefix: Prefix | null = null
  let prefixTimer = 0

  function moveSection(id: string, by: -1 | 1) {
    const index = sections.findIndex((section) => section.id === id)
    const to = index + by
    if (index < 0 || to < 0 || to >= sections.length) return
    const others = sections.filter((section) => section.id !== id)
    sectionWrites.move(id, to === 0 ? null : others[to - 1]!.id)
    requestAnimationFrame(() => document.getElementById(`section-${id}-name`)?.focus())
  }

  function onkeydown(event: KeyboardEvent) {
    if (typing(event.target) || document.querySelector("dialog[open]")) return
    if (!(event.target instanceof HTMLElement) || !event.target.matches("[data-section-stop]")) return
    const id = event.target.dataset.sectionId

    let name = boardBinding(event, shared.user.keymap)
    const held = prefix
    if (held) {
      clearTimeout(prefixTimer)
      prefix = null
      if (name === held) name = sequences[held]
    }
    if (name === "g" || name === "d") {
      prefix = name
      prefixTimer = window.setTimeout(() => (prefix = null), sequenceWait)
      event.preventDefault()
      return
    }

    switch (name) {
      case "move-prev":
      case "move-next":
        if (step(name === "move-prev" ? "up" : "down")) event.preventDefault()
        return
      case "move-first":
      case "move-last": {
        event.preventDefault()
        const all = stops()
        focusStop(name === "move-first" ? all[0] : all.at(-1))
        return
      }
      case "collapse":
        event.preventDefault()
        window.dispatchEvent(new CustomEvent("marskal:focus-sidebar"))
        return
      case "open":
        if (!id) return
        event.preventDefault()
        editing = id
        return
      case "drop":
        if (!id) return
        event.preventDefault()
        step("down") || step("up")
        sectionWrites.remove(id)
        return
      case "column-prev":
      case "sibling-up":
        if (!id) return
        event.preventDefault()
        moveSection(id, -1)
        return
      case "column-next":
      case "sibling-down":
        if (!id) return
        event.preventDefault()
        moveSection(id, 1)
        return
    }
  }
</script>

{#if sections.length === 0}
  <TaskList id="project-tasks" {tasks} mode="outline" {writes} {place} />
  <!-- Below the list, as a new task goes last in the project. -->
  <AddTask id="new-project-task" label={t("Add a task")} {writes} {place} {rowBase} />
  <div class="add-section-row">
    <AddForm
          id="add-section"
          name="name"
          label={t("Add a section")}
          failed={t("Could not add the section.")}
          icon={Heading}
          onadd={(name) => sectionWrites.add(name)}
        />
  </div>
{:else}
  <!-- svelte-ignore a11y_no_static_element_interactions -->
  <div bind:this={root} class="sectioned" {onkeydown}>
    <section
      class="list-section"
      aria-labelledby="section-backlog-name"
      data-edge={over?.key === null ? over.edge : null}
      {@attach blockDnd(null)}
    >
      <SectionHeading
        id="section-backlog"
        name={t("Backlog")}
        edge={firstIn?.key === null ? "bottom" : null}
        dnd={headingDnd(null)}
      />
      <TaskList
        id="project-tasks"
        tasks={groups.get(null) ?? []}
        mode="outline"
        {writes}
        {place}
        section={null}
        onedge={step}
        {accepts}
        oncross={cross}
      />
      <AddTask id="new-project-task" label={t("Add a task")} {writes} {place} {rowBase} section={null} />
    </section>

    {#each sections as section (section.id)}
      <section
        class={["list-section", draggingSection === section.id && "is-dragging"]}
        aria-labelledby={`section-${section.id}-name`}
        data-edge={over?.key === section.id ? over.edge : null}
        {@attach blockDnd(section.id)}
      >
        <SectionHeading
          id={`section-${section.id}`}
          name={section.name}
          sectionId={section.id}
          edge={firstIn?.key === section.id ? "bottom" : null}
          dnd={headingDnd(section.id)}
          bind:editing={() => editing === section.id, (on) => (editing = on ? section.id : null)}
          onrename={(name) => sectionWrites.rename(section.id, name)}
        />
        <TaskList
          id={`section-tasks-${section.id}`}
          tasks={groups.get(section.id) ?? []}
          mode="outline"
          {writes}
          {place}
          section={section.id}
          onedge={step}
          {accepts}
          oncross={cross}
        />
        <AddTask
          id={`new-section-task-${section.id}`}
          label={t("Add a task to %{name}", { name: section.name })}
          {writes}
          {place}
          {rowBase}
          section={section.id}
        />
      </section>
    {/each}

    <div class="add-section-row">
      <AddForm
          id="add-section"
          name="name"
          label={t("Add a section")}
          failed={t("Could not add the section.")}
          icon={Heading}
          onadd={(name) => sectionWrites.add(name)}
        />
    </div>
  </div>
{/if}

<style>
  .sectioned {
    display: flex;
    flex-direction: column;
    gap: 1.75rem;
  }

  .list-section {
    position: relative;
    display: flex;
    flex-direction: column;
    gap: 0.25rem;
    border-radius: 6px;
  }

  .list-section.is-dragging {
    opacity: 0.5;
  }

  /* A task dropped here goes last under the heading. */
  .list-section[data-edge="end"] {
    outline: 2px dashed var(--accent);
    outline-offset: 0.35rem;
  }

  /* A section dropped here goes before or after this one, in the gap. */
  .list-section:is([data-edge="top"], [data-edge="bottom"])::after {
    content: "";
    position: absolute;
    right: 0;
    left: 0;
    height: 2px;
    background: var(--accent);
    pointer-events: none;
  }

  .list-section[data-edge="top"]::after {
    top: -0.9rem;
  }

  .list-section[data-edge="bottom"]::after {
    bottom: -0.9rem;
  }

  .list-section :global(.section-heading) {
    padding-bottom: 0.35rem;
    border-bottom: 1px solid var(--border-strong);
  }

  .add-section-row {
    margin-top: 1rem;
  }

  .sectioned .add-section-row {
    margin-top: 0;
  }
</style>
