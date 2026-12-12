<script lang="ts">
  // Where a task lives (ADR 0017), picked as in Go to (ADR 0033): focus
  // lists every location, typing narrows them by name or folder path, and
  // choosing one moves the task. Opening loads the locations on the server,
  // which matches each query in memory (MarskalWeb.SearchChannel).
  //
  // A combobox, as Go to is: focus stays in the field, the arrow keys move
  // the selected option, and Enter picks it. Opening empties the field,
  // leaving the current location as its placeholder; Escape, or leaving the
  // field, closes the list and puts it back.
  import { Check, Circle, CircleCheckBig, CircleOff, Inbox, List } from "@lucide/svelte"
  import { tick } from "svelte"
  import { search as searchFor } from "../../lib/search"
  import { t } from "../../lib/text"
  import { answered, save } from "./api.svelte"
  import type { Location, TaskInspector } from "./types"

  let { task }: { task: TaskInspector } = $props()

  const id = "inspector-task-location"
  const current = $derived(task.location.text)

  let input: HTMLInputElement | undefined = $state()
  // svelte-ignore state_referenced_locally
  let value = $state(task.location.text)
  let results: Location[] | null = $state(null)
  let active: string | null = $state(null)
  let focused = false

  // Closed, the field shows where the task is now.
  $effect(() => {
    const text = current
    if (results === null && !focused) value = text
  })

  const optionId = (target: Location) => `${id}-${target.type}-${target.value}`

  const locations = searchFor<{ results: Location[] }>("location")

  async function search(query: string) {
    show(await locations.query(query))
  }

  function show(answer: { results: Location[] } | null) {
    if (!answer || !focused) return
    results = answer.results
    // A narrower list keeps the selected option if it is still there;
    // opening selects the current location.
    const kept = results.find((target) => optionId(target) === active)
    const here = active === null && value === "" ? results.find((target) => target.value === task.location.value) : undefined
    select(kept ?? here ?? results[0] ?? null)
  }

  async function open() {
    value = ""
    active = null
    const answer = await locations.open({ task_id: task.id })
    // Typed before the locations loaded: match it now.
    if (value === "") show(answer)
    else search(value)
  }

  function close() {
    results = null
    value = current
    select(null)
  }

  function select(target: Location | null) {
    active = target ? optionId(target) : null
    if (active) tick().then(() => document.getElementById(active!)?.scrollIntoView({ block: "nearest" }))
  }

  async function pick(target: Location) {
    results = null
    select(null)
    value = target.path.at(-1) ?? ""
    const result = await save(`task/${task.id}/location`, { location: target.value })
    // The field shows the location the task now has.
    value = answered<TaskInspector>(result)?.location.text ?? current
  }

  function onkeydown(event: KeyboardEvent) {
    if (event.key === "ArrowDown" || event.key === "ArrowUp") {
      event.preventDefault()
      if (!results) return open()
      const index = results.findIndex((target) => optionId(target) === active)
      const step = event.key === "ArrowDown" ? 1 : -1
      const next = results[(index + step + results.length) % results.length]
      if (next) select(next)
    } else if (event.key === "Enter") {
      // The field is in the task form; Enter must not submit it.
      event.preventDefault()
      // An Enter that confirms IME input is not a choice. Safari clears
      // isComposing first, but sends keyCode 229.
      if (event.isComposing || event.keyCode === 229) return
      const target = results?.find((each) => optionId(each) === active)
      if (target) pick(target)
    } else if (event.key === "Escape" && results) {
      event.preventDefault()
      event.stopPropagation()
      close()
      input?.select()
    }
  }
</script>

<div class="field location" id="{id}-field">
  <label for={id}>{t("Location")}</label>
  <input
    bind:this={input}
    {id}
    class="input"
    type="text"
    {value}
    placeholder={current}
    role="combobox"
    aria-expanded={results !== null}
    aria-controls="{id}-results"
    aria-autocomplete="list"
    aria-activedescendant={active ?? undefined}
    autocomplete="off"
    autocapitalize="off"
    spellcheck="false"
    onfocus={() => {
      focused = true
      open()
    }}
    onblur={() => {
      focused = false
      close()
    }}
    onclick={() => {
      // A click in the field after Escape opens the list again.
      if (!results) open()
    }}
    oninput={(event) => {
      value = event.currentTarget.value
      // A new query selects its best match.
      active = null
      search(value)
    }}
    {onkeydown}
  />
  {#if results}
    <!-- Focus stays in the field: a press on an option is not a blur. -->
    <ul
      id="{id}-results"
      class="suggestions locations"
      role="listbox"
      aria-label={t("Locations")}
      onpointerdown={(event) => event.preventDefault()}
    >
      {#each results as target (optionId(target))}
        {@const here = target.value === task.location.value}
        <li
          id={optionId(target)}
          role="option"
          class={target.hidden ? "is-hidden" : undefined}
          aria-selected={optionId(target) === active}
          data-current={here ? "true" : undefined}
          onpointermove={() => {
            if (optionId(target) !== active) select(target)
          }}
        >
          <button type="button" class="suggestion" tabindex="-1" onclick={() => pick(target)}>
            {#if target.type === "view" && target.value === "inbox"}
              <Inbox class="icon" />
            {:else if target.type === "view"}
              <List class="icon" />
            {:else if target.state === "done"}
              <CircleCheckBig class="icon" />
            {:else if target.state === "dropped"}
              <CircleOff class="icon" />
            {:else}
              <Circle class="icon" />
            {/if}
            <span class="path">
              {#each target.path.slice(0, -1) as segment, index (index)}
                <span class="ancestor">{segment}</span>
                <span class="sep" aria-hidden="true">›</span>
              {/each}
              <span class="name">{target.path.at(-1)}</span>
            </span>
            {#if here}
              <Check class="icon current" aria-label={t("Current location")} />
            {/if}
          </button>
        </li>
      {/each}
      {#if results.length === 0}
        <li class="empty">{t("Nothing matches.")}</li>
      {/if}
    </ul>
  {/if}
  {#if task.parent}
    <p class="hint" id="inspector-task-parent">
      {t("Subtask of %{title}. Choosing another location moves it out.", { title: task.parent.title })}
    </p>
  {/if}
</div>
