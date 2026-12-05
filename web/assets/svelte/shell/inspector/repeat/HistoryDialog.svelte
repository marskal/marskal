<script lang="ts">
  // A series' history (ADR 0007, Showing it), from MarskalWeb.RepeatPanel:
  // the numbers that encourage a habit, then the occurrences newest first,
  // with the slots missed and paused between them. An occurrence opens in
  // the inspector. Esc and Close both close it.
  import { CircleAlert, CircleCheckBig, Circle, History, Minus, Pause } from "@lucide/svelte"
  import { nt, t } from "../../../lib/text"
  import { modal } from "./api"
  import type { History as HistoryProps, HistoryEntry } from "./types"
  import { lateness } from "./words"

  let {
    kind,
    history,
    onclose,
    onopen,
  }: {
    kind: "task" | "project"
    history: HistoryProps
    onclose: () => void
    onopen: (id: string) => void
  } = $props()

  const prefix = $derived(`inspector-${kind}-repeat-history-dialog`)

  // Strength after each counted slot, oldest on the left.
  const points = $derived.by(() => {
    const last = history.trend.length - 1
    return history.trend
      .map((value, index) => `${((index * 100) / last).toFixed(2)},${(28 - value * 26).toFixed(2)}`)
      .join(" ")
  })

  function entryClass(entry: HistoryEntry): string {
    switch (entry.type) {
      case "occurrence":
        return entry.state === "done" ? "is-done" : entry.state === "dropped" ? "is-dropped" : "is-open"
      case "missed":
        return "is-missed"
      case "paused":
        return "is-paused"
    }
  }

  function resolution(entry: Extract<HistoryEntry, { type: "occurrence" }>): string {
    switch (entry.state) {
      case "done":
        return t("done %{when}", { when: entry.when ?? "" })
      case "dropped":
        return t("dropped %{when}", { when: entry.when ?? "" })
      default:
        return t("open")
    }
  }
</script>

<dialog id={prefix} class="history-dialog" aria-labelledby="{prefix}-title" {@attach modal(onclose)}>
  <h2 id="{prefix}-title">
    <History class="icon" aria-hidden="true" />
    {t("History: %{title}", { title: history.title })}
  </h2>

  <div class="stats" id="{prefix}-stats">
    <p class="strength">
      <span id="{prefix}-strength">{t("Strength %{percent}", { percent: history.strength })}</span>
      {#if history.trend.length > 1}
        <svg class="trend" viewBox="0 0 100 30" preserveAspectRatio="none" aria-hidden="true">
          <polyline {points} fill="none" stroke="currentColor" stroke-width="2" vector-effect="non-scaling-stroke" />
        </svg>
      {/if}
    </p>
    <p id="{prefix}-streak">
      {t("Streak %{streak} · Best %{best}", { streak: history.streak, best: history.best_streak })}
    </p>
    <p id="{prefix}-counts">
      {t("%{done} done · %{dropped} dropped · %{missed} missed", {
        done: history.done,
        dropped: history.dropped,
        missed: history.missed,
      })}
      {#if history.rate}
        <span class="muted">· {t("%{percent} done", { percent: history.rate })}</span>
      {/if}
    </p>
    {#if history.lateness !== null}
      <p id="{prefix}-lateness" class="muted">{lateness(history.anchor, history.lateness)}</p>
    {/if}
  </div>

  <ol id="{prefix}-entries">
    {#each history.entries as entry, index (entry.type === "occurrence" ? entry.id : `${entry.type}-${index}`)}
      <li class={entryClass(entry)}>
        {#if entry.type === "occurrence"}
          <button type="button" onclick={() => onopen(entry.id)}>
            {#if entry.state === "done"}
              <CircleCheckBig class="icon" aria-hidden="true" />
            {:else if entry.state === "dropped"}
              <Minus class="icon" aria-hidden="true" />
            {:else}
              <Circle class="icon" aria-hidden="true" />
            {/if}
            <span class="slot">{entry.slot}</span>
            <span class="muted">{resolution(entry)}</span>
          </button>
        {:else if entry.type === "missed"}
          <CircleAlert class="icon" aria-hidden="true" />
          {#if entry.count === 1}
            <span class="slot">{entry.first}</span>
            <span>{t("missed")}</span>
          {:else}
            <span>
              {t("Missed %{count} times, %{first} to %{last}", {
                count: entry.count,
                first: entry.first,
                last: entry.last,
              })}
            </span>
          {/if}
        {:else}
          <Pause class="icon" aria-hidden="true" />
          <span>{nt("Paused, 1 time skipped", "Paused, %{count} times skipped", entry.count)}</span>
        {/if}
      </li>
    {/each}
    {#if history.more}
      <li class="muted">{t("Older entries are not shown.")}</li>
    {/if}
  </ol>

  <div class="footer">
    <button type="button" id="{prefix}-close" onclick={onclose}>{t("Close")}</button>
  </div>
</dialog>

<style>
  .history-dialog {
    width: min(32rem, calc(100vw - 2rem));
    max-height: min(40rem, calc(100vh - 2rem));
    padding: 1.1rem 1.2rem;
    border: 1px solid var(--border);
    border-radius: 12px;
    background: var(--bg);
    color: var(--text);
  }

  .history-dialog[open] {
    display: flex;
    flex-direction: column;
    gap: 0.9rem;
  }

  .history-dialog::backdrop {
    background: color-mix(in srgb, var(--text) 30%, transparent);
  }

  h2 {
    display: flex;
    align-items: center;
    gap: 0.5rem;
    margin: 0;
    font-size: 1rem;
    font-weight: 600;
  }

  h2 :global(.icon) {
    color: var(--accent);
  }

  .stats {
    display: flex;
    flex-direction: column;
    gap: 0.3rem;
    margin: 0;
    padding: 0.7rem 0.9rem;
    border-radius: 10px;
    background: color-mix(in srgb, var(--text) 5%, var(--bg));
  }

  .stats p {
    margin: 0;
  }

  .strength {
    display: flex;
    align-items: center;
    gap: 0.75rem;
    font-size: 1.05rem;
    font-weight: 600;
  }

  .trend {
    width: 8rem;
    height: 1.5rem;
    color: var(--accent);
  }

  .muted {
    color: var(--muted);
  }

  ol {
    flex: 1;
    min-height: 0;
    overflow-y: auto;
    margin: 0;
    padding: 0;
    list-style: none;
  }

  li {
    display: flex;
    align-items: center;
    gap: 0.5rem;
    padding: 0.3rem 0.25rem;
    border-bottom: 1px solid var(--border);
  }

  li button {
    display: flex;
    flex: 1;
    align-items: center;
    gap: 0.5rem;
    padding: 0;
    border: 0;
    background: transparent;
    color: inherit;
    font: inherit;
    text-align: left;
    cursor: pointer;
  }

  li button:is(:hover, :focus-visible) .slot {
    text-decoration: underline;
  }

  .slot {
    min-width: 7rem;
  }

  .is-done :global(.icon) {
    color: var(--accent);
  }

  :is(.is-dropped, .is-missed, .is-paused) {
    color: var(--muted);
  }

  .footer {
    display: flex;
    justify-content: flex-end;
  }
</style>
