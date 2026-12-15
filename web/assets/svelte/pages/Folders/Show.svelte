<script lang="ts">
  // The folder page: the folders above, the
  // heading, Drop or Activate, the folder's subfolders and projects as one
  // outline by rank (ADR 0009), and the fields for a new folder and a new
  // project in it.
  //
  // Props come from MarskalWeb.FolderPageController.show/2, and are live.
  // Writes answer with them and the sidebar's.
  import { page } from "@inertiajs/svelte"
  import { Circle, Folder, Info } from "@lucide/svelte"
  import AddForm from "../../components/AddForm.svelte"
  import PageOutline from "../../components/PageOutline.svelte"
  import { write } from "../../lib/live"
  import { inspect } from "../../lib/shell"
  import { t } from "../../lib/text"
  import { toast } from "../../lib/toast.svelte"
  import type { Current, SharedProps } from "../../lib/types"
  import type { Row } from "../../shell/sidebar/types"

  type Props = {
    current: Current
    folder: { id: string; name: string; state: "active" | "dropped"; parent_path: string[] } | null
    rows: Row[]
  }

  let { current, folder, rows }: Props = $props()

  const shared = $derived(page.props as unknown as SharedProps)
  const base = $derived(folder ? `/folders/${folder.id}` : "")
  const inspected = $derived(shared.inspector?.type === "folder" && shared.inspector.id === folder?.id)

  // A folder deleted elsewhere leaves the page.
  $effect(() => {
    if (folder === null) window.location.assign(window.location.pathname)
  })

  async function setState(state: "active" | "dropped") {
    const result = await write(`${base}/state`, { state })
    if (!result.ok) toast("error", result.errors.message ?? t("Could not update folder."))
  }

  const addFolder = (name: string) => write(`${base}/folders`, { name })
  const addProject = (title: string) => write(`${base}/projects`, { title })
</script>

{#if folder}
  {#if folder.parent_path.length > 0}<p class="lede">{folder.parent_path.join(" / ")}</p>{/if}

  <div class="page-heading">
    <div class="page-heading__main">
      <h1>{folder.name}</h1>
    </div>
    {#if !inspected}
      <button type="button" class="page-heading__details" onclick={() => inspect("folder", folder.id)}>
        <Info class="icon" />
        {t("Details")}
      </button>
    {/if}
  </div>
  <p class="actions">
    {#if folder.state === "active"}
      <button type="button" onclick={() => setState("dropped")}>{t("Drop")}</button>
    {:else}
      <button type="button" onclick={() => setState("active")}>{t("Activate")}</button>
    {/if}
  </p>

  {#key folder.id}
    <h2>{t("Folders and projects")}</h2>
    <PageOutline
      id="folder-outline"
      listId="folder-contents"
      {rows}
      rootId={folder.id}
      label={t("Folders and projects")}
      {current}
    />
    {#if rows.length === 0}<p class="empty">{t("Nothing in this folder yet.")}</p>{/if}

    <AddForm id="new-folder" name="name" label={t("New folder")} failed={t("Could not add folder.")} icon={Folder} onadd={addFolder} />
    <AddForm
      id="new-project"
      name="title"
      label={t("New project")}
      failed={t("Could not add project.")}
      icon={Circle}
      onadd={addProject}
    />
  {/key}
{/if}
