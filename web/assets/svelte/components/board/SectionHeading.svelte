<script lang="ts">
  // A heading on a project page (ADR 0041): Backlog, a section, or Done.
  // Its name is a focus stop, so an empty column is reached through it. A
  // section's is renamed in place: Enter there (the page's keys) opens the
  // field, Enter saves, Escape cancels. The keys that move and remove a
  // section are the page's, on `data-section-stop`.
  import type { Attachment } from "svelte/attachments"
  import { t } from "../../lib/text"

  type Props = {
    id: string
    name: string
    /** A section's id; Backlog and Done have none and cannot be renamed. */
    sectionId?: string
    /** How many cards the column holds, on a board. */
    count?: number
    editing?: boolean
    /** Where a dragged heading would drop: "left", "right", "top", or "bottom". */
    edge?: string | null
    dnd?: Attachment<HTMLElement>
    onrename?: (name: string) => void
  }

  let { id, name, sectionId, count, editing = $bindable(false), edge = null, dnd, onrename }: Props = $props()

  let value = $state("")
  let skipBlur = false

  const noop: Attachment<HTMLElement> = () => {}

  const focus = (input: HTMLInputElement) => {
    value = name
    input.focus()
    input.select()
  }

  function refocus() {
    requestAnimationFrame(() => document.getElementById(`${id}-name`)?.focus())
  }

  function save() {
    const typed = value.trim()
    editing = false
    if (typed !== "" && typed !== name) onrename?.(typed)
  }

  function onkeydown(event: KeyboardEvent) {
    if (event.key === "Enter") {
      event.preventDefault()
      skipBlur = true
      save()
      refocus()
    } else if (event.key === "Escape") {
      event.preventDefault()
      event.stopPropagation()
      skipBlur = true
      editing = false
      refocus()
    }
  }

  function onblur() {
    if (skipBlur) skipBlur = false
    else if (editing) save()
  }
</script>

<h2 {id} class="section-heading" data-edge={edge} {@attach dnd ?? noop}>
  {#if editing}
    <input
      id={`${id}-field`}
      type="text"
      class="section-heading__field"
      aria-label={t("Section name")}
      maxlength="200"
      autocomplete="off"
      bind:value
      {onkeydown}
      {onblur}
      {@attach focus}
    />
  {:else}
    <button
      type="button"
      id={`${id}-name`}
      class="section-heading__name"
      data-section-stop
      data-section-id={sectionId}
      ondblclick={() => {
        if (sectionId) editing = true
      }}
    >
      {name}
    </button>
    {#if count !== undefined}<span class="section-heading__count">{count}</span>{/if}
  {/if}
</h2>

<style>
  .section-heading {
    position: relative;
    display: flex;
    align-items: baseline;
    gap: 0.5rem;
    margin: 0;
    font-size: 0.95rem;
    font-weight: 600;
  }

  .section-heading__name {
    min-width: 0;
    padding: 0.15rem 0.35rem;
    margin-inline-start: -0.35rem;
    border: 0;
    border-radius: 4px;
    background: transparent;
    color: var(--text);
    font: inherit;
    text-align: left;
    overflow-wrap: anywhere;
    cursor: pointer;
  }

  .section-heading__name:focus-visible {
    outline: 2px solid var(--accent);
    outline-offset: 1px;
  }

  .section-heading__count {
    color: var(--muted);
    font-size: 0.85rem;
    font-weight: 400;
    font-variant-numeric: tabular-nums;
  }

  .section-heading__field {
    padding: 0.15rem 0.35rem;
    font: inherit;
  }

  .section-heading[data-edge]::after {
    content: "";
    position: absolute;
    background: var(--accent);
    pointer-events: none;
  }

  .section-heading:is([data-edge="left"], [data-edge="right"])::after {
    top: 0;
    bottom: 0;
    width: 2px;
  }

  .section-heading[data-edge="left"]::after {
    left: -0.6rem;
  }

  .section-heading[data-edge="right"]::after {
    right: -0.6rem;
  }

  .section-heading:is([data-edge="top"], [data-edge="bottom"])::after {
    right: 0;
    left: 0;
    height: 2px;
  }

  .section-heading[data-edge="top"]::after {
    top: -0.4rem;
  }

  .section-heading[data-edge="bottom"]::after {
    bottom: -0.4rem;
  }
</style>
