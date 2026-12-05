<script lang="ts">
  // A task's or project's notes: the field in the form, and the same notes
  // again in a dialog with the whole window to write in and the rendered
  // Markdown beside them (MarskalWeb.InspectorPanel's notes_field and
  // notes_dialog). Both edit one value, saved as it is typed; opening the
  // dialog carries the caret across. Preview and Wrap are the viewer's
  // choice, kept in the browser.
  import { Columns2, Maximize2, Minimize2, WrapText } from "@lucide/svelte"
  import { t } from "../../lib/text"
  import type { SavedText } from "./field.svelte"

  type Props = {
    form: "task" | "project"
    title: string
    notes: SavedText
    html: string | null
    placeholder: string
  }

  let { form, title, notes, html, placeholder }: Props = $props()

  const settings = ["preview", "wrap"] as const
  type Setting = (typeof settings)[number]
  const storageKey = (setting: Setting) => `marskal:notes-dialog:${setting}`

  function stored(setting: Setting): boolean {
    try {
      return localStorage.getItem(storageKey(setting)) !== "false"
    } catch {
      return true
    }
  }

  let preview = $state(stored("preview"))
  let wrap = $state(stored("wrap"))

  function toggle(setting: Setting) {
    const on = setting === "preview" ? (preview = !preview) : (wrap = !wrap)
    try {
      localStorage.setItem(storageKey(setting), String(on))
    } catch {}
  }

  let inline: HTMLTextAreaElement | undefined = $state()
  let wide: HTMLTextAreaElement | undefined = $state()
  let dialog: HTMLDialogElement | undefined = $state()

  // The expand and close buttons open and close the dialog themselves
  // (commandfor). Opening takes the inspector's caret.
  function ontoggle(event: ToggleEvent) {
    if (event.newState !== "open" || !inline || !wide) return
    wide.focus()
    wide.setSelectionRange(inline.selectionStart, inline.selectionEnd)
  }

  // closedby="any" closes the dialog on a click outside it. Safari lacks
  // closedby: there the press and the release must both be outside, so a
  // text selection dragged out of the dialog does not close it.
  const lightDismiss = !("closedBy" in HTMLDialogElement.prototype)
  let pressedOutside = false

  function outside(event: PointerEvent): boolean {
    if (!dialog || event.target !== dialog) return false
    const box = dialog.getBoundingClientRect()
    return event.clientX < box.left || event.clientX > box.right || event.clientY < box.top || event.clientY > box.bottom
  }

  const id = $derived(`inspector-${form}-notes`)
</script>

<div class="field">
  <div class="field-head">
    <label for={id}>{t("Notes")}</label>
    <button
      type="button"
      id="{id}-expand"
      class="expand"
      commandfor="{id}-dialog"
      command="show-modal"
      aria-label={t("Edit notes in a larger window")}
      title={t("Edit notes in a larger window")}
    >
      <Maximize2 class="icon" />
    </button>
  </div>
  <textarea
    bind:this={inline}
    {id}
    class="input"
    rows="4"
    {placeholder}
    value={notes.value}
    oninput={notes.oninput}
    onfocus={notes.onfocus}
    onblur={notes.onblur}
  ></textarea>
</div>

<dialog
  bind:this={dialog}
  id="{id}-dialog"
  class="notes-dialog"
  closedby="any"
  data-preview={String(preview)}
  data-wrap={String(wrap)}
  aria-labelledby="{id}-dialog-title"
  {ontoggle}
  onpointerdown={(event) => (pressedOutside = lightDismiss && outside(event))}
  onpointerup={(event) => {
    if (pressedOutside && outside(event)) dialog?.close()
    pressedOutside = false
  }}
>
  <header>
    <h2 id="{id}-dialog-title">{t("Notes · %{title}", { title })}</h2>
    <button
      type="button"
      id="{id}-preview-toggle"
      class="toggle preview-toggle"
      aria-pressed={preview}
      onclick={() => toggle("preview")}
    >
      <Columns2 class="icon" />
      {t("Preview")}
    </button>
    <button type="button" id="{id}-wrap-toggle" class="toggle" aria-pressed={wrap} onclick={() => toggle("wrap")}>
      <WrapText class="icon" />
      {t("Wrap")}
    </button>
    <button
      type="button"
      class="close"
      commandfor="{id}-dialog"
      command="close"
      aria-label={t("Close")}
      title={t("Close")}
    >
      <Minimize2 class="icon" />
    </button>
  </header>
  <div class="body">
    <textarea
      bind:this={wide}
      id="{id}-wide"
      aria-label={t("Notes")}
      placeholder={t("Markdown is fine…")}
      spellcheck="false"
      value={notes.value}
      oninput={notes.oninput}
      onfocus={notes.onfocus}
      onblur={notes.onblur}
    ></textarea>
    <div class="preview" id="{id}-preview" aria-label={t("Preview")}>
      {#if html}
        <!-- Marskal.Notes.html/1: rendered and sanitised on the server. -->
        <div class="notes">{@html html}</div>
      {:else}
        <p class="empty">{t("The formatted notes show here.")}</p>
      {/if}
    </div>
  </div>
</dialog>

<style>
  .notes-dialog {
    width: calc(100vw - 2rem);
    max-width: none;
    height: calc(100dvh - 2rem);
    max-height: none;
    padding: 0;
    border: 1px solid var(--border);
    border-radius: 12px;
    background: var(--bg);
    color: var(--text);
  }

  .notes-dialog[open] {
    display: flex;
    flex-direction: column;
  }

  .notes-dialog::backdrop {
    background: var(--scrim);
  }

  header {
    display: flex;
    align-items: center;
    gap: 0.5rem;
    padding: 0.5rem 0.5rem 0.5rem 1.1rem;
    border-bottom: 1px solid var(--border);
  }

  h2 {
    flex: 1;
    min-width: 0;
    margin: 0;
    overflow: hidden;
    font-size: 1rem;
    text-overflow: ellipsis;
    white-space: nowrap;
  }

  .toggle {
    display: inline-flex;
    align-items: center;
    gap: 0.35rem;
    padding: 0.3rem 0.6rem;
    border-color: var(--border);
    background: transparent;
    color: var(--muted);
    font-size: 0.85rem;
  }

  .toggle[aria-pressed="true"] {
    border-color: var(--border-strong);
    background: var(--surface);
    color: var(--text);
  }

  .close {
    display: inline-flex;
    align-items: center;
    justify-content: center;
    width: 2.25rem;
    height: 2.25rem;
    padding: 0;
    border: 0;
    background: transparent;
    color: var(--muted);
  }

  .body {
    flex: 1;
    min-height: 0;
    display: grid;
    grid-template-columns: minmax(0, 1fr);
  }

  .body textarea {
    width: 100%;
    height: 100%;
    padding: 1rem 1.1rem;
    border: 0;
    background: var(--bg);
    color: var(--text);
    font-family: var(--font-mono);
    font-size: 0.9rem;
    line-height: 1.5;
    resize: none;
  }

  .notes-dialog[data-wrap="false"] .body textarea {
    white-space: pre;
    overflow-wrap: normal;
    overflow-x: auto;
  }

  .body textarea:focus-visible {
    outline: none;
  }

  .preview {
    display: none;
    overflow: auto;
    padding: 1rem 1.1rem;
    border-left: 1px solid var(--border);
    background: var(--surface);
    line-height: 1.5;
  }

  .notes-dialog[data-wrap="true"] .preview :global(pre) {
    white-space: pre-wrap;
  }

  .preview .empty {
    margin: 0;
  }

  @media (min-width: 48rem) {
    .notes-dialog[data-preview="true"] .body {
      grid-template-columns: minmax(0, 1fr) minmax(0, 1fr);
    }

    .notes-dialog[data-preview="true"] .preview {
      display: block;
    }
  }

  @media (max-width: 47.99rem) {
    .toggle.preview-toggle {
      display: none;
    }
  }

  /* MarskalWeb.FormattedNotes. */
  .notes :global {
    :is(p, ul, ol) {
      margin: 0 0 0.35rem;
    }

    :is(p, ul, ol):last-child {
      margin-bottom: 0;
    }

    :is(ul, ol) {
      padding-left: 1.25rem;
    }

    a {
      color: var(--accent);
    }

    table {
      display: block;
      max-width: 100%;
      overflow-x: auto;
      margin: 0 0 0.35rem;
      border-collapse: collapse;
      font-size: 0.9em;
    }

    table:last-child {
      margin-bottom: 0;
    }

    :is(th, td) {
      padding: 0.25rem 0.6rem;
      border: 1px solid var(--border);
      vertical-align: top;
    }

    th {
      background: color-mix(in srgb, var(--text) 7%, transparent);
      font-weight: 600;
      text-align: left;
    }

    tbody tr:nth-child(even) {
      background: color-mix(in srgb, var(--text) 3%, transparent);
    }

    th[align="center"] {
      text-align: center;
    }

    th[align="right"] {
      text-align: right;
    }

    :is(code, pre) {
      font-family: var(--font-mono);
      font-size: 0.9em;
    }

    pre {
      margin: 0 0 0.35rem;
      overflow-x: auto;
      line-height: 1.25;
    }

    pre:last-child {
      margin-bottom: 0;
    }
  }
</style>
