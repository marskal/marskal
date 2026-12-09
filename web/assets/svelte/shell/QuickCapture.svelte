<script lang="ts">
  // The phone's add button and the sheet behind it, which adds a task to
  // the inbox from any page (MarskalWeb.Shell.QuickCaptureController). The
  // `n` key opens it too, on a list with no add field of its own
  // (`focusNew` in lib/keymap.ts sends `marskal:quick-capture`).
  import { Plus, X } from "@lucide/svelte"
  import { write } from "../lib/live"
  import { t } from "../lib/text"
  import { toast } from "../lib/toast.svelte"
  import { uuidv7 } from "../lib/uuidv7"

  let dialog: HTMLDialogElement | undefined = $state()
  let field: HTMLInputElement | undefined = $state()
  let title = $state("")
  let error: string | null = $state(null)
  let busy = false
  // One command per form, so an add sent twice is one task; a new form
  // after an add gets a new one.
  let commandId = uuidv7()

  function open() {
    if (!dialog) return
    if (!dialog.open) dialog.showModal()
    field?.focus()
  }

  $effect(() => {
    window.addEventListener("marskal:quick-capture", open)
    return () => window.removeEventListener("marskal:quick-capture", open)
  })

  // A tap on the backdrop targets the dialog itself, outside its box.
  function onDialogClick(event: MouseEvent) {
    if (event.target !== dialog) return
    const box = dialog.getBoundingClientRect()
    const outside =
      event.clientX < box.left || event.clientX > box.right || event.clientY < box.top || event.clientY > box.bottom
    if (outside) dialog.close()
  }

  async function onsubmit(event: SubmitEvent) {
    event.preventDefault()
    if (busy) return
    busy = true
    const result = await write("/next/shell/quick-capture", { title, command_id: commandId }, { reload: true })
    busy = false

    if (result.ok) {
      title = ""
      error = null
      commandId = uuidv7()
      dialog?.close()
      toast("info", t("Added to the inbox."))
    } else if (result.errors.title) {
      error = result.errors.title
    } else {
      toast("error", t("Could not add task."))
    }
  }
</script>

<div id="quick-capture" class="quick-capture">
  <button type="button" class="open" aria-label={t("Add to inbox")} aria-controls="quick-capture-sheet" onclick={open}>
    <Plus class="icon" />
  </button>

  <!-- svelte-ignore a11y_click_events_have_key_events, a11y_no_noninteractive_element_interactions -->
  <dialog bind:this={dialog} id="quick-capture-sheet" aria-labelledby="quick-capture-heading" onclick={onDialogClick}>
    <button type="button" class="close" aria-label={t("Close")} onclick={() => dialog?.close()}>
      <X class="icon" />
    </button>
    <form id="quick-capture-form" {onsubmit}>
      <h2 id="quick-capture-heading"><label for="quick-capture-title">{t("Add to inbox")}</label></h2>
      <input
        bind:this={field}
        bind:value={title}
        type="text"
        name="task[title]"
        id="quick-capture-title"
        autocomplete="off"
        enterkeyhint="done"
        required
        aria-invalid={error ? "true" : undefined}
        aria-describedby={error ? "quick-capture-error" : undefined}
      />
      <button type="submit">{t("Add")}</button>
      {#if error}<p id="quick-capture-error" class="error field-error">{error}</p>{/if}
    </form>
  </dialog>
</div>

<style>
  .open {
    display: none;
  }

  dialog {
    width: 100%;
    max-width: 32rem;
    margin: auto auto 0;
    padding: 1rem 1rem calc(1rem + env(safe-area-inset-bottom));
    border: 0;
    border-radius: 12px 12px 0 0;
    background: var(--surface);
    color: var(--text);
  }

  dialog::backdrop {
    background: var(--scrim);
  }

  form {
    display: grid;
    grid-template-columns: minmax(0, 1fr) auto;
    gap: 0.5rem;
  }

  h2 {
    grid-column: 1 / -1;
    margin: 0 0 0.25rem;
    font-size: 1rem;
  }

  .close {
    position: absolute;
    top: 0.5rem;
    right: 0.5rem;
    display: inline-flex;
    align-items: center;
    justify-content: center;
    width: 2.75rem;
    height: 2.75rem;
    padding: 0;
    border: 0;
    background: transparent;
    color: var(--muted);
  }

  .error {
    grid-column: 1 / -1;
  }

  @media (max-width: 720px) {
    .open {
      display: inline-flex;
      align-items: center;
      justify-content: center;
      position: fixed;
      right: 1rem;
      bottom: calc(4.5rem + env(safe-area-inset-bottom));
      z-index: 15;
      width: 3.5rem;
      height: 3.5rem;
      padding: 0;
      border: 0;
      border-radius: 50%;
      background: var(--accent);
      color: var(--accent-contrast);
      box-shadow: 0 0.25rem 0.75rem var(--shadow);
    }

    .open :global(.icon) {
      width: 1.5rem;
      height: 1.5rem;
    }
  }
</style>
