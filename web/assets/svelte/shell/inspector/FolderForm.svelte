<script lang="ts">
  // A project folder in the inspector (MarskalWeb.InspectorPanel's
  // folder_form): its name, the folder it is in, and Active or Dropped
  // (ADR 0009). It cannot go inside itself or a folder inside it.
  import { t } from "../../lib/text"
  import { answered, save } from "./api.svelte"
  import { SavedText } from "./field.svelte"
  import Meta from "./Meta.svelte"
  import type { FolderInspector } from "./types"

  let { folder }: { folder: FolderInspector } = $props()

  // The inspector makes a new form for each record, so the id stays.
  // svelte-ignore state_referenced_locally
  const path = `folder/${folder.id}`

  const saveText = (field: "name") => async (value: string) =>
    answered<FolderInspector>(await save(path, { [field]: value }))?.[field] ?? null

  const name = new SavedText(
    () => folder.name,
    saveText("name"),
  )

  let parent: string | null = $state(null)
  let state: string | null = $state(null)

  async function setParent(event: Event & { currentTarget: HTMLSelectElement }) {
    parent = event.currentTarget.value
    await save(path, { parent_id: parent })
    parent = null
  }

  async function setState(event: Event & { currentTarget: HTMLSelectElement }) {
    state = event.currentTarget.value
    await save(path, { state })
    state = null
  }
</script>

<form
  id="inspector-folder"
  class="form"
  onsubmit={(event) => {
    event.preventDefault()
    name.flush()
  }}
>
  <div class="field">
    <label for="inspector-folder-name">{t("Name")}</label>
    <input
      id="inspector-folder-name"
      class="input"
      type="text"
      value={name.value}
      required
      autocomplete="off"
      oninput={name.oninput}
      onfocus={name.onfocus}
      onblur={name.onblur}
    />
  </div>
  <div class="field">
    <label for="inspector-folder-parent">{t("Inside")}</label>
    <select id="inspector-folder-parent" class="input" value={parent ?? folder.parent_id ?? ""} onchange={setParent}>
      <option value="">{t("Top level")}</option>
      {#each folder.parents as option (option.id)}
        <option value={option.id}>{option.name}</option>
      {/each}
    </select>
  </div>
  <div class="field">
    <label for="inspector-folder-state">{t("State")}</label>
    <select id="inspector-folder-state" class="input" value={state ?? folder.state} onchange={setState}>
      <option value="active">{t("Active")}</option>
      <option value="dropped">{t("Dropped")}</option>
    </select>
  </div>
</form>
<Meta meta={folder.meta} />
