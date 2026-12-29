<script lang="ts">
  // One task row: the disclosure
  // in an outline, the check, the title (the row's focus stop, which the
  // list keys move between), its URL, its marks (flag, repeat, inbox,
  // unavailable, deferred, planned, due), its tags, and its notes.
  //
  // A click on the row selects it in the inspector (shell/Shell.svelte, by
  // `data-inspect-type`/`data-inspect-id`); the title is a button that
  // does the same. The list (TaskList.svelte) marks the selected row.
  import { ChevronDown, ChevronRight, Square, SquareCheckBig, SquareOff } from "@lucide/svelte"
  import type { Attachment } from "svelte/attachments"
  import { taskMenu } from "../../lib/task_menu.svelte"
  import { t } from "../../lib/text"
  import UrlLink from "../../shell/inspector/UrlLink.svelte"
  import Notes from "../Notes.svelte"
  import RowMeta from "./RowMeta.svelte"
  import type { Row, Shown } from "./rows"

  type Props = {
    shown: Shown
    /** An outline or nested list: depth and disclosures count. */
    nested: boolean
    /** Some row has subtasks, so every row keeps the disclosure column. */
    disclosures: boolean
    collapsed: boolean
    selected: boolean
    markInbox: boolean
    /** Where a drag would drop, on this row: a Pragmatic instruction type. */
    drop: string | null
    /** For a drop out of a group: how many levels out. */
    shift: number | null
    dragging: boolean
    /** Below the row being dragged: it moves with it, so it hides meanwhile. */
    carried?: boolean
    dnd?: Attachment<HTMLElement>
    oncheck: (row: Row) => void
    ontoggle: (row: Row) => void
    onselect: (row: Row) => void
  }

  let {
    shown,
    nested,
    disclosures,
    collapsed,
    selected,
    markInbox,
    drop,
    shift,
    dragging,
    carried = false,
    dnd,
    oncheck,
    ontoggle,
    onselect,
  }: Props = $props()

  const row = $derived(shown.row)
  const depth = $derived(shown.depth)
  const resolved = $derived(row.state !== "to_do" || row.resolved_above)
  const checkLabel = $derived(row.state === "to_do" ? t("Mark as done") : t("Reopen"))
  const noop: Attachment<HTMLElement> = () => {}
</script>

<li
  id={`task-${row.id}`}
  class={[
    "task-row",
    selected && "is-selected",
    (row.unavailable || row.deferred) && "is-unavailable",
    resolved && "is-resolved",
    dragging && "is-dragging",
    carried && "is-carried",
    taskMenu.open?.row.id === row.id && "has-menu",
  ]}
  style:--depth={depth > 0 ? depth : null}
  data-depth={nested ? depth : undefined}
  data-drop={drop}
  style:--shift={shift}
  data-inspect-type="task"
  data-inspect-id={row.id}
  aria-current={selected ? "true" : undefined}
  {@attach dnd ?? noop}
>
  {#if disclosures}
    <span class="disclosure">
      {#if shown.children}
        <button
          type="button"
          aria-expanded={!collapsed}
          aria-label={collapsed ? t("Show subtasks") : t("Hide subtasks")}
          onclick={() => ontoggle(row)}
        >
          {#if collapsed}
            <ChevronRight class="icon" aria-hidden="true" />
          {:else}
            <ChevronDown class="icon" aria-hidden="true" />
          {/if}
        </button>
      {/if}
    </span>
  {/if}
  <span class="check-form">
    <button
      type="button"
      class={["check", row.state === "done" && "check--done", row.state === "dropped" && "check--dropped"]}
      title={checkLabel}
      aria-label={checkLabel}
      onclick={() => oncheck(row)}
    >
      {#if row.state === "dropped"}
        <span class="check__dropped" aria-hidden="true"><SquareOff class="icon" /></span>
      {:else if row.state === "done"}
        <span class="check__complete" aria-hidden="true"><SquareCheckBig class="icon" /></span>
      {:else}
        <span class="check__idle" aria-hidden="true"><Square class="icon" /></span>
        <span class="check__hint" aria-hidden="true"><SquareCheckBig class="icon" /></span>
      {/if}
    </button>
  </span>
  <div class="body">
    <button type="button" class="select title" onclick={() => onselect(row)}>
      {#if !nested && row.crumb}
        <span class="crumb">{row.crumb}<span class="chevron" aria-hidden="true">›</span></span>
      {/if}
      {row.title}
    </button>
    <UrlLink url={row.url} safe={row.url_safe} />
    <RowMeta {row} {markInbox} />
    {#if row.notes_html}<Notes html={row.notes_html} />{/if}
  </div>
</li>

<style>
  .task-row {
    position: relative;
    display: flex;
    flex-wrap: wrap;
    gap: 0.25rem 0.6rem;
    align-items: flex-start;
    justify-content: space-between;
    padding: 0.6rem 0.5rem;
    border-bottom: 1px solid var(--border);
    cursor: pointer;
    /* The whole row drags; text in it is not selected as it does. */
    -webkit-user-select: none;
    user-select: none;
  }

  .task-row:hover {
    background: color-mix(in oklch, var(--text) 4%, transparent);
  }

  .check-form {
    flex: 0 0 auto;
    margin: 0;
  }

  .check {
    display: inline-grid;
    place-items: center;
    width: 2rem;
    height: 2rem;
    padding: 0;
    border: 0;
    border-radius: 6px;
    background: transparent;
    color: var(--text);
    cursor: pointer;
  }

  .check :global(.icon) {
    width: 1.5rem;
    height: 1.5rem;
  }

  .check__idle,
  .check__hint,
  .check__complete,
  .check__dropped {
    grid-area: 1 / 1;
    display: grid;
    place-items: center;
    transition: opacity 0.12s ease;
  }

  .check__hint {
    opacity: 0;
  }

  .check:is(:hover, :focus-visible) .check__idle {
    opacity: 0;
  }

  .check:is(:hover, :focus-visible) .check__hint {
    opacity: 0.4;
  }

  .check--done {
    color: var(--accent);
  }

  .check--dropped {
    color: var(--muted);
  }

  /* One highlight for the current row, however it was reached: a click
     selects it, and so do the keys (ADR 0031). Where the keys only move
     focus, the focused row takes the same tint. */
  .task-row:is(.is-selected, .has-menu, :has(button.select:focus-visible)) {
    background: var(--accent-tint);
  }

  button.select {
    display: block;
    width: 100%;
    border: 0;
    background: transparent;
    padding: 0;
    color: inherit;
    font: inherit;
    text-align: left;
    cursor: pointer;
  }

  button.select:focus-visible {
    outline: none;
  }

  .check:focus-visible {
    outline: 2px solid var(--accent);
    outline-offset: 2px;
  }

  @media (max-width: 48rem) {
    .check {
      width: 2.75rem;
      height: 2.75rem;
      margin-block: -0.375rem;
      margin-inline-start: -0.375rem;
    }
  }

  .body {
    flex: 1 1 12rem;
    min-width: 0;
  }

  .title {
    min-width: 0;
  }

  .task-row[style*="--depth"] {
    margin-inline-start: calc(var(--depth) * 1.75rem);
  }

  .disclosure {
    flex: 0 0 1.5rem;
    align-self: center;
    margin-inline-end: -0.5rem;
  }

  .disclosure button {
    display: grid;
    place-items: center;
    width: 1.5rem;
    height: 1.5rem;
    padding: 0;
    border: 0;
    border-radius: 4px;
    background: transparent;
    color: var(--muted);
    cursor: pointer;
  }

  .disclosure :global(.icon) {
    width: 1rem;
    height: 1rem;
  }

  .disclosure button:focus-visible {
    outline: 2px solid var(--accent);
    outline-offset: 1px;
  }

  .task-row.is-dragging {
    opacity: 0.4;
    border-style: dashed;
  }

  .task-row.is-carried {
    display: none;
  }

  /* Where a drop lands: a line above or below the row, one level in for a
     subtask, or out by --shift levels below the last of a group. */
  .task-row[data-drop]::after {
    content: "";
    position: absolute;
    right: 0;
    left: 0;
    height: 2px;
    background: var(--accent);
    pointer-events: none;
  }

  .task-row[data-drop="reorder-above"]::after {
    top: -1px;
  }

  .task-row:is([data-drop="reorder-below"], [data-drop="make-child"], [data-drop="reparent"])::after {
    bottom: -1px;
  }

  .task-row[data-drop="make-child"]::after {
    left: 1.75rem;
  }

  .task-row[data-drop="reparent"]::after {
    left: calc(var(--shift, 0) * -1.75rem);
  }

  .crumb {
    color: var(--muted);
    font-size: 0.85em;
  }

  .crumb .chevron {
    margin-inline: 0.35em;
  }

  .task-row:is(.is-unavailable, .is-resolved) .title {
    color: var(--muted);
  }

  .task-row.is-resolved:has(.check--done) .title {
    text-decoration: line-through;
  }

  /* The notes: two lines at most. */
  .body :global(.notes) {
    display: -webkit-box;
    margin-top: 0.25rem;
    overflow: hidden;
    -webkit-box-orient: vertical;
    -webkit-line-clamp: 2;
    line-clamp: 2;
    color: var(--muted);
    font-size: 0.875rem;
  }
</style>
