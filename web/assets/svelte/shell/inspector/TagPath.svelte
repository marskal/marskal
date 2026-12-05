<script lang="ts">
  // A tag's path as segments with a › between them, never one joined
  // string, so a name holding / or : stays one segment (ADR 0005).
  // MarskalWeb.TagComponents.path/1.
  let { path }: { path: string[] } = $props()
</script>

<span class="tag-path">
  {#each path.slice(0, -1) as segment, index (index)}
    <span class="ancestor">{segment}</span>
    <span class="sep" aria-hidden="true">›</span>
  {/each}
  <span class="name">{path.at(-1)}</span>
</span>

<style>
  .tag-path {
    display: inline-flex;
    flex-wrap: wrap;
    align-items: baseline;
    gap: 0 0.3em;
    min-width: 0;
  }

  .sep,
  .ancestor {
    color: var(--muted);
  }
</style>
