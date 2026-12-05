<script lang="ts">
  // A tag in the inspector (MarskalWeb.InspectorPanel's tag_form): its
  // name, the tag it is inside, and Active, On hold, or Dropped (ADR 0005).
  // It cannot go inside itself or a tag inside it.
  import { Link } from "@inertiajs/svelte"
  import { isMoved, paths } from "../../lib/shell"
  import { t } from "../../lib/text"
  import { answered, save } from "./api.svelte"
  import { SavedText } from "./field.svelte"
  import Meta from "./Meta.svelte"
  import type { TagInspector } from "./types"

  let { tag }: { tag: TagInspector } = $props()

  // The inspector makes a new form for each record, so the id stays.
  // svelte-ignore state_referenced_locally
  const path = `tag/${tag.id}`

  const saveText = (field: "name") => async (value: string) =>
    answered<TagInspector>(await save(path, { [field]: value }))?.[field] ?? null

  const name = new SavedText(
    () => tag.name,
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

  function remove() {
    if (confirm(t("Delete this tag and the tags inside it? Tasks keep everything else.")))
      save(path, {}, { method: "DELETE" })
  }
</script>

<form
  id="inspector-tag"
  class="form"
  onsubmit={(event) => {
    event.preventDefault()
    name.flush()
  }}
>
  <div class="field">
    <label for="inspector-tag-name">{t("Name")}</label>
    <input
      id="inspector-tag-name"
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
    <label for="inspector-tag-parent">{t("Inside")}</label>
    <select id="inspector-tag-parent" class="input" value={parent ?? tag.parent_id ?? ""} onchange={setParent}>
      <option value="">{t("Top level")}</option>
      {#each tag.parents as option (option.id)}
        <option value={option.id}>{option.path.join(" › ")}</option>
      {/each}
    </select>
  </div>
  <div class="field">
    <label for="inspector-tag-state">{t("State")}</label>
    <select id="inspector-tag-state" class="input" value={state ?? tag.state} onchange={setState}>
      <option value="active">{t("Active")}</option>
      <option value="on_hold">{t("On hold")}</option>
      <option value="dropped">{t("Dropped")}</option>
    </select>
    <p class="hint">{t("On hold makes its tasks unavailable. Dropped hides it and the tags inside.")}</p>
  </div>
  <div class="actions">
    <button type="button" id="inspector-tag-delete" class="danger" onclick={remove}>{t("Delete")}</button>
    {#if isMoved("tag")}
      <Link href={paths.tag(tag.id)} class="open">{t("Open tag")}</Link>
    {:else}
      <a href={paths.tag(tag.id)} class="open">{t("Open tag")}</a>
    {/if}
  </div>
</form>
<Meta meta={tag.meta} />
