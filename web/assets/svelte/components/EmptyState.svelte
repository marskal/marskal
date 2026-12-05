<script lang="ts">
  // What a list shows when it has nothing in it (the LiveView
  // `empty_state`): an icon, a short heading, a line on what would fill it,
  // and any actions that fit. Styled by app.css.
  import type { Snippet } from "svelte"

  type Props = { id?: string; title: string; icon: Snippet; children?: Snippet; actions?: Snippet }

  let { id, title, icon, children, actions }: Props = $props()
</script>

<div {id} class="empty-state">
  <span class="empty-state__icon" aria-hidden="true">{@render icon()}</span>
  <p class="empty-state__title">{title}</p>
  {#if children}<p class="empty-state__hint">{@render children()}</p>{/if}
  {#if actions}<p class="actions empty-state__actions">{@render actions()}</p>{/if}
</div>
