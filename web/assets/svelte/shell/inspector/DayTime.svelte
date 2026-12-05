<script lang="ts">
  // One date field (ADR 0032): a text field that reads what is typed, as
  // MarskalWeb.DateFields' day_time. Typing asks the server what the text
  // reads as, for the line under it. Enter, or leaving the field, saves
  // it; Esc puts back what is saved. Text the server cannot read stays, with
  // the error, for the user to fix. The button beside it opens a month to
  // pick a day from.
  import { AlarmClock, Calendar as CalendarIcon, CalendarDays, Hourglass } from "@lucide/svelte"
  import { tick } from "svelte"
  import { t } from "../../lib/text"
  import { answered, ask, save } from "./api.svelte"
  import Calendar from "./Calendar.svelte"
  import type { CalendarMonth, DateField, DateKey, Dates } from "./types"

  type Props = {
    kind: "task" | "project"
    recordId: string
    id: string
    key: DateKey
    label: string
    field: DateField
    open: boolean
    ontoggle: (open: boolean) => void
  }

  let { kind, recordId, id, key, label, field, open, ontoggle }: Props = $props()

  type Preview = { kind: "same" | "blank" | "error" | "ok"; text?: string }

  // What is saved: the prop, or a save's answer, which comes first.
  // svelte-ignore state_referenced_locally
  let saved = $state(field.text)
  // svelte-ignore state_referenced_locally
  let value = $state(field.text)
  let preview: Preview | null = $state(null)
  let focused = false
  let committing = 0
  let timer: ReturnType<typeof setTimeout> | undefined

  const error = $derived(preview?.kind === "error")
  const reads = $derived.by(() => {
    switch (preview?.kind) {
      case "error":
        return t("Can't read that as a day.")
      case "blank":
        return t("No date")
      case "ok":
        return preview.text ?? ""
      default:
        return ""
    }
  })

  // Not while the user is in the field, nor over text it cannot read.
  $effect(() => {
    const text = (saved = field.text)
    if (!focused && !committing && preview?.kind !== "error") value = text
  })

  async function read() {
    const answer = await ask<Preview>(`${kind}/${recordId}/dates/preview`, { key, text: value }, `date-${key}`)
    if (answer) preview = answer.kind === "same" ? null : answer
  }

  function oninput(event: Event & { currentTarget: HTMLInputElement }) {
    value = event.currentTarget.value
    clearTimeout(timer)
    timer = setTimeout(read, 150)
  }

  async function commit() {
    clearTimeout(timer)
    if (value === saved) {
      preview = null
      return
    }
    const text = value
    committing++
    const result = await save(`${kind}/${recordId}/dates`, { key, text })
    committing--
    if (result.ok) {
      preview = null
      value = saved = savedText(result) ?? saved
    } else if (result.errors[key]) {
      value = text
      preview = { kind: "error" }
    }
  }

  function onkeydown(event: KeyboardEvent) {
    if (event.key === "Enter") {
      event.preventDefault()
      // An Enter that confirms IME input does not save. Safari clears
      // isComposing first, but sends keyCode 229.
      if (event.isComposing || event.keyCode === 229) return
      commit()
    } else if (event.key === "Escape" && value !== saved) {
      event.preventDefault()
      event.stopPropagation()
      clearTimeout(timer)
      value = saved
      preview = null
    }
  }

  // The calendar.
  let month: CalendarMonth | null = $state(null)
  let wanted: string | undefined = $state()

  $effect(() => {
    if (!open) month = null
  })

  async function showMonth(day?: string, focus?: string) {
    const answer = await ask<{ calendar: CalendarMonth }>(
      `${kind}/${recordId}/dates/calendar`,
      { key, month: day },
      "calendar",
    )
    if (!answer || (!open && day !== undefined)) return
    wanted = focus
    month = answer.calendar
  }

  async function toggleCalendar() {
    if (open) return ontoggle(false)
    ontoggle(true)
    await showMonth()
  }

  function close(refocus: boolean) {
    ontoggle(false)
    if (refocus) tick().then(() => document.getElementById(`${id}-${key}-calendar-toggle`)?.focus())
  }

  async function pick(date: string) {
    close(true)
    const result = await save(`${kind}/${recordId}/dates/pick`, { key, date })
    if (result.ok) {
      preview = null
      value = saved = savedText(result) ?? saved
    }
  }

  const savedText = (result: Parameters<typeof answered>[0]) =>
    answered<{ dates: Dates }>(result)?.dates[key].text
</script>

<div class="day-time">
  <label for="{id}-{key}" class="day-time__label">
    {#if key === "defer"}
      <Hourglass class="icon date-icon" aria-hidden="true" />
    {:else if key === "planned"}
      <CalendarIcon class="icon date-icon" aria-hidden="true" />
    {:else}
      <AlarmClock class="icon date-icon" aria-hidden="true" />
    {/if}
    {label}
  </label>
  <div class="day-time__entry">
    <input
      id="{id}-{key}"
      class="input"
      type="text"
      {value}
      data-saved={saved}
      data-key={key}
      autocomplete="off"
      spellcheck="false"
      aria-describedby="{id}-{key}-reads"
      aria-invalid={error}
      {oninput}
      {onkeydown}
      onfocus={() => (focused = true)}
      onblur={() => {
        focused = false
        commit()
      }}
    />
    <button
      type="button"
      id="{id}-{key}-calendar-toggle"
      class="day-time__pick"
      aria-expanded={open}
      aria-controls="{id}-{key}-calendar"
      aria-label={t("Pick a day for %{field}", { field: label })}
      onclick={toggleCalendar}
    >
      <CalendarDays class="icon" />
    </button>
  </div>
  {#if open && month}
    <Calendar
      id="{id}-{key}-calendar"
      {label}
      {month}
      {wanted}
      selected={field.date}
      onmonth={(day, focus) => showMonth(day, focus)}
      onpick={pick}
      onclose={close}
    />
  {/if}
  <p id="{id}-{key}-reads" class={["hint", "reads", error && "reads--error"]} aria-live="polite">{reads}</p>
</div>
