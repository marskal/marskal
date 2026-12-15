<script lang="ts">
  // A project's tasks as a list (ADR 0041). Without sections, the outline
  // and the add field below it, as always. With sections, a Backlog heading
  // and one heading per section, each with its own outline and add field;
  // empty headings stay. Indent, outdent, and reorder stay inside one
  // heading's outline, and a drag does not cross headings.
  //
  // Up and Down go on from one outline to the next heading. On a focused
  // heading: Enter renames it, Alt-Left and Alt-Right (or Alt-Up and
  // Alt-Down; `H`, `L` Vim-style) move it among the sections, and Delete,
  // Backspace, or `dd` removes it, with no confirmation.
  import { page } from "@inertiajs/svelte"
  import { Heading } from "@lucide/svelte"
  import AddForm from "../AddForm.svelte"
  import { openAdder } from "../../lib/adder.svelte"
  import type { DraftPlace } from "../../lib/draft.svelte"
  import { boardBinding, sequences, sequenceWait, typing, type Prefix } from "../../lib/keymap"
  import { inspect } from "../../lib/shell"
  import { t } from "../../lib/text"
  import type { SharedProps } from "../../lib/types"
  import AddTask from "../tasks/AddTask.svelte"
  import { bySection, type Row } from "../tasks/rows"
  import TaskList from "../tasks/TaskList.svelte"
  import type { TaskWrites } from "../tasks/writes"
  import SectionHeading from "./SectionHeading.svelte"
  import type { Section, SectionWrites } from "./sections"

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
    <section class="list-section" aria-labelledby="section-backlog-name">
      <SectionHeading id="section-backlog" name={t("Backlog")} />
      <TaskList
        id="project-tasks"
        tasks={groups.get(null) ?? []}
        mode="outline"
        {writes}
        {place}
        section={null}
        onedge={step}
      />
      <AddTask id="new-project-task" label={t("Add a task")} {writes} {place} {rowBase} section={null} />
    </section>

    {#each sections as section (section.id)}
      <section class="list-section" aria-labelledby={`section-${section.id}-name`}>
        <SectionHeading
          id={`section-${section.id}`}
          name={section.name}
          sectionId={section.id}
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
    display: flex;
    flex-direction: column;
    gap: 0.25rem;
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
