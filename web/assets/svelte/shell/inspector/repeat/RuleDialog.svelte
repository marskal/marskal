<script lang="ts">
  // The dialog that edits a rule (ADR 0007), from MarskalWeb.RepeatPanel: a
  // kind of repeat, then the rule as a sentence with a row per day, the next
  // dates, and the end. It edits a draft, and OK saves it as one command.
  //
  // The server keeps the meaning of the draft (MarskalWeb.Shell.RepeatDraft):
  // each change posts the form's values with the draft they change, and the
  // answer is the new draft and the dates it gives. The form shows what was
  // typed at once, and the answer when no newer typing has come since.
  import { Minus, Plus, Repeat } from "@lucide/svelte"
  import { untrack } from "svelte"
  import { t } from "../../../lib/text"
  import { change, draft as fetchDraft, modal } from "./api"
  import type { Dialog, Draft, RepeatKind, Unit } from "./types"
  import { dayKinds, frequencyOf, kindName, monthName, repeatLabel, repeatValues, unitWord, units, weekdayName } from "./words"

  let {
    kind,
    id,
    dialog: initial,
    oncancel,
    onsaved,
  }: { kind: RepeatKind; id: string; dialog: Dialog; oncancel: () => void; onsaved: () => void } = $props()

  const prefix = $derived(`inspector-${kind}-repeat-dialog`)

  // The server's latest answer, and the form's copy of its draft.
  let current: Dialog = $state(untrack(() => structuredClone($state.snapshot(initial))))
  let form: Draft = $state(untrack(() => structuredClone($state.snapshot(initial.draft))))
  let error: string | null = $state(null)
  let saving = $state(false)

  // Each edit counts; an answer replaces the form only if none came after
  // its request.
  let edits = 0
  let timer: ReturnType<typeof setTimeout> | undefined

  const frequency = (draft: Draft): Unit => (draft.repeat === "after" ? draft.unit : frequencyOf[draft.repeat])
  const str = (value: unknown) => (value === null || value === undefined ? undefined : String(value))

  // The form's values, as MarskalWeb.RepeatPanel's form posts them: only
  // the fields it shows.
  function params(): Record<string, unknown> {
    const p: Record<string, unknown> = {
      repeat: form.repeat,
      interval: str(form.interval) ?? "",
      anchor: form.anchor,
    }
    if (form.repeat === "after") p.unit = form.unit
    if (!current.running) p.next = form.next ?? ""
    if (form.repeat !== "after") {
      p.ends = form.ends
      if (form.ends === "date") p.ends_on = form.ends_on ?? ""
      if (form.ends === "count") p.end_count = str(form.end_count) ?? ""
    }
    if (form.repeat === "weekly" && current.draft.repeat === "weekly")
      p.weekdays = Object.fromEntries(form.weekdays.map((day, i) => [String(i), String(day)]))
    if ((form.repeat === "monthly" || form.repeat === "yearly") && current.draft.repeat === form.repeat)
      p.rows = Object.fromEntries(
        form.rows.map((row, i) => [
          String(i),
          { ordinal: String(row.ordinal), kind: row.kind, ...(row.month ? { month: String(row.month) } : {}) },
        ]),
      )
    return p
  }

  // One request at a time, each from the draft the one before answered with,
  // so a change made while another is on its way is read against it.
  let queue: Promise<void> = Promise.resolve()

  function refresh(extra: Record<string, unknown> = {}) {
    clearTimeout(timer)
    queue = queue.then(async () => {
      const seen = edits
      const answer = await fetchDraft(kind, id, { draft: $state.snapshot(current.draft), params: params(), ...extra })
      // A refused change says so, and the form keeps what the user chose.
      if (!answer.ok) {
        error = answer.error ?? t("Could not save.")
        return
      }
      error = null
      current = answer.value
      if (seen === edits) form = structuredClone(answer.value.draft)
    })
    return queue
  }

  // A typed number waits a moment, as LiveView's debounce did; a choice
  // goes at once.
  function changed(event: Event) {
    edits++
    clearTimeout(timer)
    const target = event.target as HTMLInputElement
    if (target.type === "number") timer = setTimeout(() => refresh(), 300)
    else refresh()
  }

  const addRow = (index: number) => refresh({ op: "add_row", index })
  const removeRow = (index: number) => refresh({ op: "remove_row", index })

  async function save(event: SubmitEvent) {
    event.preventDefault()
    if (saving) return
    clearTimeout(timer)
    edits++
    saving = true
    // The form is read against the draft the last change gave.
    await queue
    const result = await change(kind, id, "", { draft: $state.snapshot(current.draft), params: params() })
    saving = false
    if (result.ok) onsaved()
    else error = result.error ?? t("Could not save.")
  }

  const ordinalsFor = (rowKind: (typeof dayKinds)[number]) => current.ordinals[rowKind] ?? []
  const rest = $derived(current.preview.slice(1))
</script>

{#snippet interval()}
  <input
    id="{prefix}-interval"
    class="input interval"
    type="number"
    min="1"
    name="repeat[interval]"
    bind:value={form.interval}
    aria-label={t("How many")}
  />
{/snippet}

{#snippet rowButtons(index: number, count: number)}
  <button type="button" class="round" id="{prefix}-add-{index}" onclick={() => addRow(index)} aria-label={t("Add a day")}>
    <Plus class="icon" aria-hidden="true" />
  </button>
  <button
    type="button"
    class="round"
    id="{prefix}-remove-{index}"
    onclick={() => removeRow(index)}
    disabled={count === 1}
    aria-label={t("Remove this day")}
  >
    <Minus class="icon" aria-hidden="true" />
  </button>
{/snippet}

<dialog id={prefix} class="repeat-dialog" aria-labelledby="{prefix}-title" {@attach modal(oncancel)}>
  <form id="{prefix}-form" autocomplete="off" oninput={changed} onsubmit={save}>
    <h2 class="kind" id="{prefix}-title">
      <Repeat class="icon" aria-hidden="true" />
      <label for="{prefix}-repeat">{t("Repeat")}</label>
      <select id="{prefix}-repeat" class="input" name="repeat[repeat]" bind:value={form.repeat}>
        {#each repeatValues as value (value)}
          <option {value}>{repeatLabel(value)}</option>
        {/each}
      </select>
    </h2>

    {#if error}
      <p class="errors" role="alert">{error}</p>
    {/if}

    <div class="rule">
      {#if form.repeat === "after"}
        <div class="inline" id="{prefix}-rows">
          {@render interval()}
          <select id="{prefix}-unit" class="input" name="repeat[unit]" aria-label={t("Unit")} bind:value={form.unit}>
            {#each units as unit (unit)}
              <option value={unit}>{unitWord(unit, form.interval)}</option>
            {/each}
          </select>
          <span>{t("after the previous one is done or dropped.")}</span>
        </div>
      {:else if form.repeat === "weekly"}
        <div class="rows" id="{prefix}-rows">
          {#each form.weekdays as _day, index (index)}
            <span class="lead">
              {#if index === 0}
                {t("Every")} {@render interval()} {unitWord("weeks", form.interval)} {t("on")}
              {:else}
                {t("and on")}
              {/if}
            </span>
            <span class="controls">
              <select
                id="{prefix}-weekday-{index}"
                class="input"
                name="repeat[weekdays][{index}]"
                aria-label={t("Weekday")}
                bind:value={form.weekdays[index]}
              >
                {#each current.week as number (number)}
                  <option value={number}>{weekdayName(number)}</option>
                {/each}
              </select>
              {@render rowButtons(index, form.weekdays.length)}
            </span>
          {/each}
        </div>
      {:else if form.repeat === "monthly" || form.repeat === "yearly"}
        <div class="rows" id="{prefix}-rows">
          {#each form.rows as row, index (index)}
            <span class="lead">
              {#if index === 0}
                {t("Every")} {@render interval()} {unitWord(frequency(form), form.interval)} {t("on the")}
              {:else}
                {t("and the")}
              {/if}
            </span>
            <span class="controls">
              <select
                id="{prefix}-ordinal-{index}"
                class="input"
                name="repeat[rows][{index}][ordinal]"
                aria-label={t("Which")}
                bind:value={row.ordinal}
              >
                {#each ordinalsFor(row.kind) as ordinal (ordinal.value)}
                  <option value={ordinal.value}>{ordinal.label}</option>
                {/each}
              </select>
              <select
                id="{prefix}-kind-{index}"
                class="input"
                name="repeat[rows][{index}][kind]"
                aria-label={t("Kind of day")}
                bind:value={row.kind}
              >
                {#each dayKinds as value (value)}
                  <option {value}>{kindName(value)}</option>
                {/each}
              </select>
              {#if row.month}
                <span>{t("in")}</span>
                <select
                  id="{prefix}-month-{index}"
                  class="input"
                  name="repeat[rows][{index}][month]"
                  aria-label={t("Month")}
                  bind:value={row.month}
                >
                  {#each Array.from({ length: 12 }, (_, i) => i + 1) as number (number)}
                    <option value={number}>{monthName(number)}</option>
                  {/each}
                </select>
              {/if}
              {@render rowButtons(index, form.rows.length)}
            </span>
          {/each}
        </div>
      {:else}
        <div class="inline" id="{prefix}-rows">
          {t("Every")} {@render interval()} {unitWord(frequency(form), form.interval)}
        </div>
      {/if}

      {#if form.repeat !== "after"}
        <div class="next" id="{prefix}-next">
          <label for="{prefix}-next-date">{t("Next:")}</label>
          {#if !current.running}
            <input id="{prefix}-next-date" class="input" type="date" name="repeat[next]" bind:value={form.next} />
          {/if}
          {#if current.running && current.preview.length > 0}
            <span>{current.preview[0]}</span>
          {/if}
          {#if rest.length > 0}
            <span class="dates">{rest.join(", ")}, …</span>
          {/if}
        </div>
      {:else if !current.running}
        <div class="next">
          <label for="{prefix}-next-date">{t("First:")}</label>
          <input id="{prefix}-next-date" class="input" type="date" name="repeat[next]" bind:value={form.next} />
        </div>
      {/if}

      <div>
        <div class="inline">
          <label for="{prefix}-anchor">{t("Moves the")}</label>
          <select id="{prefix}-anchor" class="input" name="repeat[anchor]" bind:value={form.anchor}>
            <option value="due">{t("Due")}</option>
            <option value="planned">{t("Planned")}</option>
            <option value="defer">{t("Defer until")}</option>
          </select>
          <span>{t("date")}</span>
        </div>
        <p class="hint">{t("The other dates keep their distance from it.")}</p>
      </div>

      {#if form.repeat !== "after"}
        <div class="inline">
          <label for="{prefix}-ends">{t("Ends")}</label>
          <select id="{prefix}-ends" class="input" name="repeat[ends]" bind:value={form.ends}>
            <option value="never">{t("never")}</option>
            <option value="date">{t("after a date")}</option>
            <option value="count">{t("after a number of repetitions")}</option>
          </select>
          {#if form.ends === "date"}
            <input
              id="{prefix}-ends-on"
              class="input"
              type="date"
              name="repeat[ends_on]"
              bind:value={form.ends_on}
              aria-label={t("Last day")}
            />
          {/if}
          {#if form.ends === "count"}
            <input
              id="{prefix}-end-count"
              class="input interval"
              type="number"
              min="1"
              name="repeat[end_count]"
              bind:value={form.end_count}
              aria-label={t("Number of occurrences")}
            />
            <span>{t("in all, this one included")}</span>
          {/if}
        </div>
      {/if}
    </div>

    <div class="footer">
      <button type="button" id="{prefix}-cancel" onclick={oncancel}>{t("Cancel")}</button>
      <button type="submit" id="{prefix}-ok" class="primary" disabled={saving}>{t("OK")}</button>
    </div>
  </form>
</dialog>

<style>
  .repeat-dialog {
    width: min(46rem, calc(100vw - 2rem));
    padding: 1.1rem 1.2rem;
    border: 1px solid var(--border);
    border-radius: 12px;
    background: var(--bg);
    color: var(--text);
  }

  .repeat-dialog::backdrop {
    background: color-mix(in srgb, var(--text) 30%, transparent);
  }

  form {
    display: flex;
    flex-direction: column;
    gap: 0.9rem;
  }

  .kind {
    display: flex;
    align-items: center;
    gap: 0.6rem;
    margin: 0;
    font-size: 1rem;
    font-weight: 600;
  }

  .kind :global(.icon) {
    color: var(--accent);
  }

  .kind select.input {
    width: auto;
    min-width: 12rem;
    font-weight: 400;
  }

  .rule {
    display: flex;
    flex-direction: column;
    gap: 0;
    padding: 0.2rem 0.9rem;
    border-radius: 10px;
    background: color-mix(in srgb, var(--text) 5%, var(--bg));
  }

  .rule > :global(*) {
    padding: 0.65rem 0;
  }

  /* The rule reads as a sentence, so its labels are plain text, not the
     inspector's small field labels. */
  .rule label {
    font: inherit;
    color: inherit;
  }

  .rule > :global(* + *) {
    border-top: 1px solid var(--border);
  }

  /* The sentence's lead in the first column, right-aligned, so the "and
     on" rows line up under "weeks on". */
  .rows {
    display: grid;
    grid-template-columns: max-content minmax(0, 1fr);
    align-items: center;
    gap: 0.45rem 0.6rem;
  }

  .lead {
    display: flex;
    align-items: center;
    justify-content: flex-end;
    gap: 0.4rem;
    white-space: nowrap;
  }

  .controls {
    display: flex;
    flex-wrap: wrap;
    align-items: center;
    gap: 0.4rem;
  }

  .controls select.input {
    width: auto;
    flex: none;
  }

  .rule input.input.interval {
    width: 3.6rem;
    text-align: center;
  }

  button.round {
    display: inline-grid;
    place-items: center;
    flex: none;
    width: 1.8rem;
    height: 1.8rem;
    padding: 0;
    border: 0;
    border-radius: 999px;
    background: color-mix(in srgb, var(--text) 10%, var(--bg));
    color: var(--text);
  }

  button.round:disabled {
    opacity: 0.35;
  }

  .next {
    display: flex;
    flex-wrap: wrap;
    align-items: center;
    gap: 0.4rem 0.6rem;
  }

  .next input.input {
    width: auto;
  }

  .next .dates {
    color: var(--muted);
  }

  .inline {
    display: flex;
    flex-wrap: wrap;
    align-items: center;
    gap: 0.4rem 0.6rem;
  }

  .inline select.input,
  .inline input.input {
    width: auto;
  }

  .footer {
    display: flex;
    justify-content: flex-end;
    gap: 0.5rem;
  }
</style>
