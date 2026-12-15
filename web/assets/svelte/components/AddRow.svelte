<script lang="ts">
  // A place to add something: a task, a section, a project, a folder, a
  // tag. Closed, it is one muted row, "+ Add a task", and a focus stop.
  // A click or Enter opens the field in its place (`children`), shaped as
  // what it adds; one add row is open at a time (lib/adder.svelte.ts).
  // Leaving an empty field, or Escape in it, closes it again. A field that
  // holds text (`keep`) stays open.
  //
  // `pinned` keeps it open, for a page that is for typing in (the inbox).
  import { Plus } from "@lucide/svelte"
  import type { Snippet } from "svelte"
  import { adder, closeAdder, openAdder } from "../lib/adder.svelte"

  type Props = {
    /** The field's form id; the closed row is `${id}-open`. */
    id: string
    label: string
    keep?: boolean
    pinned?: boolean
    /** `data-new-task`, for `n` with no outline (lib/keymap.ts focusNew). */
    newTask?: boolean
    children: Snippet
  }

  let { id, label, keep = false, pinned = false, newTask = false, children }: Props = $props()

  let root: HTMLElement | undefined = $state()
  const open = $derived(pinned || keep || adder.open === id)

  // Emptied with focus gone elsewhere, as after saving to the inspector.
  let kept = false
  $effect(() => {
    const was = kept
    kept = keep
    if (!was || keep || pinned) return
    const active = document.activeElement
    if (root && !root.contains(active) && active !== document.body) closeAdder(id)
  })

  function onfocusout() {
    setTimeout(() => {
      if (keep || pinned || !root) return
      const active = document.activeElement
      // Leaving the window is not leaving the field.
      if ((active === null || active === document.body) && !document.hasFocus()) return
      if (!root.contains(active)) closeAdder(id)
    }, 0)
  }

  // Escape empties a task's field first (AddTask), so this waits for it.
  function onkeydown(event: KeyboardEvent) {
    if (event.key !== "Escape" || pinned) return
    requestAnimationFrame(() => {
      if (keep) return
      const inside = root?.contains(document.activeElement) || document.activeElement === document.body
      closeAdder(id)
      if (inside) requestAnimationFrame(() => document.getElementById(`${id}-open`)?.focus())
    })
  }
</script>

<!-- svelte-ignore a11y_no_static_element_interactions -->
<div bind:this={root} class="add-row" {onfocusout} {onkeydown}>
  {#if open}
    {@render children()}
  {:else}
    <button
      type="button"
      id={`${id}-open`}
      class="add-row__button"
      data-new-task={newTask ? "task" : undefined}
      onclick={() => openAdder(id)}
    >
      <Plus class="icon" aria-hidden="true" />
      {label}
    </button>
  {/if}
</div>

<style>
  .add-row {
    margin: 0 0 1rem;
  }

  .add-row :global(.add-form) {
    margin: 0;
  }

  .add-row__button {
    display: flex;
    align-items: center;
    gap: 0.5rem;
    width: 100%;
    min-height: 2.75rem;
    padding: 0 0.5rem;
    border: 0;
    border-radius: var(--radius);
    background: transparent;
    color: var(--muted);
    font: inherit;
    text-align: left;
    cursor: pointer;
  }

  .add-row__button:hover {
    color: var(--accent);
  }

  .add-row__button:focus-visible {
    outline: 2px solid var(--accent);
    outline-offset: -2px;
    color: var(--accent);
  }
</style>
