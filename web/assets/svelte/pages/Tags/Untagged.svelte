<script lang="ts">
  // The Untagged view (MarskalWeb.UntaggedLive): to-do tasks with no tags
  // of their own or from their project, newest first. Tasks are checked
  // off, dropped, and flagged here; there is no add field.
  //
  // Props come from MarskalWeb.UntaggedPageController.show/2, and are live.
  import { Tags } from "@lucide/svelte"
  import EmptyState from "../../components/EmptyState.svelte"
  import type { Row } from "../../components/tasks/rows"
  import TaskList from "../../components/tasks/TaskList.svelte"
  import { taskWrites } from "../../components/tasks/writes"
  import { t } from "../../lib/text"

  let { tasks }: { tasks: Row[] } = $props()

  const writes = taskWrites("/next/tags/untagged")
</script>

<h1>{t("Untagged")}</h1>
<p class="lede">{t("To-do tasks with no tags of their own or from their project.")}</p>

<TaskList id="untagged-tasks" {tasks} mode="flat" {writes} place={{ inbox: false }} markInbox>
  {#snippet empty()}
    <EmptyState id="untagged-empty" title={t("Every task has a tag")}>
      {#snippet icon()}<Tags class="icon" />{/snippet}
    </EmptyState>
  {/snippet}
</TaskList>
