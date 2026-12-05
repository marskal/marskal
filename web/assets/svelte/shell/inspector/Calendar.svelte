<script lang="ts">
  // A month to pick a day from, its weeks starting on the user's first day
  // (MarskalWeb.DateFields' month). The server lays out the month
  // (InspectorProps.calendar/4); this moves through it.
  //
  // The grid takes focus when it opens. Arrow keys move a day or a week,
  // Page Up and Down a month, and Esc closes it without also closing the
  // inspector. A move past the month asks for the next one and lands on
  // the same day there. Closed by a pick or Esc, it hands focus back to its
  // button; a click elsewhere leaves it there.
  import { ChevronLeft, ChevronRight } from "@lucide/svelte"
  import { tick } from "svelte"
  import { t } from "../../lib/text"
  import type { CalendarMonth } from "./types"

  type Props = {
    id: string
    label: string
    month: CalendarMonth
    selected: string | null
    /** Shows another month: `month` is a day in it, `wanted` the day to focus. */
    onmonth: (month: string, wanted?: string) => void
    onpick: (date: string) => void
    onclose: (refocus: boolean) => void
    /** The day to focus once a month shows, after a move past the last one. */
    wanted?: string | undefined
  }

  let { id, label, month, selected, onmonth, onpick, onclose, wanted }: Props = $props()

  let grid: HTMLElement | undefined = $state()

  const focusable = $derived(selected ?? month.today)

  // Each month that shows puts focus on a day: the wanted one, the
  // selected one or today, else its first.
  $effect(() => {
    void month
    tick().then(() => focusDay(wanted))
  })

  function focusDay(date?: string) {
    if (!grid) return
    const target =
      (date && grid.querySelector<HTMLButtonElement>(`button[data-date="${date}"]`)) ||
      grid.querySelector<HTMLButtonElement>("button[tabindex='0']:not(.calendar__day--outside)") ||
      grid.querySelector<HTMLButtonElement>("button[data-date]:not(.calendar__day--outside)")
    if (target) focus(target)
  }

  function focus(target: HTMLButtonElement) {
    for (const button of grid!.querySelectorAll<HTMLButtonElement>("button[data-date]")) button.tabIndex = -1
    target.tabIndex = 0
    target.focus()
  }

  function move(date: string) {
    const target = grid?.querySelector<HTMLButtonElement>(`button[data-date="${date}"]:not(.calendar__day--outside)`)
    if (target) focus(target)
    else onmonth(date, date)
  }

  function onkeydown(event: KeyboardEvent) {
    if (event.key === "Escape") {
      event.preventDefault()
      event.stopPropagation()
      onclose(true)
      return
    }
    const button = (event.target as Element).closest<HTMLButtonElement>("button[data-date]")
    if (!button?.dataset.date) return
    const steps: Record<string, number> = { ArrowLeft: -1, ArrowRight: 1, ArrowUp: -7, ArrowDown: 7 }
    if (event.key in steps) {
      event.preventDefault()
      move(addDays(button.dataset.date, steps[event.key]!))
    } else if (event.key === "PageUp" || event.key === "PageDown") {
      event.preventDefault()
      move(addMonths(button.dataset.date, event.key === "PageUp" ? -1 : 1))
    }
  }

  // A click outside closes it, as phx-click-away did. Its button toggles
  // it itself.
  $effect(() => {
    const away = (event: MouseEvent) => {
      const target = event.target as Node
      if (grid?.contains(target) || document.getElementById(`${id}-toggle`)?.contains(target)) return
      onclose(false)
    }
    document.addEventListener("click", away)
    return () => document.removeEventListener("click", away)
  })

  function addDays(iso: string, days: number): string {
    const date = new Date(`${iso}T12:00:00Z`)
    date.setUTCDate(date.getUTCDate() + days)
    return date.toISOString().slice(0, 10)
  }

  function addMonths(iso: string, months: number): string {
    const [year, monthIndex, day] = iso.split("-").map(Number) as [number, number, number]
    const last = new Date(Date.UTC(year, monthIndex - 1 + months + 1, 0)).getUTCDate()
    return new Date(Date.UTC(year, monthIndex - 1 + months, Math.min(day, last))).toISOString().slice(0, 10)
  }
</script>

<!-- svelte-ignore a11y_no_noninteractive_element_interactions -->
<div bind:this={grid} {id} class="calendar" role="dialog" aria-label={label} tabindex="-1" {onkeydown}>
  <div class="calendar__head">
    <button type="button" id="{id}-previous" aria-label={t("Previous month")} onclick={() => onmonth(addMonths(month.month, -1))}>
      <ChevronLeft class="icon" />
    </button>
    <p class="calendar__month" aria-live="polite">{month.label}</p>
    <button type="button" id="{id}-next" aria-label={t("Next month")} onclick={() => onmonth(addMonths(month.month, 1))}>
      <ChevronRight class="icon" />
    </button>
  </div>
  <table class="calendar__grid" role="grid">
    <thead>
      <tr>
        {#each month.weekdays as weekday (weekday.long)}
          <th scope="col" abbr={weekday.long}>{weekday.short}</th>
        {/each}
      </tr>
    </thead>
    <tbody>
      {#each month.weeks as week (week[0]!.date)}
        <tr>
          {#each week as day (day.date)}
            <td>
              <button
                type="button"
                id="{id}-{day.date}"
                class={[
                  "calendar__day",
                  day.outside && "calendar__day--outside",
                  day.date === month.today && "calendar__day--today",
                  day.date === selected && "calendar__day--selected",
                ]}
                tabindex={day.date === focusable ? 0 : -1}
                aria-label={day.label}
                aria-current={day.date === month.today ? "date" : undefined}
                aria-pressed={day.date === selected}
                data-date={day.date}
                onclick={() => onpick(day.date)}
              >
                {day.day}
              </button>
            </td>
          {/each}
        </tr>
      {/each}
    </tbody>
  </table>
</div>
