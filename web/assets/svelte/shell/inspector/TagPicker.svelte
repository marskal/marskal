<script lang="ts">
  // Tags on a task or project (ADR 0005). Typing searches the user's tags
  // (the server matches, as for Go to). Enter adds the first suggestion, or
  // creates one when nothing matches; Create uses the typed name under the
  // chosen parent. A task's tags from its project show dashed, and cannot
  // be removed here.
  import { t } from "../../lib/text"
  import { ask, save } from "./api.svelte"
  import TagPath from "./TagPath.svelte"
  import type { TagRef, Tags } from "./types"

  let { kind, recordId, tags }: { kind: "task" | "project"; recordId: string; tags: Tags } = $props()

  const id = $derived(`inspector-${kind}-tags`)

  let query = $state("")
  let results: TagRef[] = $state([])
  let parents: TagRef[] = $state([])
  let parent = $state("")
  let timer: ReturnType<typeof setTimeout> | undefined

  const shown = $derived(query.trim() !== "")
  const pathText = (tag: TagRef) => tag.path.join(" › ")

  async function search() {
    const answer = await ask<{ results: TagRef[]; parents: TagRef[] }>(
      `${kind}/${recordId}/tags/search`,
      { query },
      "tags",
    )
    if (!answer) return
    results = answer.results
    parents = answer.parents
  }

  function oninput(event: Event & { currentTarget: HTMLInputElement }) {
    query = event.currentTarget.value
    clearTimeout(timer)
    timer = setTimeout(search, 150)
  }

  function reset(ok: boolean) {
    if (!ok) return
    clearTimeout(timer)
    query = ""
    results = []
  }

  async function add(tag: TagRef) {
    reset((await save(`${kind}/${recordId}/tags/${tag.id}`)).ok)
  }

  async function remove(tag: TagRef) {
    await save(`${kind}/${recordId}/tags/${tag.id}`, {}, { method: "DELETE" })
  }

  async function pick(create: boolean) {
    if (query.trim() === "") return
    clearTimeout(timer)
    reset((await save(`${kind}/${recordId}/tags/pick`, { query, parent_id: parent, create })).ok)
  }

  // Enter reads the typed name and the parent menu now, rather than
  // waiting for the search, and does not submit the form.
  function onkeydown(event: KeyboardEvent) {
    if (event.key !== "Enter" || event.isComposing || event.keyCode === 229) return
    event.preventDefault()
    pick(false)
  }
</script>

<div class="field" {id}>
  <label for="{id}-query">{t("Tags")}</label>
  {#if tags.direct.length || tags.inherited.length}
    <ul class="picked">
      {#each tags.direct as tag (tag.id)}
        <li data-tag-id={tag.id}>
          <TagPath path={tag.path} />
          <button type="button" onclick={() => remove(tag)} aria-label={t("Remove %{tag}", { tag: pathText(tag) })}>
            ×
          </button>
        </li>
      {/each}
      {#each tags.inherited as tag (tag.id)}
        <li class="is-inherited" data-tag-id={tag.id} title={t("From the project")}>
          <TagPath path={tag.path} />
        </li>
      {/each}
    </ul>
  {/if}
  <div id="{id}-picker">
    <input
      id="{id}-query"
      class="input"
      type="text"
      value={query}
      placeholder={t("Add a tag…")}
      autocomplete="off"
      {oninput}
      {onkeydown}
    />
    {#if shown}
      <ul class="suggestions">
        {#each results as tag (tag.id)}
          <li>
            <button type="button" class="suggestion" onclick={() => add(tag)}>
              <TagPath path={tag.path} />
            </button>
          </li>
        {/each}
        <li class="create">
          <select id="{id}-parent" class="input" aria-label={t("Create inside")} bind:value={parent}>
            <option value="">{t("Top level")}</option>
            {#each parents as tag (tag.id)}
              <option value={tag.id}>{pathText(tag)}</option>
            {/each}
          </select>
          <button type="button" onclick={() => pick(true)}>
            {t("Create “%{name}”", { name: query.trim() })}
          </button>
        </li>
      </ul>
    {/if}
  </div>
</div>
