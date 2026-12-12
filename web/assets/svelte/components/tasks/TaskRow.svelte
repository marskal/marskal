<script lang="ts">
  // One task row (MarskalWeb.TaskComponents.list/1's <li>): the disclosure
  // in an outline, the check, the title (the row's focus stop, which the
  // list keys move between), its URL, its marks (flag, repeat, inbox,
  // unavailable, deferred, planned, due), its tags, and its notes.
  //
  // A click on the row selects it in the inspector (shell/Shell.svelte, by
  // `data-inspect-type`/`data-inspect-id`); the title is a button that
  // does the same. The list (TaskList.svelte) marks the selected row.
  import {
    AlarmClock,
    Calendar,
    ChevronDown,
    ChevronRight,
    Flag,
    Hourglass,
    Repeat,
    Square,
    SquareCheckBig,
    SquareOff,
  } from "@lucide/svelte"
  import type { Attachment } from "svelte/attachments"
  import { paths } from "../../lib/shell"
  import { t } from "../../lib/text"
  import UrlLink from "../../shell/inspector/UrlLink.svelte"
  import TagPath from "../../shell/inspector/TagPath.svelte"
  import Notes from "../Notes.svelte"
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
  const flagLabel = $derived(row.own_flag ? t("Flagged") : t("Flagged by its project"))
  const inheritedHint = t("From the task or project above")
  const deferredTitle = $derived(
    row.deferred?.until ? t("Deferred until %{when}", { when: row.deferred.until }) : t("Deferred"),
  )
  const plannedTitle = $derived.by(() => {
    if (!row.planned) return ""
    const what = t("Planned %{when}", { when: row.planned.text })
    return row.planned.inherited ? `${what}. ${inheritedHint}` : what
  })
  const dueTitle = $derived.by(() => {
    if (!row.due) return ""
    const what = t("Due %{when}", { when: row.due.text })
    return row.due.inherited ? `${what}. ${inheritedHint}` : what
  })
  const hasMarks = $derived(
    (markInbox && row.inbox) ||
      row.planned !== null ||
      row.due !== null ||
      row.unavailable ||
      row.deferred !== null ||
      row.repeating ||
      row.flagged,
  )

  function tagTitle(tag: Row["tags"][number]) {
    return [
      tag.path.join(" › "),
      tag.inherited && t("from the project"),
      tag.state === "on_hold" && t("on hold"),
      tag.state === "dropped" && t("dropped"),
    ]
      .filter(Boolean)
      .join(" · ")
  }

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
    <div class="meta">
      {#if hasMarks}
        <span class="marks">
          {#if row.flagged}
            <span class="mark mark--flag" title={flagLabel}><Flag class="icon" aria-label={flagLabel} /></span>
          {/if}
          {#if row.repeating}
            <span class="mark mark--repeat" title={t("Repeats")}><Repeat class="icon" aria-label={t("Repeats")} /></span>
          {/if}
          {#if markInbox && row.inbox}
            <span class="mark mark--inbox">{t("Inbox")}</span>
          {/if}
          {#if row.unavailable}
            <span class="mark mark--unavailable">{t("Unavailable")}</span>
          {/if}
          {#if row.deferred}
            <span class="mark mark--date mark--deferred" title={deferredTitle}>
              <Hourglass class="icon date-icon" aria-hidden="true" />
              <span class="sr-only">{deferredTitle}</span>
              {#if row.deferred.until}<span aria-hidden="true">{row.deferred.until}</span>{/if}
            </span>
          {/if}
          {#if row.planned}
            <span
              class={[
                "mark mark--date mark--planned",
                row.planned.today && "mark--today",
                row.planned.inherited && "mark--inherited",
              ]}
              title={plannedTitle}
            >
              <Calendar class="icon date-icon" aria-hidden="true" />
              <span class="sr-only">{t("Planned")}</span>
              {row.planned.text}
            </span>
          {/if}
          {#if row.due}
            <span
              class={[
                "mark mark--date mark--due",
                row.due.overdue && "mark--overdue",
                row.due.inherited && "mark--inherited",
              ]}
              title={dueTitle}
            >
              <AlarmClock class="icon date-icon" aria-hidden="true" />
              <span class="sr-only">{t("Due")}</span>
              {row.due.text}
            </span>
          {/if}
        </span>
      {/if}
      {#if row.tags.length > 0}
        <ul class="tag-chips">
          {#each row.tags as tag (tag.id)}
            <li class={[tag.inherited && "is-inherited", `is-${tag.state}`]}>
              <a href={paths.tag(tag.id)} title={tagTitle(tag)} data-tag-id={tag.id}><TagPath path={tag.path} /></a>
            </li>
          {/each}
        </ul>
      {/if}
    </div>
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
  .task-row:is(.is-selected, :has(button.select:focus-visible)) {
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

  .meta {
    display: flex;
    flex-wrap: wrap;
    align-items: center;
    gap: 0.3rem;
    margin-top: 0.3rem;
  }

  .meta:not(:has(*)) {
    display: none;
  }

  .marks {
    display: inline-flex;
    flex-wrap: wrap;
    gap: 0.3rem;
    font-size: 0.8rem;
    color: var(--muted);
  }

  .mark {
    padding: 0 0.4rem;
    border: 1px solid var(--border);
    border-radius: 4px;
  }

  .mark--repeat,
  .mark--flag {
    display: inline-flex;
    align-items: center;
    padding: 0;
    border: 0;
    color: var(--muted);
  }

  .mark--flag {
    color: var(--flag);
  }

  .mark--overdue {
    border-color: currentColor;
    color: var(--danger);
  }

  /* A date: its icon and when, with the date's name for screen readers. */
  .mark--date {
    display: inline-flex;
    align-items: center;
    gap: 0.25rem;
  }

  .mark--date :global(.icon) {
    width: 0.9em;
    height: 0.9em;
  }

  .mark--today {
    border-color: currentColor;
    color: var(--accent);
  }

  .mark--inherited {
    border-style: dashed;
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

  /* MarskalWeb.TagComponents.chips/1. */
  .tag-chips {
    display: flex;
    flex-wrap: wrap;
    gap: 0.3rem;
    margin: 0;
    padding: 0;
    list-style: none;
    font-size: 0.8rem;
  }

  .tag-chips a {
    display: inline-flex;
    padding: 0.05rem 0.5rem;
    border: 1px solid var(--border);
    border-radius: 999px;
    background: var(--bg);
    color: var(--text);
    text-decoration: none;
  }

  .tag-chips a:is(:hover, :focus-visible) {
    border-color: var(--accent);
  }

  .tag-chips .is-inherited a {
    border-style: dashed;
    background: transparent;
  }

  .tag-chips :is(.is-on_hold, .is-dropped) a {
    color: var(--muted);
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
