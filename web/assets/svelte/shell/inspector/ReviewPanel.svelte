<script lang="ts">
  // A project's review (ADR 0026), as MarskalWeb.ReviewPanel: the
  // interval, the next review day, when it was last reviewed, and Mark
  // reviewed.
  //
  // Picking an interval saves it, and the server moves the next review day
  // to match. A number saves once it reads as one (the server reads it,
  // MarskalWeb.ReviewIntervals.read/2). What the picker last sent stays
  // shown while it still says what is saved, so 14 days typed is not
  // turned into 2 weeks under the cursor. The next review day is a typed
  // day (ADR 0032), saved on Enter or on leaving the field.
  import { untrack } from "svelte"
  import { write } from "../../lib/live"
  import { nt, t } from "../../lib/text"
  import { toast } from "../../lib/toast.svelte"
  import { answered, ask } from "./api.svelte"
  import type { ProjectInspector, Review } from "./types"

  let { projectId, review }: { projectId: string; review: Review } = $props()

  const id = "inspector-project-review"
  const base = $derived(`/next/shell/inspector/project/${projectId}/review`)
  const units = ["day", "week", "month", "year"]

  // What the picker last sent, and the words of what that saved.
  let local: { unit: string; count: string; words?: string | null } | null = $state(null)
  let error = $state("")

  // A change from elsewhere shows as saved. Only a new interval counts:
  // the prop catches up with a save after its answer does.
  // svelte-ignore state_referenced_locally
  let seen = review.words
  $effect(() => {
    const words = review.words
    if (words === seen) return
    seen = words
    untrack(() => {
      if (local && local.words !== undefined && local.words !== words && !error) local = null
    })
  })

  const shownUnit = $derived(local?.unit ?? review.unit)
  const shownCount = $derived(local?.count ?? review.count ?? "1")
  const hasCount = $derived(units.includes(shownUnit))

  // Unit names agree with the number; an empty one reads as plural.
  const labelCount = $derived.by(() => {
    const n = parseInt(shownCount, 10)
    return n > 0 ? n : 2
  })

  function unitLabel(unit: string, n: number): string {
    switch (unit) {
      case "day":
        return nt("day", "days", n)
      case "week":
        return nt("week", "weeks", n)
      case "month":
        return nt("month", "months", n)
      default:
        return nt("year", "years", n)
    }
  }

  async function send(unit: string, count: string | null) {
    local = { unit, count: count ?? "1" }
    const result = await write(`${base}/interval`, { unit, count }, { reload: true })
    if (result.ok) {
      error = ""
      const status = result.data.status
      if (status === "keep") local = null
      else if (status !== "pending" && local) local = { ...local, words: answered<ProjectInspector>(result)?.review.words ?? null }
    } else if (result.errors.interval) {
      error = result.errors.interval
    } else {
      toast("error", t("Could not save the review."))
    }
  }

  let countTimer: ReturnType<typeof setTimeout> | undefined

  function onCount(event: Event & { currentTarget: HTMLInputElement }) {
    const count = event.currentTarget.value
    local = { unit: shownUnit, count }
    clearTimeout(countTimer)
    countTimer = setTimeout(() => send(shownUnit, count), 300)
  }

  function onUnit(event: Event & { currentTarget: HTMLSelectElement }) {
    clearTimeout(countTimer)
    // Without a number shown, as from Never, the server counts one.
    send(event.currentTarget.value, hasCount ? shownCount : null)
  }

  // The next review day.
  // An effect keeps it in step from here.
  // svelte-ignore state_referenced_locally
  let next = $state(review.next ?? "")
  let nextPreview = $state("")
  let nextFocused = false

  $effect(() => {
    const saved = review.next ?? ""
    if (!nextFocused && !nextPreview) next = saved
  })

  async function previewNext(event: Event & { currentTarget: HTMLInputElement }) {
    next = event.currentTarget.value
    const answer = await ask<{ preview: string }>(`project/${projectId}/review/next/preview`, { text: next }, "review-next")
    if (answer) nextPreview = answer.preview
  }

  async function saveNext() {
    if (next === (review.next ?? "")) return
    const result = await write(`${base}/next`, { text: next }, { reload: true })
    if (result.ok) {
      nextPreview = ""
      if (!nextFocused) next = review.next ?? ""
    } else if (!result.errors.next) {
      toast("error", t("Could not save the review."))
    }
  }

  async function reviewed() {
    const result = await write(`${base}/done`, {}, { reload: true })
    if (!result.ok) toast("error", t("Could not mark it reviewed."))
  }
</script>

<section class="review" {id}>
  <h3>{t("Review")}</h3>
  <div class="field review-interval" id="{id}-picker">
    <label for="{id}-picker-{hasCount ? 'count' : 'unit'}">{t("Interval")}</label>
    <div class="row">
      {#if hasCount}
        <input
          id="{id}-picker-count"
          class="input"
          type="number"
          value={shownCount}
          min="1"
          max="999"
          step="1"
          inputmode="numeric"
          autocomplete="off"
          aria-describedby={error ? `${id}-picker-error` : undefined}
          oninput={onCount}
        />
      {/if}
      <select id="{id}-picker-unit" class="input" aria-label={t("Unit")} value={shownUnit} onchange={onUnit}>
        <option value="never">{t("Never")}</option>
        {#each units as unit (unit)}
          <option value={unit}>{unitLabel(unit, labelCount)}</option>
        {/each}
        {#if shownUnit === "keep"}
          <option value="keep">{review.words}</option>
        {/if}
      </select>
    </div>
    {#if error}
      <p id="{id}-picker-error" class="hint error" aria-live="polite">{error}</p>
    {/if}
  </div>
  {#if review.words}
    <form
      id="{id}-next"
      onsubmit={(event) => {
        event.preventDefault()
        saveNext()
      }}
    >
      <div class="field">
        <label for="{id}-next-day">{t("Next review")}</label>
        <input
          id="{id}-next-day"
          class="input"
          type="text"
          value={next}
          autocomplete="off"
          oninput={previewNext}
          onfocus={() => (nextFocused = true)}
          onblur={() => {
            nextFocused = false
            saveNext()
          }}
        />
        {#if nextPreview}
          <p class="hint" aria-live="polite">{nextPreview}</p>
        {/if}
      </div>
    </form>
    <p class="last" id="{id}-last">{review.last}</p>
    <button type="button" id="{id}-done" onclick={reviewed}>{t("Mark reviewed")}</button>
  {/if}
</section>

<style>
  .review {
    display: grid;
    gap: 0.5rem;
    padding-top: 0.75rem;
    border-top: 1px solid var(--border);
  }

  h3 {
    margin: 0;
    font-size: 1rem;
  }

  .last {
    margin: 0;
    color: var(--muted);
    font-size: 0.875rem;
  }

  .row {
    display: flex;
    gap: 0.5rem;
  }

  /* Over the inspector's full-width inputs, as @scope's nearer root was. */
  .review .row input {
    width: 5rem;
  }

  .hint.error {
    color: var(--danger);
  }
</style>
