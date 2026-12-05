<script lang="ts">
  // The keyboard reference that `?` opens (ADR 0031), from the tables in
  // lib/keymap.ts, and the keys that work with no task row focused: Down
  // (or `j` Vim-style) goes to the list, and Escape in a task add field
  // goes back to it. The row keys are the pages' task lists'.
  import { X } from "@lucide/svelte"
  import { helpKey, helpRows, listKey, plain, typing, type Key, type Keymap } from "../lib/keymap"
  import { t } from "../lib/text"

  let { keymap }: { keymap: Keymap } = $props()

  // An action only Vim-style has, such as New task above, is left out of
  // the standard map's list.
  const rows = $derived(helpRows().filter((row) => keymap === "vim" || row.keys.length > 0))

  let dialog: HTMLDialogElement | undefined = $state()

  // A task row's title, or a folder, project, or tag row's link.
  const rowTitle = ".app-main .task-row button.select, .app-main .nav-row [data-nav-stop]"
  const rowStop = "button.select, [data-nav-stop]"
  let lastRow: string | null = null

  // The selected row, else the row last focused, else the first.
  function focusList(): boolean {
    const last = lastRow && document.getElementById(lastRow)
    const title =
      document.querySelector<HTMLElement>(".app-main .task-row.is-selected button.select") ||
      (last instanceof HTMLElement && last.querySelector<HTMLElement>(rowStop)) ||
      document.querySelector<HTMLElement>(rowTitle)
    if (!title) return false
    title.focus()
    return true
  }

  function onfocusin(event: FocusEvent) {
    if (!(event.target instanceof HTMLElement)) return
    const row = event.target.closest<HTMLElement>(".app-main .task-row, .app-main .nav-row")
    if (row?.id && event.target.matches(rowStop)) lastRow = row.id
  }

  function onkeydown(event: KeyboardEvent) {
    if (event.defaultPrevented || document.querySelector("dialog[open]")) return

    if (event.key === "Escape" && event.target instanceof HTMLElement && event.target.closest("[data-new-task]")) {
      if (focusList()) event.preventDefault()
      return
    }

    if (typing(event.target) || !plain(event)) return

    if (helpKey(event)) {
      event.preventDefault()
      dialog?.showModal()
      return
    }

    // Nothing focused: the first key that moves goes to the list.
    const idle = document.activeElement === null || document.activeElement === document.body
    if (idle && listKey(event, keymap) && focusList()) event.preventDefault()
  }

  // Right in the sidebar, with nothing to expand, comes back here.
  $effect(() => {
    const onFocusList = () => focusList()
    window.addEventListener("marskal:focus-list", onFocusList)
    return () => window.removeEventListener("marskal:focus-list", onFocusList)
  })
</script>

<svelte:document {onkeydown} {onfocusin} />

{#snippet keys(list: Key[])}
  {#if list.length > 0}
    <span class="keys">
      {#each list as key, index (index)}
        {#if typeof key === "string"}
          <kbd>{key}</kbd>
        {:else if "chord" in key}
          <kbd>
            {#each key.chord as part, i (i)}
              {#if i > 0}<span class="plus" aria-hidden="true">+</span>{/if}<kbd>{part}</kbd>
            {/each}
          </kbd>
        {:else}
          <kbd>{#each key.seq as part, i (i)}<kbd>{part}</kbd>{/each}</kbd>
        {/if}
      {/each}
    </span>
  {/if}
{/snippet}

<dialog bind:this={dialog} id="keys-help" class={["keys-help", keymap === "vim" && "has-vim"]} aria-labelledby="keys-help-heading">
  <form method="dialog">
    <button type="submit" class="close" aria-label={t("Close")}>
      <X class="icon" />
    </button>
  </form>
  <h2 id="keys-help-heading">{t("Keyboard shortcuts")}</h2>
  <table>
    <thead>
      <tr>
        <th scope="col">{t("Action")}</th>
        <th scope="col">{t("Keys")}</th>
        {#if keymap === "vim"}<th scope="col">{t("Vim-style")}</th>{/if}
      </tr>
    </thead>
    <tbody>
      {#each rows as row (row.action)}
        <tr>
          <th scope="row">{row.action}</th>
          <td>{@render keys(row.keys)}</td>
          {#if keymap === "vim"}<td>{@render keys(row.vim)}</td>{/if}
        </tr>
      {/each}
    </tbody>
  </table>
  <p>
    {t("Keys act on the focused task, folder, project, or tag, not while you type. Off a Mac, Cmd is Ctrl.")}
  </p>
</dialog>

<style>
  /* The type grows with the window, so the table stays readable on a large
     monitor; sizes below are in em to follow it. */
  .keys-help {
    width: min(100% - 2rem, 36em);
    max-height: calc(100% - 2rem);
    padding: 1em 1.25em 1.25em;
    font-size: clamp(0.875rem, 0.5rem + 0.6vw, 1.25rem);
    border: 1px solid var(--border);
    border-radius: 12px;
    background: var(--surface);
    color: var(--text);
  }

  /* Room for the third column. */
  .keys-help.has-vim {
    width: min(100% - 2rem, 46em);
  }

  .keys-help::backdrop {
    background: var(--scrim);
  }

  h2 {
    margin: 0 0 0.75em;
    font-size: 1.15em;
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

  table {
    width: 100%;
    border-collapse: collapse;
    font-size: 1em;
  }

  th,
  td {
    padding: 0.3em 0.75em 0.3em 0;
    text-align: left;
    vertical-align: middle;
  }

  thead th {
    color: var(--muted);
    font-weight: 500;
  }

  .keys {
    display: inline-flex;
    flex-wrap: wrap;
    align-items: center;
    gap: 0.4em 0.6em;
  }

  /* A chord or a sequence: its keys, close together. */
  .keys > kbd:has(kbd) {
    display: inline-flex;
    align-items: center;
    gap: 0.2em;
    font: inherit;
  }

  .plus {
    color: var(--muted);
    font-size: 0.85em;
  }

  /* A keycap: a lighter top face over a deeper bottom edge. */
  kbd kbd,
  .keys > kbd:not(:has(kbd)) {
    display: inline-block;
    min-width: 1.9em;
    padding: 0.1em 0.45em 0.2em;
    border: 1px solid var(--border-strong);
    border-radius: 0.35em;
    background: linear-gradient(var(--surface), color-mix(in oklch, var(--surface), var(--text) 6%));
    box-shadow:
      inset 0 -0.18em 0 color-mix(in oklch, var(--surface), var(--text) 12%),
      0 1px 1px var(--shadow);
    color: var(--text);
    font: inherit;
    font-size: 0.9em;
    line-height: 1.3;
    text-align: center;
  }

  p {
    margin: 0.75em 0 0;
    color: var(--muted);
    font-size: 0.9em;
  }
</style>
