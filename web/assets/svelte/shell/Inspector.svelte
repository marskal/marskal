<script lang="ts">
  // The side panel for the selected task, project, folder, or tag, as
  // MarskalWeb.InspectorPanel. The selection is in the URL's query; its
  // props (MarskalWeb.Shell.InspectorProps) are live, so an edit made
  // elsewhere shows here too, but never under a field the user is in.
  // Writes go to MarskalWeb.Shell.InspectorController (inspector/api.svelte.ts).
  //
  // Each record gets a form of its own: what is typed, searched, or open in
  // one does not carry over to the next.
  import { page } from "@inertiajs/svelte"
  import { tick } from "svelte"
  import type { Attachment } from "svelte/attachments"
  import { drafting, endDraft } from "../lib/draft.svelte"
  import type { Inspector } from "../lib/types"
  import { t } from "../lib/text"
  import { ask, status } from "./inspector/api.svelte"
  import FolderForm from "./inspector/FolderForm.svelte"
  import ProjectForm from "./inspector/ProjectForm.svelte"
  import TagForm from "./inspector/TagForm.svelte"
  import TaskForm from "./inspector/TaskForm.svelte"
  import type { AnyInspector, TaskInspector } from "./inspector/types"

  let { inspector }: { inspector: Inspector } = $props()

  const selection = $derived(inspector as AnyInspector | null)

  // --- New task (ADR 0031, lib/draft.svelte.ts) ---------------------------
  //
  // While a list's add field or new row has a draft, the inspector shows
  // the task form filled in with where the task will be saved (the server
  // says, from the draft's place). Only its title can be typed into; the
  // first use of another field saves the task. The task's id is the
  // client's, so when the inspector's props show it, the draft ends and
  // the same form goes on as the saved task's.
  const draft = $derived(drafting.draft)
  const draftProps = new Map<string, TaskInspector>()
  let draftLoaded = $state(0)

  $effect(() => {
    const place = draft?.place
    if (!place) return
    const key = JSON.stringify(place)
    if (draftProps.has(key)) return
    ask<{ draft: TaskInspector }>("draft", place, "draft").then((answer) => {
      if (!answer) return
      draftProps.set(key, answer.draft)
      draftLoaded++
    })
  })

  const draftTask = $derived.by((): TaskInspector | null => {
    void draftLoaded
    const props = draft && draftProps.get(JSON.stringify(draft.place))
    return draft && props ? { ...props, id: draft.id, title: draft.title } : null
  })

  const saved = $derived(draft !== null && selection?.type === "task" && selection.id === draft.id)
  const drafting_ = $derived(draft !== null && !saved)
  const record = $derived(drafting_ ? draftTask : selection)
  const key = $derived(record ? `${record.type}:${record.id}` : "")

  // A click on a field of the draft, made again on the saved task.
  let pendingClick: string | null = null

  $effect(() => {
    if (!saved || !draft) return
    endDraft(draft)
    const click = pendingClick
    pendingClick = null
    if (click) tick().then(() => document.getElementById(click)?.click())
  })

  // The draft's fields other than its title wait for the task: a press on
  // one moves focus there, which saves the task as leaving the title does,
  // and a click on a checkbox or button is made again once it is saved.
  // Without a title, focus stays on the title.
  const guard: Attachment<HTMLElement> = (section) => {
    const title = () => section.querySelector<HTMLInputElement>("#inspector-task-title")
    const active = () => drafting.draft !== null && section.querySelector("[data-draft]") !== null
    const untitled = () => (title()?.value.trim() ?? "") === ""
    const control = (target: EventTarget | null): HTMLElement | null => {
      if (!(target instanceof Element)) return null
      const label = target.closest("label")
      const el = label?.control ?? target.closest("input, select, textarea, button, [tabindex]")
      return el instanceof HTMLElement && el !== title() && section.contains(el) ? el : null
    }

    const onpointerdown = (event: PointerEvent) => {
      const el = active() && control(event.target)
      if (!el) return
      event.preventDefault()
      if (untitled()) return title()?.focus({ preventScroll: true })
      const clicks = el instanceof HTMLButtonElement || (el instanceof HTMLInputElement && el.type === "checkbox")
      pendingClick = clicks && el.id ? el.id : null
      el.focus({ preventScroll: true })
    }
    const onclick = (event: MouseEvent) => {
      if (!active() || !control(event.target)) return
      event.preventDefault()
      event.stopPropagation()
    }
    const onfocusin = (event: FocusEvent) => {
      if (active() && control(event.target) && untitled()) title()?.focus({ preventScroll: true })
    }
    const onkeydown = (event: KeyboardEvent) => {
      if (active() && control(event.target) && event.key !== "Tab" && event.key !== "Escape") event.preventDefault()
    }

    section.addEventListener("pointerdown", onpointerdown, true)
    section.addEventListener("click", onclick, true)
    section.addEventListener("focusin", onfocusin)
    section.addEventListener("keydown", onkeydown, true)
    return () => {
      section.removeEventListener("pointerdown", onpointerdown, true)
      section.removeEventListener("click", onclick, true)
      section.removeEventListener("focusin", onfocusin)
      section.removeEventListener("keydown", onkeydown, true)
    }
  }

  // A selection whose record is gone, or not the user's, has no props.
  const selected = $derived.by(() => {
    const query = new URL(page.url, window.location.origin).searchParams
    return ["task", "project", "folder", "tag"].some((name) => query.get(name))
  })

  // An error belongs to the record it was about.
  $effect(() => {
    void key
    status.error = ""
  })
</script>

{#if record}
  {#key key}
    <section
      class="inspector-form"
      id={drafting_ ? "inspector-new-task" : undefined}
      data-inspect-type={drafting_ ? undefined : record.type}
      data-inspect-id={drafting_ ? undefined : record.id}
      {@attach guard}
    >
      {#if status.error}
        <p class="errors" role="alert">{status.error}</p>
      {/if}
      {#if record.type === "task"}
        <TaskForm task={record} draft={drafting_ ? draft : null} />
      {:else if record.type === "project"}
        <ProjectForm project={record} />
      {:else if record.type === "folder"}
        <FolderForm folder={record} />
      {:else}
        <TagForm tag={record} />
      {/if}
    </section>
  {/key}
{:else if drafting_}
  <!-- The new task's form, once the server says where it goes. -->
{:else if selected}
  <p class="app-inspector__empty">{t("That item is not available.")}</p>
{:else}
  <p class="app-inspector__empty">{t("Select a task, project, folder, or tag to edit.")}</p>
{/if}

<style>
  .inspector-form {
    display: flex;
    flex-direction: column;
    gap: 1rem;
  }

  .errors {
    margin: 0;
    padding: 0.5rem 0.65rem;
    border-radius: 6px;
    background: var(--danger-bg);
    font-size: 0.9rem;
  }

  /* What the forms inside share (MarskalWeb.InspectorPanel's @scope). */
  .inspector-form :global {
    .form {
      display: flex;
      flex-direction: column;
      gap: 0.85rem;
    }

    .field {
      display: flex;
      flex-direction: column;
      gap: 0.3rem;
    }

    .field-head {
      display: flex;
      align-items: center;
      justify-content: space-between;
      gap: 0.5rem;
    }

    .expand {
      display: inline-flex;
      align-items: center;
      justify-content: center;
      width: 1.75rem;
      height: 1.75rem;
      margin: -0.3rem 0;
      padding: 0;
      border: 0;
      background: transparent;
      color: var(--muted);
    }

    .expand:is(:hover, :focus-visible) {
      color: var(--text);
    }

    .field label {
      font-size: 0.8rem;
      font-weight: 600;
      color: var(--muted);
    }

    .hint {
      margin: 0;
      font-size: 0.8rem;
      color: var(--muted);
    }

    /* input.input matches app.css input[type="text"] on specificity. */
    .input,
    input.input {
      width: 100%;
      padding: 0.45rem 0.6rem;
      border: 1px solid var(--border-strong);
      border-radius: 6px;
      background: var(--bg);
      color: var(--text);
      font: inherit;
    }

    textarea.input {
      resize: vertical;
      /* Four lines, plus this field's padding and border. Drag to grow it. */
      min-height: calc(4 * 1.45em + 0.9rem + 2px);
      line-height: 1.45;
    }

    .actions {
      display: flex;
      justify-content: flex-end;
      align-items: center;
      gap: 0.5rem;
    }

    .open {
      margin-right: auto;
      color: var(--muted);
      text-decoration: none;
      font-size: 0.9rem;
    }

    .picked {
      display: flex;
      flex-wrap: wrap;
      gap: 0.35rem;
      margin: 0;
      padding: 0;
      list-style: none;
      font-size: 0.85rem;
    }

    .picked li {
      display: inline-flex;
      align-items: center;
      gap: 0.2rem;
      padding: 0.1rem 0.2rem 0.1rem 0.55rem;
      border: 1px solid var(--border);
      border-radius: 999px;
    }

    .picked li.is-inherited {
      padding-right: 0.55rem;
      border-style: dashed;
      color: var(--muted);
    }

    .picked button {
      padding: 0 0.3rem;
      border: 0;
      background: transparent;
      color: var(--muted);
      line-height: 1.2;
    }

    .suggestions {
      margin: 0.35rem 0 0;
      padding: 0;
      list-style: none;
      border: 1px solid var(--border);
      border-radius: 6px;
      background: var(--bg);
    }

    .suggestions li + li {
      border-top: 1px solid var(--border);
    }

    .suggestions button.suggestion {
      display: block;
      width: 100%;
      padding: 0.4rem 0.6rem;
      border: 0;
      border-radius: 0;
      background: transparent;
      color: var(--text);
      text-align: left;
    }

    .suggestions button.suggestion:is(:hover, :focus-visible) {
      background: color-mix(in srgb, var(--accent) 12%, var(--bg));
    }

    .locations {
      max-height: 18rem;
      overflow-y: auto;
    }

    .locations button.suggestion {
      display: flex;
      align-items: center;
      gap: 0.5rem;
    }

    .locations [aria-selected="true"] > button.suggestion {
      background: color-mix(in srgb, var(--accent) 12%, var(--bg));
    }

    .locations .icon {
      flex-shrink: 0;
      color: var(--muted);
    }

    .locations .path {
      display: inline-flex;
      flex-wrap: wrap;
      align-items: baseline;
      gap: 0 0.3em;
      min-width: 0;
    }

    .locations :is(.ancestor, .sep),
    .locations .is-hidden .name {
      color: var(--muted);
    }

    .locations .current {
      margin-left: auto;
    }

    .locations .empty {
      padding: 0.4rem 0.6rem;
      color: var(--muted);
    }

    .create {
      display: flex;
      flex-wrap: wrap;
      gap: 0.4rem;
      align-items: center;
      padding: 0.4rem 0.6rem;
    }

    .create select {
      flex: 1 1 8rem;
    }

    .danger {
      margin-right: auto;
    }

    .dates {
      gap: 0.6rem;
    }

    .day-time {
      position: relative;
      display: flex;
      flex-direction: column;
      gap: 0.3rem;
    }

    .day-time__label {
      display: flex;
      align-items: center;
      gap: 0.4rem;
    }

    .day-time__entry {
      display: flex;
      gap: 0.4rem;
    }

    .day-time__entry .input {
      flex: 1 1 auto;
      min-width: 0;
    }

    .day-time__pick {
      display: inline-flex;
      align-items: center;
      justify-content: center;
      flex: 0 0 auto;
      width: 2.25rem;
      padding: 0;
    }

    .calendar {
      position: absolute;
      top: 100%;
      right: 0;
      z-index: 10;
      margin-top: 0.25rem;
      padding: 0.5rem;
      border: 1px solid var(--border);
      border-radius: 8px;
      background: var(--surface);
      box-shadow: 0 6px 24px var(--shadow);
    }

    .calendar__head {
      display: flex;
      align-items: center;
      justify-content: space-between;
      gap: 0.5rem;
      margin-bottom: 0.35rem;
    }

    .calendar__head button {
      display: inline-flex;
      padding: 0.25rem;
      border: 0;
      background: transparent;
      color: var(--muted);
    }

    .calendar__head button:is(:hover, :focus-visible) {
      color: var(--text);
    }

    .calendar__month {
      margin: 0;
      font-weight: 600;
      font-size: 0.9rem;
    }

    .calendar__grid {
      border-collapse: collapse;
      font-size: 0.85rem;
    }

    .calendar__grid th {
      padding: 0.2rem 0;
      font-weight: 400;
      font-size: 0.75rem;
      color: var(--muted);
    }

    .calendar__grid td {
      padding: 1px;
    }

    .calendar__day {
      width: 2rem;
      height: 2rem;
      padding: 0;
      border: 1px solid transparent;
      border-radius: 6px;
      background: transparent;
      color: var(--text);
      font-variant-numeric: tabular-nums;
    }

    .calendar__day:hover {
      background: var(--accent-tint);
    }

    .calendar__day--outside {
      color: var(--muted);
    }

    .calendar__day--today {
      border-color: var(--accent);
    }

    .calendar__day--selected {
      background: var(--accent);
      color: var(--accent-contrast);
    }

    .reads:empty {
      display: none;
    }

    .reads--error {
      color: var(--danger);
    }

    .indefinite,
    .field label.toggle,
    .toggle {
      display: flex;
      align-items: center;
      gap: 0.4rem;
      font-weight: 400;
      color: var(--text);
    }

    .meta {
      margin: 0;
      padding-top: 0.75rem;
      border-top: 1px solid var(--border);
      display: flex;
      flex-direction: column;
      gap: 0.35rem;
      font-size: 0.8rem;
      color: var(--muted);
    }

    .meta div {
      display: flex;
      justify-content: space-between;
      gap: 0.75rem;
    }

    .meta dd {
      margin: 0;
      text-align: right;
    }
  }
</style>
