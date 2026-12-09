<script lang="ts">
  // Defer, Planned, and Due for a task or project (ADR 0006, ADR 0032), as
  // MarskalWeb.DateFields.inputs/1: three typed date fields, Defer
  // indefinitely, and what a blank field goes by from the task or project
  // above. One calendar is open at a time.
  import { Hourglass } from "@lucide/svelte"
  import { t } from "../../lib/text"
  import { save } from "./api.svelte"
  import DayTime from "./DayTime.svelte"
  import type { DateKey, Dates } from "./types"

  let { kind, recordId, dates }: { kind: "task" | "project"; recordId: string; dates: Dates } = $props()

  const id = $derived(`inspector-${kind}-dates`)
  let calendar: DateKey | null = $state(null)

  // Shown at once; the answer, or a reload, puts what is saved back.
  let indefinite: boolean | null = $state(null)
  const deferredIndefinitely = $derived(indefinite ?? dates.deferred_indefinitely)

  async function setIndefinite(event: Event & { currentTarget: HTMLInputElement }) {
    const on = event.currentTarget.checked
    indefinite = on
    await save(`${kind}/${recordId}`, { deferred_indefinitely: on })
    indefinite = null
  }

  const ontoggle = (key: DateKey) => (open: boolean) => (calendar = open ? key : calendar === key ? null : calendar)
</script>

<div class="field dates" {id}>
  {#if !deferredIndefinitely}
    <DayTime
      {kind}
      {recordId}
      {id}
      key="defer"
      label={t("Defer until")}
      field={dates.defer}
      open={calendar === "defer"}
      ontoggle={ontoggle("defer")}
    />
  {/if}
  {#if dates.defer.inherited}
    <p class="hint inherited">{dates.defer.inherited}</p>
  {/if}
  <label class="indefinite">
    <input type="checkbox" id="{id}-indefinite" checked={deferredIndefinitely} onchange={setIndefinite} />
    <Hourglass class="icon date-icon" aria-hidden="true" />
    {t("Defer indefinitely")}
  </label>
  <DayTime
    {kind}
    {recordId}
    {id}
    key="planned"
    label={t("Planned")}
    field={dates.planned}
    open={calendar === "planned"}
    ontoggle={ontoggle("planned")}
  />
  {#if dates.planned.inherited}
    <p class="hint inherited">{dates.planned.inherited}</p>
  {/if}
  <DayTime
    {kind}
    {recordId}
    {id}
    key="due"
    label={t("Due")}
    field={dates.due}
    open={calendar === "due"}
    ontoggle={ontoggle("due")}
  />
  {#if dates.due.inherited}
    <p class="hint inherited">{dates.due.inherited}</p>
  {/if}
  <p class="hint">
    {t("Type a day such as “tom”, “fri”, “1w”, or “24/12 14:00”.")}
    {t("A day with no time starts at %{times}.", { times: dates.default_times })}
  </p>
</div>
