<script lang="ts">
  // The Agenda page (MarskalWeb.AgendaLive): what is due and what is
  // planned on a day (ADR 0006), in two columns. Today's Due has what is
  // overdue too, and its Planned earlier plans still to do. A task both due
  // and planned shows once, under Due; a row resolved here stays in the
  // column it was in, and a row once due stays under Due while the day
  // shows (MarskalWeb.AgendaLive). Another day is a new view, so kept
  // rows go.
  //
  // Props come from MarskalWeb.AgendaPageController and are live; writes go
  // under the day's path and answer with that day's rows.
  import { Link } from "@inertiajs/svelte"
  import { CalendarCheck } from "@lucide/svelte"
  import EmptyState from "../components/EmptyState.svelte"
  import type { Row } from "../components/tasks/rows"
  import TaskList from "../components/tasks/TaskList.svelte"
  import { taskWrites } from "../components/tasks/writes"
  import { paths } from "../lib/shell"
  import { t } from "../lib/text"

  type Day = {
    date: string
    today: string
    /** Days from today. */
    offset: number
    same_year: boolean
    long: string
    long_year: string
    previous: string
    next: string
  }
  type Props = { day: Day; tasks: (Row & { group: "due" | "planned" })[] }

  let { day, tasks }: Props = $props()

  const writes = $derived(taskWrites(`/next/agenda/${day.date}`))
  // The ids that were due on this day while it showed.
  let wasDue = new Set<string>()
  let wasDueDay = ""
  const isDue = $derived.by(() => {
    if (day.date !== wasDueDay) {
      wasDueDay = day.date
      wasDue = new Set()
    }
    for (const row of tasks) if (row.group === "due") wasDue.add(row.id)
    return new Set(wasDue)
  })
  const due = $derived(tasks.filter((row) => isDue.has(row.id)))
  const planned = $derived(tasks.filter((row) => !isDue.has(row.id)))
  const isToday = $derived(day.offset === 0)

  // Rows on screen, kept ones too: the columns stay while a resolved row does.
  // Another day starts at none.
  let dueCount = $state(0)
  let plannedCount = $state(0)
  let countedDay = $state("")
  $effect.pre(() => {
    if (day.date === countedDay) return
    countedDay = day.date
    dueCount = 0
    plannedCount = 0
  })
  const empty = $derived(tasks.length === 0 && dueCount + plannedCount === 0)

  const dayPath = (date: string) =>
    date === day.today ? paths.agenda() : `${paths.agenda()}?date=${encodeURIComponent(date)}`

  const heading = $derived(
    day.offset === 0 ? t("Today") : day.offset === 1 ? t("Tomorrow") : day.offset === -1 ? t("Yesterday") : day.long_year,
  )

  const emptyTitle = $derived.by(() => {
    if (day.offset === 0) return t("Nothing planned or due today")
    if (day.offset === 1) return t("Nothing planned or due tomorrow")
    if (day.offset === -1) return t("Nothing planned or due yesterday")
    return t("Nothing planned or due %{day}", { day: day.same_year ? day.long : day.long_year })
  })

  const emptyHint = $derived.by(() => {
    if (day.offset === 0) return t("Set a task or project as planned or due today to have it show up here.")
    if (day.offset === 1) return t("Set a task or project as planned or due tomorrow to have it show up here.")
    if (day.offset === -1) return t("Set a task or project as planned or due yesterday to have it show up here.")
    return t("Set a task or project as planned or due that day to have it show up here.")
  })
</script>

<h1>{heading}</h1>
<p class="lede">
  <Link id="agenda-prev" href={dayPath(day.previous)} preserveScroll>{t("Previous day")}</Link>
  ·
  {#if !isToday}
    <Link id="agenda-today" href={dayPath(day.today)} preserveScroll>{t("Today")}</Link>
    <span>·</span>
  {/if}
  <Link id="agenda-next" href={dayPath(day.next)} preserveScroll>{t("Next day")}</Link>
</p>

{#key day.date}
  {#if empty}
    <EmptyState id="agenda-empty" title={emptyTitle}>
      {#snippet icon()}<CalendarCheck class="icon" />{/snippet}
      {emptyHint}
    </EmptyState>
  {:else}
    <div class="agenda-columns">
      <section class="agenda-section" aria-labelledby="agenda-due-heading">
        <h2 id="agenda-due-heading">{isToday ? t("Due and overdue") : t("Due")}</h2>
        <TaskList id="agenda-due" tasks={due} mode="flat" {writes} place={{}} markInbox bind:count={dueCount}>
          {#snippet empty()}<p class="empty">{t("Nothing due.")}</p>{/snippet}
        </TaskList>
      </section>
      <section class="agenda-section" aria-labelledby="agenda-planned-heading">
        <h2 id="agenda-planned-heading">{t("Planned")}</h2>
        <TaskList id="agenda-tasks" tasks={planned} mode="flat" {writes} place={{}} markInbox bind:count={plannedCount}>
          {#snippet empty()}<p class="empty">{t("Nothing planned.")}</p>{/snippet}
        </TaskList>
      </section>
    </div>
  {/if}
{/key}
