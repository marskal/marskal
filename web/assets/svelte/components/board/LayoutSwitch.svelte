<script lang="ts">
  // The List / Board switch beside a page's heading: a project's (ADR 0041)
  // or a tag's (ADR 0044). `id` names it and its two buttons.
  import { Columns3, List } from "@lucide/svelte"
  import { t } from "../../lib/text"
  import type { Layout } from "./sections"

  type Props = { id: string; layout: Layout; onchange: (layout: Layout) => void }

  let { id, layout, onchange }: Props = $props()
</script>

<div {id} class="layout-switch" role="group" aria-label={t("Layout")}>
  <button type="button" id="{id}-list" aria-pressed={layout === "list"} onclick={() => onchange("list")}>
    <List class="icon" aria-hidden="true" />
    <span class="layout-switch__name">{t("List")}</span>
  </button>
  <button type="button" id="{id}-board" aria-pressed={layout === "board"} onclick={() => onchange("board")}>
    <Columns3 class="icon" aria-hidden="true" />
    <span class="layout-switch__name">{t("Board")}</span>
  </button>
</div>

<style>
  .layout-switch {
    display: inline-flex;
    flex: 0 0 auto;
    align-self: center;
    gap: 0.1rem;
    padding: 0.15rem;
    border: 1px solid var(--border);
    border-radius: 8px;
  }

  .layout-switch button {
    display: inline-flex;
    align-items: center;
    gap: 0.3rem;
    height: 1.75rem;
    padding: 0 0.5rem;
    border: 0;
    border-radius: 6px;
    background: transparent;
    color: var(--muted);
    font-size: 0.875rem;
  }

  .layout-switch button:hover {
    color: var(--text);
  }

  .layout-switch button[aria-pressed="true"] {
    background: var(--accent-tint-strong);
    color: var(--accent);
  }

  @media (max-width: 48rem) {
    .layout-switch__name {
      display: none;
    }
  }
</style>
