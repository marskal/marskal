<script lang="ts">
  // What a task shows below its title, on a row and on a board card: its
  // marks (flag, repeat, inbox, unavailable, deferred, planned, due) and its
  // tags.
  import { AlarmClock, Calendar, Flag, Hourglass, Repeat } from "@lucide/svelte"
  import { paths } from "../../lib/shell"
  import { t } from "../../lib/text"
  import TagPath from "../../shell/inspector/TagPath.svelte"
  import type { Row } from "./rows"

  let { row, markInbox = false }: { row: Row; markInbox?: boolean } = $props()

  const flagLabel = $derived(row.own_flag ? t("Flagged") : t("Flagged by its project"))
  const inheritedHint = t("From the task or project above")
  const deferredTitle = $derived(
    row.deferred?.until ? t("Deferred until %{when}", { when: row.deferred.until }) : t("Deferred"),
  )
  const plannedTitle = $derived.by(() => {
    if (!row.planned) return ""
    const what = t("Planned %{when}", { when: row.planned.text })
    return row.planned.inherited ? `${what}. ${inheritedHint}` : what
  })
  const dueTitle = $derived.by(() => {
    if (!row.due) return ""
    const what = t("Due %{when}", { when: row.due.text })
    return row.due.inherited ? `${what}. ${inheritedHint}` : what
  })
  const hasMarks = $derived(
    (markInbox && row.inbox) ||
      row.planned !== null ||
      row.due !== null ||
      row.unavailable ||
      row.deferred !== null ||
      row.repeating ||
      row.flagged,
  )

  function tagTitle(tag: Row["tags"][number]) {
    return [
      tag.path.join(" › "),
      tag.inherited && t("from the project"),
      tag.state === "on_hold" && t("on hold"),
      tag.state === "dropped" && t("dropped"),
    ]
      .filter(Boolean)
      .join(" · ")
  }
</script>

<div class="meta">
  {#if hasMarks}
    <span class="marks">
      {#if row.flagged}
        <span class="mark mark--flag" title={flagLabel}><Flag class="icon" aria-label={flagLabel} /></span>
      {/if}
      {#if row.repeating}
        <span class="mark mark--repeat" title={t("Repeats")}><Repeat class="icon" aria-label={t("Repeats")} /></span>
      {/if}
      {#if markInbox && row.inbox}
        <span class="mark mark--inbox">{t("Inbox")}</span>
      {/if}
      {#if row.unavailable}
        <span class="mark mark--unavailable">{t("Unavailable")}</span>
      {/if}
      {#if row.deferred}
        <span class="mark mark--date mark--deferred" title={deferredTitle}>
          <Hourglass class="icon date-icon" aria-hidden="true" />
          <span class="sr-only">{deferredTitle}</span>
          {#if row.deferred.until}<span aria-hidden="true">{row.deferred.until}</span>{/if}
        </span>
      {/if}
      {#if row.planned}
        <span
          class={[
            "mark mark--date mark--planned",
            row.planned.today && "mark--today",
            row.planned.inherited && "mark--inherited",
          ]}
          title={plannedTitle}
        >
          <Calendar class="icon date-icon" aria-hidden="true" />
          <span class="sr-only">{t("Planned")}</span>
          {row.planned.text}
        </span>
      {/if}
      {#if row.due}
        <span
          class={[
            "mark mark--date mark--due",
            row.due.overdue && "mark--overdue",
            row.due.inherited && "mark--inherited",
          ]}
          title={dueTitle}
        >
          <AlarmClock class="icon date-icon" aria-hidden="true" />
          <span class="sr-only">{t("Due")}</span>
          {row.due.text}
        </span>
      {/if}
    </span>
  {/if}
  {#if row.tags.length > 0}
    <ul class="tag-chips">
      {#each row.tags as tag (tag.id)}
        <li class={[tag.inherited && "is-inherited", `is-${tag.state}`]}>
          <a href={paths.tag(tag.id)} title={tagTitle(tag)} data-tag-id={tag.id}><TagPath path={tag.path} /></a>
        </li>
      {/each}
    </ul>
  {/if}
</div>

<style>
  .meta {
    display: flex;
    flex-wrap: wrap;
    align-items: center;
    gap: 0.3rem;
    margin-top: 0.3rem;
  }

  .meta:not(:has(*)) {
    display: none;
  }

  .marks {
    display: inline-flex;
    flex-wrap: wrap;
    gap: 0.3rem;
    font-size: 0.8rem;
    color: var(--muted);
  }

  .mark {
    padding: 0 0.4rem;
    border: 1px solid var(--border);
    border-radius: 4px;
  }

  .mark--repeat,
  .mark--flag {
    display: inline-flex;
    align-items: center;
    padding: 0;
    border: 0;
    color: var(--muted);
  }

  .mark--flag {
    color: var(--flag);
  }

  .mark--overdue {
    border-color: currentColor;
    color: var(--danger);
  }

  /* A date: its icon and when, with the date's name for screen readers. */
  .mark--date {
    display: inline-flex;
    align-items: center;
    gap: 0.25rem;
  }

  .mark--date :global(.icon) {
    width: 0.9em;
    height: 0.9em;
  }

  .mark--today {
    border-color: currentColor;
    color: var(--accent);
  }

  .mark--inherited {
    border-style: dashed;
  }

  /* The tags, as chips. */
  .tag-chips {
    display: flex;
    flex-wrap: wrap;
    gap: 0.3rem;
    margin: 0;
    padding: 0;
    list-style: none;
    font-size: 0.8rem;
  }

  .tag-chips a {
    display: inline-flex;
    padding: 0.05rem 0.5rem;
    border: 1px solid var(--border);
    border-radius: 999px;
    background: var(--bg);
    color: var(--text);
    text-decoration: none;
  }

  .tag-chips a:is(:hover, :focus-visible) {
    border-color: var(--accent);
  }

  .tag-chips .is-inherited a {
    border-style: dashed;
    background: transparent;
  }

  .tag-chips :is(.is-on_hold, .is-dropped) a {
    color: var(--muted);
  }

</style>
