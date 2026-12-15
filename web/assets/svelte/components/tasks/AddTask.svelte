<script lang="ts">
  // The add field below a task list, closed to one "+ Add a task" row
  // until it is used (components/AddRow.svelte). Enter adds the task and
  // the field takes the next one. `autofocus` keeps it open and focuses it
  // as the page opens, for the inbox.
  //
  // Beside the inspector, a title being typed is a draft the inspector
  // shows (lib/draft.svelte.ts), with the same title. Leaving a title that
  // has text saves it, and the inspector edits the saved task; moving to
  // the inspector's copy of the title is not leaving, and neither is
  // leaving the window. Leaving an empty title, or Escape, ends the draft.
  // Where the inspector would be a sheet over the list, there is no draft:
  // the field only saves on Enter.
  import { Square } from "@lucide/svelte"
  import { drafting, endDraft, startDraft, type Draft, type DraftPlace } from "../../lib/draft.svelte"
  import { inspect } from "../../lib/shell"
  import { t } from "../../lib/text"
  import { uuidv7 } from "../../lib/uuidv7"
  import AddRow from "../AddRow.svelte"
  import type { Row } from "./rows"
  import type { TaskWrites } from "./writes"

  type Props = {
    id: string
    label: string
    writes: TaskWrites
    place: DraftPlace
    /** What a new row shows until the server's takes its place. */
    rowBase?: Partial<Row>
    /** Focus the field as the page opens. */
    autofocus?: boolean
    /** Called once the server has the task. */
    onadded?: (id: string) => void
    /** The project's section a new task goes last in (null: the backlog, ADR 0041). */
    section?: string | null
  }

  let { id, label, writes, place, rowBase = {}, autofocus = false, onadded, section }: Props = $props()

  const inputId = $derived(`${id}-title`)
  const narrow = window.matchMedia("(max-width: 64rem)")

  let input: HTMLInputElement | undefined = $state()
  let text = $state("")
  let draft = $state<Draft | null>(null)
  let error = $state("")

  const value = $derived(draft ? draft.title : text)

  // Another draft (a new row in the outline) replaces this one.
  $effect(() => {
    if (draft && !draft.saving && drafting.draft?.id !== draft.id) {
      text = draft.title
      draft = null
    }
  })

  function oninput(event: Event & { currentTarget: HTMLInputElement }) {
    const typed = event.currentTarget.value
    error = ""
    if (draft) {
      draft.title = typed
      return
    }
    text = typed
    // A draft opens once there is text, so a field focused on load does
    // not open the inspector.
    if (!narrow.matches && typed.trim() !== "") {
      draft = startDraft({
        id: uuidv7(),
        title: typed,
        place,
        fieldId: inputId,
        submit: () => add(),
        commit: () => commit(),
        cancel: () => cancel(),
      })
    }
  }

  // The field is cleared here; a refused add gives the title back.
  async function save(taskId: string, title: string) {
    const to = section === undefined ? null : { parent_id: null, section_id: section }
    const result = await writes.create(taskId, title, to, rowBase)
    if (!result.ok) {
      text = title
      error = Object.values(result.errors)[0] ?? t("Could not add the task.")
      input?.focus()
    } else onadded?.(taskId)
    return result.ok
  }

  function add() {
    const title = value.trim()
    if (title === "") return
    const taskId = draft?.id ?? uuidv7()
    endDraft(draft)
    draft = null
    text = ""
    input?.focus({ preventScroll: true })
    save(taskId, title)
  }

  async function commit() {
    const current = draft
    if (!current) return
    const title = current.title.trim()
    if (title === "") return cancel()
    current.saving = true
    draft = null
    text = ""
    if (await save(current.id, title)) inspect("task", current.id, { replace: true })
    else endDraft(current)
  }

  function cancel() {
    endDraft(draft)
    draft = null
    text = ""
  }

  function onkeydown(event: KeyboardEvent) {
    // Escape also goes back to the list (shell/KeysHelp.svelte).
    if (event.key === "Escape") cancel()
  }

  function onfocusout() {
    setTimeout(() => {
      if (!draft || narrow.matches) return
      const active = document.activeElement
      if (active instanceof Element && (active.closest(`#${CSS.escape(id)}`) || active.id === "inspector-task-title")) return
      // Leaving the window is not leaving the field.
      if (active === null || active === document.body) {
        if (!document.hasFocus()) return
      }
      if (draft.title.trim() === "") cancel()
      else commit()
    }, 0)
  }
</script>

<AddRow {id} {label} keep={value.trim() !== "" || draft !== null} pinned={autofocus} newTask>
<form
  {id}
  class="add-form"
  data-new-task="task"
  onsubmit={(event) => {
    event.preventDefault()
    add()
  }}
  {onfocusout}
>
  <label for={inputId} class="sr-only">{label}</label>
  <Square class="icon add-form__icon" aria-hidden="true" />
  <!-- svelte-ignore a11y_autofocus (the inbox's field: the page is for typing in) -->
  <input
    bind:this={input}
    type="text"
    name="title"
    id={inputId}
    {value}
    placeholder={label}
    autocomplete="off"
    enterkeyhint="done"
    required
    {autofocus}
    {oninput}
    {onkeydown}
  />
  <button type="submit">{t("Add")}</button>
  {#if error}<p class="field-error">{error}</p>{/if}
</form>
</AddRow>
