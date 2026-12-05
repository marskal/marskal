<script lang="ts">
  // The inspector's repeat line for a task or project, ported from
  // MarskalWeb.RepeatPanel (ADR 0007). The line says what the rule does and
  // when it comes next. Its menu edits the rule, shows the history and the
  // previous occurrence, pauses or resumes, and stops. Stopping deletes the
  // series; its occurrences stay as they are.
  //
  // `repeat` is MarskalWeb.Shell.RepeatProps.build/3's answer, from the
  // inspector's props; `kind` and `id` name the task or project. Writes
  // answer with the inspector, which brings the panel's new props.
  import { History as HistoryIcon, Pause, Play, Repeat, X } from "@lucide/svelte"
  import { untrack } from "svelte"
  import { inspect } from "../../lib/shell"
  import { t } from "../../lib/text"
  import { toast } from "../../lib/toast.svelte"
  import HistoryDialog from "./repeat/HistoryDialog.svelte"
  import RuleDialog from "./repeat/RuleDialog.svelte"
  import { change, draft, history as fetchHistory } from "./repeat/api"
  import type { Dialog, History, Repeat as RepeatProps } from "./repeat/types"

  let { repeat, kind, id }: { repeat: RepeatProps | null; kind: "task" | "project"; id: string } = $props()

  const prefix = $derived(`inspector-${kind}-repeat`)

  let menuOpen = $state(false)
  let dialog: Dialog | null = $state(null)
  let history: History | null = $state(null)
  let menu: HTMLUListElement | undefined = $state()
  let line: HTMLButtonElement | undefined = $state()

  // Another record starts over.
  let shown = untrack(() => id)
  $effect.pre(() => {
    if (id !== shown) {
      shown = id
      menuOpen = false
      dialog = null
      history = null
    }
  })

  // An open History follows changes, as the line does; it closes when the
  // series is gone.
  let followed = false
  $effect(() => {
    void repeat
    if (!followed) {
      followed = true
      return
    }
    if (!untrack(() => history)) return
    if (repeat?.status !== "repeating") history = null
    else void loadHistory()
  })

  async function loadHistory() {
    const answer = await fetchHistory(kind, id)
    if (answer.ok) history = answer.value
    else toast("error", answer.error ?? t("Could not load the history."))
  }

  async function edit() {
    menuOpen = false
    const answer = await draft(kind, id, {})
    if (answer.ok) dialog = answer.value
    else toast("error", answer.error ?? t("Could not save."))
  }

  async function act(action: "pause" | "resume" | "stop") {
    menuOpen = false
    const result =
      action === "stop" ? await change(kind, id, "", {}, "DELETE") : await change(kind, id, action)
    if (!result.ok) toast("error", result.error ?? t("Could not save."))
  }

  function stop() {
    const question =
      kind === "task"
        ? t("Stop repeating? The task stays, and so do earlier occurrences, but it cannot repeat again.")
        : t("Stop repeating? The project stays, and so do earlier occurrences, but it cannot repeat again.")
    if (confirm(question)) void act("stop")
    else menuOpen = false
  }

  function showPrevious(previous: string) {
    menuOpen = false
    inspect(kind, previous)
  }

  function openHistory() {
    menuOpen = false
    void loadHistory()
  }

  function openOccurrence(occurrence: string) {
    history = null
    inspect(kind, occurrence)
  }

  // The menu closes on a click away from it, and on Esc, which goes no
  // further, so the inspector stays open.
  function clickAway(event: MouseEvent) {
    const target = event.target as Node
    if (menuOpen && !menu?.contains(target) && !line?.contains(target)) menuOpen = false
  }

  function menuKeydown(event: KeyboardEvent) {
    if (event.key === "Escape") {
      event.stopPropagation()
      menuOpen = false
      line?.focus()
    }
  }
</script>

<svelte:window onclick={clickAway} />

{#if repeat}
  <section class="repeat" id={prefix}>
    {#if repeat.status === "deleted"}
      <p class="hint">{t("Its series was deleted, so it no longer repeats.")}</p>
    {:else if repeat.status === "repeating"}
      <button
        type="button"
        id="{prefix}-line"
        class={["line", repeat.paused && "is-paused"]}
        aria-haspopup="menu"
        aria-expanded={menuOpen}
        aria-controls="{prefix}-menu"
        bind:this={line}
        onclick={() => (menuOpen = !menuOpen)}
      >
        <Repeat class="icon" aria-hidden="true" />
        <span>
          {#if repeat.paused}<span>{t("Paused · ")}</span>{/if}
          <span id="{prefix}-summary">{repeat.summary}</span>
          {#if repeat.upcoming.length > 0 && !repeat.paused}
            <span class="dates">– {repeat.upcoming.join(", ")}, …</span>
          {/if}
        </span>
      </button>
      <ul id="{prefix}-menu" class="menu" role="menu" hidden={!menuOpen} bind:this={menu} onkeydown={menuKeydown}>
        <li>
          <button type="button" id="{prefix}-edit" onclick={edit}>
            <Repeat class="icon" aria-hidden="true" />
            {t("Edit rule…")}
          </button>
        </li>
        <li>
          <button type="button" id="{prefix}-history" onclick={openHistory}>
            <HistoryIcon class="icon" aria-hidden="true" />
            {t("History…")}
          </button>
        </li>
        {#if repeat.previous_id}
          {@const previous = repeat.previous_id}
          <li>
            <button type="button" id="{prefix}-previous" onclick={() => showPrevious(previous)}>
              <HistoryIcon class="icon" aria-hidden="true" />
              {t("Show previous copy")}
            </button>
          </li>
        {/if}
        <li class="rule" role="separator"></li>
        {#if repeat.paused}
          <li>
            <button type="button" id="{prefix}-resume" onclick={() => act("resume")}>
              <Play class="icon" aria-hidden="true" />
              {t("Resume")}
            </button>
          </li>
        {:else}
          <li>
            <button type="button" id="{prefix}-pause" onclick={() => act("pause")}>
              <Pause class="icon" aria-hidden="true" />
              {t("Pause")}
            </button>
          </li>
        {/if}
        <li>
          <button type="button" id="{prefix}-stop" onclick={stop}>
            <X class="icon" aria-hidden="true" />
            {t("Stop")}
          </button>
        </li>
      </ul>
    {:else}
      <button type="button" id="{prefix}-open" class="line" onclick={edit}>
        <Repeat class="icon" aria-hidden="true" />
        {t("Repeat…")}
      </button>
    {/if}

    {#if dialog}
      <RuleDialog {kind} {id} {dialog} oncancel={() => (dialog = null)} onsaved={() => (dialog = null)} />
    {/if}

    {#if history && repeat.status === "repeating"}
      <HistoryDialog {kind} {history} onclose={() => (history = null)} onopen={openOccurrence} />
    {/if}
  </section>
{/if}

<style>
  .repeat {
    position: relative;
    padding-top: 0.75rem;
    border-top: 1px solid var(--border);
  }

  .line {
    display: flex;
    align-items: flex-start;
    gap: 0.45rem;
    width: 100%;
    padding: 0.4rem 0.55rem;
    border: 1px solid var(--border);
    border-radius: 6px;
    background: var(--bg);
    color: var(--text);
    font: inherit;
    text-align: left;
  }

  .line :global(.icon) {
    flex: none;
    margin-top: 0.15rem;
    color: var(--accent);
  }

  .line .dates {
    color: var(--muted);
  }

  .line.is-paused :global(.icon) {
    color: var(--muted);
  }

  .menu {
    position: absolute;
    z-index: 2;
    left: 0;
    margin: 0.25rem 0 0;
    padding: 0.3rem;
    min-width: 14rem;
    list-style: none;
    border: 1px solid var(--border);
    border-radius: 8px;
    background: var(--bg);
    box-shadow: 0 6px 24px color-mix(in srgb, var(--text) 18%, transparent);
  }

  .menu[hidden] {
    display: none;
  }

  .menu button {
    display: flex;
    align-items: center;
    gap: 0.5rem;
    width: 100%;
    padding: 0.35rem 0.5rem;
    border: 0;
    border-radius: 5px;
    background: transparent;
    color: var(--text);
    text-align: left;
  }

  .menu button:is(:hover, :focus-visible) {
    background: color-mix(in srgb, var(--accent) 12%, var(--bg));
  }

  .menu li.rule {
    margin: 0.25rem 0;
    border-top: 1px solid var(--border);
  }
</style>
