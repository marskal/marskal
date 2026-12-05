<script lang="ts">
  // A task's or project's URL as a link that opens in a new tab (ADR 0022).
  // MarskalWeb.UrlLink.link/1; the server says whether the URL is safe.
  import { ExternalLink } from "@lucide/svelte"
  import { t } from "../../lib/text"

  let { url, safe, text = false }: { url: string | null; safe: boolean; text?: boolean } = $props()
</script>

{#if safe && url}
  <a
    href={url}
    class="url-link"
    target="_blank"
    rel="noopener noreferrer"
    title={url}
    aria-label={text ? undefined : t("Open link")}
  >
    <ExternalLink class="icon" aria-hidden="true" />
    {#if text}<span class="text">{url}</span>{/if}
  </a>
{/if}

<style>
  .url-link {
    display: inline-flex;
    align-items: center;
    gap: 0.3rem;
    min-width: 0;
    max-width: 100%;
    color: var(--accent);
    vertical-align: middle;
  }

  .url-link :global(.icon) {
    flex: none;
    width: 0.95rem;
    height: 0.95rem;
  }

  .text {
    overflow: hidden;
    text-overflow: ellipsis;
    white-space: nowrap;
  }
</style>
