<script lang="ts">
  // A project in the inspector (MarskalWeb.InspectorPanel's project_form):
  // its title, URL, notes, folder, tags, state, flag, and dates, then its
  // repeat, its review, and when it was made.
  import { Link } from "@inertiajs/svelte"
  import { isMoved, paths } from "../../lib/shell"
  import { t } from "../../lib/text"
  import { answered, save } from "./api.svelte"
  import DateFields from "./DateFields.svelte"
  import { SavedText } from "./field.svelte"
  import Meta from "./Meta.svelte"
  import NotesField from "./NotesField.svelte"
  import RepeatPanel from "./RepeatPanel.svelte"
  import ReviewPanel from "./ReviewPanel.svelte"
  import TagPicker from "./TagPicker.svelte"
  import type { ProjectInspector, State } from "./types"
  import UrlLink from "./UrlLink.svelte"

  let { project }: { project: ProjectInspector } = $props()

  // The inspector makes a new form for each record, so the id stays.
  // svelte-ignore state_referenced_locally
  const path = `project/${project.id}`

  const saveText = (field: "title" | "url" | "notes") => async (value: string) => {
    const saved = answered<ProjectInspector>(await save(path, { [field]: value }))
    return saved ? (saved[field] ?? "") : null
  }

  const title = new SavedText(
    () => project.title,
    saveText("title"),
  )
  const url = new SavedText(
    () => project.url ?? "",
    saveText("url"),
  )
  const notes = new SavedText(
    () => project.notes,
    saveText("notes"),
  )

  // A select or checkbox shows the user's choice at once; the answer, or a
  // reload, puts what is saved back.
  let folder: string | null = $state(null)
  let state: State | null = $state(null)
  let flagged: boolean | null = $state(null)

  async function setFolder(event: Event & { currentTarget: HTMLSelectElement }) {
    folder = event.currentTarget.value
    await save(path, { project_folder_id: folder })
    folder = null
  }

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
    const message = project.series_open
      ? t("Delete this project and every task in it, and end its repeat? To skip only this one, use Dropped.")
      : t("Delete this project and every task in it? To finish it or give it up, use Done or Dropped.")
    if (confirm(message)) save(path, {}, { method: "DELETE" })
  }
</script>

<form
  id="inspector-project"
  class="form"
  onsubmit={(event) => {
    event.preventDefault()
    title.flush()
    url.flush()
  }}
>
  <div class="field">
    <label for="inspector-project-title">{t("Title")}</label>
    <input
      id="inspector-project-title"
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
    <label for="inspector-project-url">{t("URL")}</label>
    <input
      id="inspector-project-url"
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
    <UrlLink url={project.url} safe={project.url_safe} text />
  </div>
  <NotesField
    form="project"
    title={project.title}
    {notes}
    html={project.notes_html}
    placeholder={t("What does done look like? Markdown is fine.")}
  />
  <div class="field">
    <label for="inspector-project-folder">{t("Folder")}</label>
    <select id="inspector-project-folder" class="input" value={folder ?? project.folder_id ?? ""} onchange={setFolder}>
      <option value="">{t("Unfiled")}</option>
      {#each project.folders as option (option.id)}
        <option value={option.id}>{option.name}</option>
      {/each}
    </select>
  </div>
  <TagPicker kind="project" recordId={project.id} tags={project.tags} />
  <div class="field">
    <label for="inspector-project-state">{t("State")}</label>
    <select id="inspector-project-state" class="input" value={state ?? project.state} onchange={setState}>
      <option value="to_do">{t("To-Do")}</option>
      <option value="done">{t("Done")}</option>
      <option value="dropped">{t("Dropped")}</option>
    </select>
  </div>
  <label class="toggle">
    <input type="checkbox" id="inspector-project-flagged" checked={flagged ?? project.flagged} onchange={setFlagged} />
    {t("Flagged")}
  </label>
  <DateFields kind="project" recordId={project.id} dates={project.dates} />
  <div class="actions">
    <button type="button" id="inspector-project-delete" class="danger" onclick={remove}>{t("Delete")}</button>
    {#if isMoved("project")}
      <Link href={paths.project(project.id)} class="open">{t("Open project")}</Link>
    {:else}
      <a href={paths.project(project.id)} class="open">{t("Open project")}</a>
    {/if}
  </div>
</form>
<RepeatPanel repeat={project.repeat} kind="project" id={project.id} />
<ReviewPanel projectId={project.id} review={project.review} />
<Meta meta={project.meta} />
