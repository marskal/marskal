<script lang="ts">
  // The Open and Flagged pages (MarskalWeb.OpenTasksLive): the open stream,
  // work out of the inbox still to do, with subtasks under their parents
  // (ADR 0009, 0010); or its flagged tasks with the inbox's, flat, marking
  // those still in the inbox, as a parent task does not flag its subtasks
  // (ADR 0025). Both show 50 rows, and Show more the next ones.
  //
  // Props come from MarskalWeb.OpenPageController and are live; writes go
  // under the page's own path and answer with its fresh props.
  import { CircleCheckBig, Flag } from "@lucide/svelte"
  import EmptyState from "../components/EmptyState.svelte"
  import type { Row } from "../components/tasks/rows"
  import TaskList from "../components/tasks/TaskList.svelte"
  import { taskWrites } from "../components/tasks/writes"
  import { t } from "../lib/text"

  type Props = { current: { nav: "open" | "flagged" }; tasks: Row[] }

  let { current, tasks }: Props = $props()

  const flagged = $derived(current.nav === "flagged")
  const writes = $derived(taskWrites(flagged ? "/next/flagged" : "/next/open"))
</script>

<h1>{flagged ? t("Flagged") : t("Open tasks")}</h1>
<p class="lede">
  {flagged ? t("Open tasks flagged by themselves or by their project.") : t("Work out of the inbox, still to do.")}
</p>

{#key current.nav}
  <TaskList
    id={flagged ? "flagged-tasks" : "open-tasks"}
    {tasks}
    mode={flagged ? "flat" : "nested"}
    {writes}
    place={{}}
    markInbox={flagged}
    pageSize={50}
  >
    {#snippet empty()}
      {#if flagged}
        <EmptyState id="flagged-empty" title={t("Nothing flagged")}>
          {#snippet icon()}<Flag class="icon" />{/snippet}
          {t("Flag a task or project to keep it here.")}
        </EmptyState>
      {:else}
        <EmptyState id="open-empty" title={t("Nothing to do")}>
          {#snippet icon()}<CircleCheckBig class="icon" />{/snippet}
          {t("Tasks you move out of the inbox show up here until they are done.")}
        </EmptyState>
      {/if}
    {/snippet}
  </TaskList>
{/key}
