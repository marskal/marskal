<script lang="ts">
  // The Inbox page (MarskalWeb.InboxLive): new captures as an outline
  // (ADR 0010, 0017), and the add field below it. What is typed there goes
  // last; captures from elsewhere still go to the top. The shell leaves out
  // its quick capture here, since the field is on the page.
  //
  // Props come from MarskalWeb.InboxPageController and are live; writes go
  // under /next/inbox and answer with the fresh rows.
  import { Inbox } from "@lucide/svelte"
  import EmptyState from "../components/EmptyState.svelte"
  import AddTask from "../components/tasks/AddTask.svelte"
  import type { Row } from "../components/tasks/rows"
  import TaskList from "../components/tasks/TaskList.svelte"
  import { taskWrites } from "../components/tasks/writes"
  import { t } from "../lib/text"
  import { toast } from "../lib/toast.svelte"

  type Props = { tasks: Row[] }

  let { tasks }: Props = $props()

  const writes = taskWrites("/next/inbox")
  const place = { project_id: null, inbox: true }
</script>

<h1>{t("Inbox")}</h1>
<p class="lede">
  {t("New captures. Move one to a project, or to no project, to put it on the open list.")}
</p>

<TaskList id="inbox-tasks" {tasks} mode="outline" {writes} {place}>
  {#snippet empty()}
    <EmptyState id="inbox-empty" title={t("The inbox is empty")}>
      {#snippet icon()}<Inbox class="icon" />{/snippet}
      {t("Whatever you capture waits here until you move it to a project.")}
    </EmptyState>
  {/snippet}
</TaskList>

<!-- Below the list: what is typed here goes last. -->
<AddTask
  id="new-task"
  label={t("Add to inbox")}
  {writes}
  {place}
  rowBase={{ inbox: true }}
  autofocus
  onadded={() => toast("info", t("Added."))}
/>
