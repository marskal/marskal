<script lang="ts">
  // The Review page (ADR 0026), as MarskalWeb.ReviewLive: the projects due
  // for review, by next review day, then in sidebar order. Each row says
  // its folder, its deferral, and whether it is stalled. Start review
  // opens the first, and each row opens its own: the project with the
  // inspector's review panel, whose Mark reviewed moves it off this list.
  // The list has no Mark reviewed of its own. The Inbox count is a reminder
  // to clear it; it blocks nothing. Props come from
  // MarskalWeb.ReviewPageController and are live.
  import { CircleAlert, CircleCheckBig, Folder, Hourglass } from "@lucide/svelte"
  import { Link } from "@inertiajs/svelte"
  import { isMoved, paths } from "../../lib/shell"
  import { nt, t } from "../../lib/text"

  type Row = {
    id: string
    title: string
    folder: string | null
    deferral: string | null
    stalled: boolean
  }

  let { rows, inbox_count }: { rows: Row[]; inbox_count: number } = $props()

  // The project, marked as opened from Review (ProjectLive's ?review=1),
  // with the inspector on it: its review panel holds Mark reviewed.
  function reviewPath(id: string): string {
    const query = new URLSearchParams({ review: "1", project: id })
    return `${paths.project(id)}?${query}`
  }
</script>

{#snippet link(page: string, href: string, className: string | undefined, label: string, id?: string)}
  {#if isMoved(page)}
    <Link {href} class={className} {id}>{label}</Link>
  {:else}
    <a {href} class={className} {id}>{label}</a>
  {/if}
{/snippet}

<div class="review-head">
  <h1>{t("Review")}</h1>
  {#if rows.length > 0}
    {@render link("project", reviewPath(rows[0].id), "btn btn-primary", t("Start review"), "review-start")}
  {/if}
</div>

{#if inbox_count > 0}
  <p id="review-inbox" class="lede">
    {@render link(
      "inbox",
      paths.inbox(),
      undefined,
      nt(
        "1 item in the Inbox. Clear it before you review?",
        "%{count} items in the Inbox. Clear them before you review?",
        inbox_count,
      ),
    )}
  </p>
{/if}

{#if rows.length === 0}
  <div id="review-empty" class="empty-state">
    <span class="empty-state__icon" aria-hidden="true"><CircleCheckBig class="icon" /></span>
    <p class="empty-state__title">{t("Nothing to review")}</p>
    <p class="empty-state__hint">
      {t("Every project is reviewed. Each comes back here when its next review is due.")}
    </p>
  </div>
{:else}
  <ul id="review-projects" class="review-list">
    {#each rows as row (row.id)}
      <li id={`review-${row.id}`} class="row">
        <div class="main">
          {@render link("project", reviewPath(row.id), "title", row.title)}
          <div class="facts">
            {#if row.folder}
              <span class="fact"><Folder class="icon" /> {row.folder}</span>
            {/if}
            {#if row.deferral}
              <span class="fact"><Hourglass class="icon" /> {row.deferral}</span>
            {/if}
            {#if row.stalled}
              <span class="fact stalled"><CircleAlert class="icon" /> {t("Stalled: no next action")}</span>
            {/if}
          </div>
        </div>
        {@render link("project", reviewPath(row.id), "btn btn-primary btn-soft", t("Review"), `review-${row.id}-open`)}
      </li>
    {/each}
  </ul>
{/if}

<style>
  .review-head {
    display: flex;
    flex-wrap: wrap;
    align-items: center;
    justify-content: space-between;
    gap: 0.5rem 1rem;
  }
  .review-head h1 {
    margin: 0;
  }
  .review-list {
    list-style: none;
    margin: 0;
    padding: 0;
  }
  .row {
    display: flex;
    align-items: center;
    gap: 0.75rem;
    padding: 0.6rem 0;
    border-bottom: 1px solid var(--border);
  }
  .main {
    flex: 1 1 auto;
    min-width: 0;
  }
  .main :global(.title) {
    font-weight: 500;
  }
  .facts {
    display: flex;
    flex-wrap: wrap;
    gap: 0.25rem 0.75rem;
    color: var(--muted);
    font-size: 0.875rem;
  }
  .fact {
    display: inline-flex;
    align-items: center;
    gap: 0.25rem;
  }
  .fact :global(.icon) {
    width: 1rem;
    height: 1rem;
  }
  .stalled {
    color: var(--danger);
  }
</style>
