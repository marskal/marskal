<script lang="ts">
  // A card on a project board (ADR 0041): a root task, with what a task
  // row shows (the check, the title, its URL, marks, and tags), and its
  // subtasks inside, in outline order, behind a toggle that counts them.
  // The title is the card's focus stop; the board's keys work from it.
  import { ChevronDown, ChevronRight, Square, SquareCheckBig, SquareOff } from "@lucide/svelte"
  import type { Attachment } from "svelte/attachments"
  import { taskMenu } from "../../lib/task_menu.svelte"
  import { nt, t } from "../../lib/text"
  import UrlLink from "../../shell/inspector/UrlLink.svelte"
  import { collapsed } from "../tasks/collapsed.svelte"
  import RowMeta from "../tasks/RowMeta.svelte"
  import type { Row, Shown } from "../tasks/rows"
  import TaskRow from "../tasks/TaskRow.svelte"

  type Props = {
    row: Row
    /** Its subtasks as the card shows them, depth counted from the first level. */
    below: Shown[]
    /** How many subtasks it has, collapsed or not. */
    count: number
    selected: string | null
    dragging: boolean
    /** Where a dragged card would drop, beside this one. */
    edge: "top" | "bottom" | null
    dnd?: Attachment<HTMLElement>
    oncheck: (row: Row) => void
    ontoggle: (row: Row) => void
    onselect: (row: Row) => void
  }

  let { row, below, count, selected, dragging, edge, dnd, oncheck, ontoggle, onselect }: Props = $props()

  const open = $derived(!collapsed.has(row.id))
  const checkLabel = $derived(row.state === "to_do" ? t("Mark as done") : t("Reopen"))
  const disclosures = $derived(below.some((item) => item.children))
  const noop: Attachment<HTMLElement> = () => {}
</script>

<li
  id={`task-${row.id}`}
  class={[
    "task-row",
    "board-card",
    selected === row.id && "is-selected",
    (row.unavailable || row.deferred) && "is-unavailable",
    row.state !== "to_do" && "is-resolved",
    row.state === "done" && "is-done",
    dragging && "is-dragging",
    taskMenu.open?.row.id === row.id && "has-menu",
  ]}
  data-inspect-type="task"
  data-inspect-id={row.id}
  data-edge={edge}
  aria-current={selected === row.id ? "true" : undefined}
  {@attach dnd ?? noop}
>
  <div class="card-head">
    <button
      type="button"
      class={["check", row.state === "done" && "check--done", row.state === "dropped" && "check--dropped"]}
      title={checkLabel}
      aria-label={checkLabel}
      onclick={() => oncheck(row)}
    >
      {#if row.state === "dropped"}
        <SquareOff class="icon" aria-hidden="true" />
      {:else if row.state === "done"}
        <SquareCheckBig class="icon" aria-hidden="true" />
      {:else}
        <Square class="icon" aria-hidden="true" />
      {/if}
    </button>
    <div class="body">
      <button type="button" class="select title" onclick={() => onselect(row)}>{row.title}</button>
      <UrlLink url={row.url} safe={row.url_safe} />
      <RowMeta {row} />
    </div>
  </div>
  {#if count > 0}
    <button type="button" class="subtasks-toggle" aria-expanded={open} onclick={() => ontoggle(row)}>
      {#if open}<ChevronDown class="icon" aria-hidden="true" />{:else}<ChevronRight class="icon" aria-hidden="true" />{/if}
      {nt("%{count} subtask", "%{count} subtasks", count)}
    </button>
    {#if open}
      <ul class="card-subtasks">
        {#each below as item (item.row.id)}
          <TaskRow
            shown={item}
            nested
            {disclosures}
            collapsed={collapsed.has(item.row.id)}
            selected={selected === item.row.id}
            markInbox={false}
            drop={null}
            shift={null}
            dragging={false}
            oncheck={oncheck}
            ontoggle={ontoggle}
            {onselect}
          />
        {/each}
      </ul>
    {/if}
  {/if}
</li>

<style>
  .board-card {
    position: relative;
    display: flex;
    flex-direction: column;
    gap: 0.35rem;
    padding: 0.5rem 0.6rem;
    border: 1px solid var(--border);
    border-radius: var(--radius);
    background: var(--surface, var(--bg));
    cursor: grab;
    -webkit-user-select: none;
    user-select: none;
  }

  .board-card:hover {
    border-color: var(--border-strong);
  }

  .board-card:is(.is-selected, .has-menu, :has(.card-head button.select:focus-visible)) {
    border-color: var(--accent);
    background: var(--accent-tint);
  }

  .board-card.is-dragging {
    opacity: 0.4;
    border-style: dashed;
  }

  .card-head {
    display: flex;
    gap: 0.4rem;
    align-items: flex-start;
  }

  .check {
    display: inline-grid;
    flex: 0 0 auto;
    place-items: center;
    width: 1.75rem;
    height: 1.75rem;
    padding: 0;
    border: 0;
    border-radius: 6px;
    background: transparent;
    color: var(--text);
    cursor: pointer;
  }

  .check :global(.icon) {
    width: 1.25rem;
    height: 1.25rem;
  }

  .check--done {
    color: var(--accent);
  }

  .check--dropped {
    color: var(--muted);
  }

  .check:focus-visible {
    outline: 2px solid var(--accent);
    outline-offset: 2px;
  }

  .body {
    flex: 1 1 auto;
    min-width: 0;
    padding-top: 0.15rem;
  }

  button.select {
    display: block;
    width: 100%;
    padding: 0;
    border: 0;
    background: transparent;
    color: inherit;
    font: inherit;
    text-align: left;
    overflow-wrap: anywhere;
    cursor: pointer;
  }

  button.select:focus-visible {
    outline: none;
  }

  .board-card:is(.is-unavailable, .is-resolved) .card-head .title {
    color: var(--muted);
  }

  .board-card.is-done .card-head .title {
    text-decoration: line-through;
  }

  .subtasks-toggle {
    display: inline-flex;
    align-self: flex-start;
    align-items: center;
    gap: 0.2rem;
    padding: 0.1rem 0.3rem;
    border: 0;
    background: transparent;
    color: var(--muted);
    font-size: 0.8rem;
  }

  .subtasks-toggle :global(.icon) {
    width: 0.9rem;
    height: 0.9rem;
  }

  .card-subtasks {
    margin: 0;
    padding: 0;
    list-style: none;
    font-size: 0.9rem;
  }

  /* A card is narrow: a subtask keeps its check beside its title. */
  .card-subtasks :global(.task-row) {
    flex-wrap: nowrap;
    padding: 0.35rem 0.25rem;
  }

  .card-subtasks :global(.task-row .body) {
    flex: 1 1 0;
  }

  .card-subtasks :global(.task-row .check) {
    width: 1.5rem;
    height: 1.5rem;
    margin: 0;
  }

  .card-subtasks :global(.task-row .check .icon) {
    width: 1.1rem;
    height: 1.1rem;
  }

  .card-subtasks :global(.task-row[style*="--depth"]) {
    margin-inline-start: calc(var(--depth) * 1.25rem);
  }

  .card-subtasks :global(.task-row:last-child) {
    border-bottom: 0;
  }

  .board-card[data-edge]::after {
    content: "";
    position: absolute;
    right: 0;
    left: 0;
    height: 2px;
    background: var(--accent);
    pointer-events: none;
  }

  .board-card[data-edge="top"]::after {
    top: -0.3rem;
  }

  .board-card[data-edge="bottom"]::after {
    bottom: -0.3rem;
  }
</style>
