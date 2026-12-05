<script lang="ts">
  // A sidebar heading, with a button that opens a field for a new folder or
  // tag (MarskalWeb.NewFolderForm, MarskalWeb.NewTagForm). Saved, the new
  // record's page opens.
  import { router } from "@inertiajs/svelte"
  import { FolderPlus, Plus } from "@lucide/svelte"
  import { tick } from "svelte"
  import { write } from "../../lib/live"
  import { isMoved, paths } from "../../lib/shell"
  import { t } from "../../lib/text"
  import { toast } from "../../lib/toast.svelte"

  let { kind, id }: { kind: "folder" | "tag"; id: string } = $props()

  let open = $state(false)
  let name = $state("")
  let saving = $state(false)
  let button: HTMLButtonElement | undefined = $state()
  let input: HTMLInputElement | undefined = $state()

  const heading = $derived(kind === "folder" ? t("Projects") : t("Tags"))
  const label = $derived(kind === "folder" ? t("New folder") : t("New tag"))

  async function setOpen(value: boolean) {
    open = value
    name = ""
    await tick()
    if (value) input?.focus()
  }

  async function submit(event: SubmitEvent) {
    event.preventDefault()
    if (saving) return
    saving = true
    const url = kind === "folder" ? "/next/shell/nav/folders" : "/next/shell/nav/tags"
    const result = await write(url, { name }, { reload: true })
    saving = false
    if (!result.ok) {
      const fallback = kind === "folder" ? t("Could not add folder.") : t("Could not add tag.")
      toast("error", Object.values(result.errors)[0] ?? fallback)
      return
    }
    const created = result.data.created as { id: string }
    open = false
    name = ""
    const to = kind === "folder" ? paths.folder(created.id) : paths.tag(created.id)
    if (isMoved(kind)) router.visit(to)
    else window.location.assign(to)
  }

  function onkeydown(event: KeyboardEvent) {
    if (event.key !== "Escape") return
    // The shell's Escape (the drawer, the inspector) waits for the next one.
    event.preventDefault()
    setOpen(false)
    button?.focus()
  }
</script>

<div id="{id}-section" class="sidebar-section">
  <div class="sidebar-section__head">
    <h2 class="sidebar-heading">{heading}</h2>
    <button
      bind:this={button}
      type="button"
      class="sidebar-add"
      aria-expanded={open}
      aria-label={label}
      title={label}
      onclick={() => setOpen(!open)}
    >
      {#if kind === "folder"}<FolderPlus class="icon" />{:else}<Plus class="icon" />{/if}
    </button>
  </div>
  {#if open}
    <form {id} class="add-form" onsubmit={submit}>
      <label for="{id}-name" class="sr-only">{label}</label>
      <Plus class="icon add-form__icon" aria-hidden="true" />
      <input
        bind:this={input}
        bind:value={name}
        type="text"
        name="name"
        id="{id}-name"
        placeholder={label}
        autocomplete="off"
        enterkeyhint="done"
        {onkeydown}
        required
      />
      <button type="submit">{t("Add")}</button>
    </form>
  {/if}
</div>
