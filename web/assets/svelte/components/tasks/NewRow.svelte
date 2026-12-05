<script lang="ts">
  // A task being added inline, by `o` and `O` (ADR 0031), as
  // MarskalWeb.TaskComponents' new row. Enter adds it and opens the next
  // row below it; Escape, or Enter on an empty title, ends. What leaving
  // the title does is the list's (TaskList.svelte): beside the inspector,
  // a title with text is saved and the inspector edits the task.
  import { Square } from "@lucide/svelte"
  import { t } from "../../lib/text"

  type Props = {
    /** The title, shared with the inspector's copy (lib/draft.svelte.ts). */
    row: { title: string }
    fieldId: string
    depth: number
    disclosures: boolean
    onenter: () => void
    onescape: () => void
    onleave: () => void
  }

  let { row, fieldId, depth, disclosures, onenter, onescape, onleave }: Props = $props()

  // Enter submits, so the blur that may follow must not save a second time.
  let skipBlur = false

  function onkeydown(event: KeyboardEvent) {
    if (event.key === "Enter") skipBlur = true
    if (event.key === "Escape") {
      event.preventDefault()
      onescape()
    }
  }

  function onfocusout() {
    const skip = skipBlur
    skipBlur = false
    if (!skip) setTimeout(onleave, 0)
  }

  const focus = (input: HTMLInputElement) => {
    input.focus()
  }
</script>

<li id="task-new" class="task-new" style:--depth={depth > 0 ? depth : null}>
  {#if disclosures}<span class="disclosure-space" aria-hidden="true"></span>{/if}
  <span class="check-space" aria-hidden="true"><Square class="icon" /></span>
  <form
    id="task-new-form"
    onsubmit={(event) => {
      event.preventDefault()
      onenter()
    }}
    {onfocusout}
  >
    <input
      id={fieldId}
      type="text"
      name="title"
      autocomplete="off"
      enterkeyhint="next"
      placeholder={t("New task")}
      aria-label={t("New task")}
      bind:value={row.title}
      {onkeydown}
      {@attach focus}
    />
  </form>
</li>

<style>
  .task-new {
    display: flex;
    align-items: center;
    gap: 0.6rem;
    padding: 0.6rem 0.5rem;
    border-bottom: 1px solid var(--border);
  }

  .task-new[style*="--depth"] {
    margin-inline-start: calc(var(--depth) * 1.75rem);
  }

  .disclosure-space {
    flex: 0 0 1.5rem;
    margin-inline-end: -0.5rem;
  }

  .check-space {
    display: inline-grid;
    flex: 0 0 2rem;
    place-items: center;
    height: 2rem;
    color: var(--muted);
  }

  .check-space :global(.icon) {
    width: 1.5rem;
    height: 1.5rem;
  }

  form {
    flex: 1 1 auto;
    margin: 0;
  }

  input[type="text"] {
    width: 100%;
    padding: 0;
    border: 0;
    border-radius: 0;
    background: transparent;
    color: inherit;
    font: inherit;
  }

  input[type="text"]:focus-visible {
    outline: none;
  }
</style>
