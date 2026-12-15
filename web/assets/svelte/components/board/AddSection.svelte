<script lang="ts">
  // "Add a section", after the last section of a project page (ADR 0041).
  // The button, or the key `s` (`start`), opens the name field; Enter adds
  // the section last and its heading takes focus, Escape or leaving an
  // empty field closes it. A refused name stays in the field, with why.
  import { Plus } from "@lucide/svelte"
  import type { WriteResult } from "../../lib/live"
  import { t } from "../../lib/text"

  type Props = { id: string; onadd: (name: string) => Promise<WriteResult> }

  let { id, onadd }: Props = $props()

  let adding = $state(false)
  let value = $state("")
  let error = $state("")
  let saving = false

  /** Opens the name field. */
  export function start() {
    adding = true
    requestAnimationFrame(() => document.getElementById(`${id}-name`)?.focus())
  }

  async function submit(event: SubmitEvent) {
    event.preventDefault()
    const name = value.trim()
    if (name === "" || saving) return
    saving = true
    const result = await onadd(name)
    saving = false
    if (!result.ok) {
      error = result.errors.message ?? t("Could not add the section.")
      return
    }
    value = ""
    error = ""
    adding = false
    // The new heading is the last one.
    requestAnimationFrame(() => {
      const stops = document.querySelectorAll<HTMLElement>("[data-section-stop][data-section-id]")
      stops[stops.length - 1]?.focus()
    })
  }

  function onkeydown(event: KeyboardEvent) {
    if (event.key !== "Escape") return
    event.preventDefault()
    event.stopPropagation()
    close()
  }

  function close() {
    adding = false
    value = ""
    error = ""
    requestAnimationFrame(() => document.getElementById(`${id}-button`)?.focus())
  }

  function onfocusout(event: FocusEvent) {
    const form = event.currentTarget as HTMLElement
    if (form.contains(event.relatedTarget as Node | null)) return
    if (value.trim() === "" && !saving) {
      adding = false
      error = ""
    }
  }
</script>

{#if adding}
  <form {id} class="add-section" onsubmit={submit} {onfocusout}>
    <label for={`${id}-name`} class="sr-only">{t("Section name")}</label>
    <input
      id={`${id}-name`}
      type="text"
      maxlength="200"
      autocomplete="off"
      enterkeyhint="done"
      placeholder={t("Section name")}
      bind:value
      oninput={() => (error = "")}
      {onkeydown}
    />
    <button type="submit">{t("Add")}</button>
    {#if error}<p class="field-error">{error}</p>{/if}
  </form>
{:else}
  <button type="button" id={`${id}-button`} class="add-section__button" onclick={start}>
    <Plus class="icon" aria-hidden="true" />
    {t("Add a section")}
  </button>
{/if}

<style>
  .add-section {
    display: flex;
    flex-wrap: wrap;
    gap: 0.5rem;
    align-items: center;
  }

  .add-section input {
    flex: 1 1 10rem;
  }

  .add-section .field-error {
    flex-basis: 100%;
    margin: 0;
  }

  .add-section__button {
    display: inline-flex;
    align-items: center;
    gap: 0.35rem;
    border-color: transparent;
    background: transparent;
    color: var(--muted);
  }

  .add-section__button:is(:hover, :focus-visible) {
    color: var(--accent);
    background: var(--accent-tint);
  }
</style>
