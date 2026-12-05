<script lang="ts">
  // A task in the inspector (MarskalWeb.InspectorPanel's task_form): its
  // title, URL, notes, location, tags, state, flag, and dates, then its
  // repeat and when it was made. Text saves as it is typed; a select, a
  // checkbox, or a pick saves at once.
  import { t } from "../../lib/text"
  import { answered, save } from "./api.svelte"
  import DateFields from "./DateFields.svelte"
  import { SavedText } from "./field.svelte"
  import LocationPicker from "./LocationPicker.svelte"
  import Meta from "./Meta.svelte"
  import NotesField from "./NotesField.svelte"
  import RepeatPanel from "./RepeatPanel.svelte"
  import TagPicker from "./TagPicker.svelte"
  import type { State, TaskInspector } from "./types"
  import UrlLink from "./UrlLink.svelte"

  let { task }: { task: TaskInspector } = $props()

  // The inspector makes a new form for each record, so the id stays.
  // svelte-ignore state_referenced_locally
  const path = `task/${task.id}`

  const saveText = (field: "title" | "url" | "notes") => async (value: string) => {
    const saved = answered<TaskInspector>(await save(path, { [field]: value }))
    return saved ? (saved[field] ?? "") : null
  }

  const title = new SavedText(
    () => task.title,
    saveText("title"),
  )
  const url = new SavedText(
    () => task.url ?? "",
    saveText("url"),
  )
  const notes = new SavedText(
    () => task.notes,
    saveText("notes"),
  )

  // A select or checkbox shows the user's choice at once; the answer, or a
  // reload, puts what is saved back.
  let state: State | null = $state(null)
  let flagged: boolean | null = $state(null)

  async function setState(event: Event & { currentTarget: HTMLSelectElement }) {
    state = event.currentTarget.value as State
    await save(path, { state })
    state = null
  }

  async function setFlagged(event: Event & { currentTarget: HTMLInputElement }) {
    flagged = event.currentTarget.checked
    await save(path, { flagged })
    flagged = null
  }

  function remove() {
    // Deleting the open occurrence of a series ends the series (ADR 0007).
    const message = task.series_open
      ? t("Delete this task and end its repeat? To skip only this one, use Dropped.")
      : t("Delete this task? To finish it or give it up, use Done or Dropped.")
    if (confirm(message)) save(path, {}, { method: "DELETE" })
  }
</script>

<form
  id="inspector-task"
  class="form"
  onsubmit={(event) => {
    event.preventDefault()
    title.flush()
    url.flush()
  }}
>
  <div class="field">
    <label for="inspector-task-title">{t("Title")}</label>
    <input
      id="inspector-task-title"
      class="input"
      type="text"
      value={title.value}
      required
      autocomplete="off"
      oninput={title.oninput}
      onfocus={title.onfocus}
      onblur={title.onblur}
    />
  </div>
  <div class="field">
    <label for="inspector-task-url">{t("URL")}</label>
    <input
      id="inspector-task-url"
      class="input"
      type="text"
      inputmode="url"
      value={url.value}
      placeholder={t("https://… or file://…")}
      autocomplete="off"
      spellcheck="false"
      oninput={url.oninput}
      onfocus={url.onfocus}
      onblur={url.onblur}
    />
    <UrlLink url={task.url} safe={task.url_safe} text />
  </div>
  <NotesField form="task" title={task.title} {notes} html={task.notes_html} placeholder={t("Markdown is fine…")} />
  <LocationPicker {task} />
  <TagPicker kind="task" recordId={task.id} tags={task.tags} />
  <div class="field">
    <label for="inspector-task-state">{t("State")}</label>
    <select id="inspector-task-state" class="input" value={state ?? task.state} onchange={setState}>
      <option value="to_do">{t("To-Do")}</option>
      <option value="done">{t("Done")}</option>
      <option value="dropped">{t("Dropped")}</option>
    </select>
    {#if task.resolved_above}
      <p class="hint" id="inspector-task-resolved-above">
        {t("Resolved along with the task or project above. Reopen that to bring this back.")}
      </p>
    {/if}
  </div>
  <div class="field">
    <label class="toggle">
      <input type="checkbox" id="inspector-task-flagged" checked={flagged ?? task.flagged} onchange={setFlagged} />
      {t("Flagged")}
    </label>
    {#if !(flagged ?? task.flagged) && task.flagged_by_project}
      <p class="hint" id="inspector-task-flagged-by-project">{t("Flagged by its project.")}</p>
    {/if}
  </div>
  <DateFields kind="task" recordId={task.id} dates={task.dates} />
  <div class="actions">
    <button type="button" id="inspector-task-delete" class="danger" onclick={remove}>{t("Delete")}</button>
  </div>
</form>
<RepeatPanel repeat={task.repeat} kind="task" id={task.id} />
<Meta meta={task.meta} />
