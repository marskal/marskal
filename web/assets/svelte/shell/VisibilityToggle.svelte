<script lang="ts">
  // Done, Dropped, and Deferred, for this browser only. The server filters
  // by MarskalWeb.Visibility, from the cookie this sets; the page's props
  // reload, and the browser's other tabs follow.
  import { router } from "@inertiajs/svelte"
  import { Hourglass, SquareCheckBig, SquareOff } from "@lucide/svelte"
  import { t } from "../lib/text"
  import type { Visibility } from "../lib/types"

  let { visibility }: { visibility: Visibility[] } = $props()

  // Must match MarskalWeb.Visibility.
  const cookie = "marskal_visibility"
  const year = 60 * 60 * 24 * 365
  const kinds: Visibility[] = ["done", "dropped", "deferred"]

  const channel = new BroadcastChannel(cookie)

  function store(value: string) {
    document.cookie = `${cookie}=${value}; path=/; max-age=${year}; samesite=lax`
  }

  // A new view: everything reloads, as a visit, so the page starts over.
  function show() {
    router.reload()
  }

  function toggle(kind: Visibility) {
    const next = kinds.filter((k) => (k === kind ? !visibility.includes(k) : visibility.includes(k)))
    const value = next.join(",")
    store(value)
    channel.postMessage(value)
    show()
  }

  $effect(() => {
    channel.onmessage = (event: MessageEvent) => {
      if (typeof event.data === "string" && event.data !== visibility.join(",")) show()
    }
    return () => channel.close()
  })

  const labels: Record<Visibility, { label: string; hint: string }> = {
    done: { label: t("Done"), hint: t("Show done tasks and projects") },
    dropped: { label: t("Dropped"), hint: t("Show dropped tasks, projects, folders, and tags") },
    deferred: { label: t("Deferred"), hint: t("Show deferred tasks and projects") },
  }
</script>

<div class="visibility" role="group" aria-labelledby="visibility-label">
  <span id="visibility-label" class="visibility__label">{t("Show")}</span>
  {#each kinds as kind (kind)}
    <button type="button" aria-pressed={visibility.includes(kind)} title={labels[kind].hint} onclick={() => toggle(kind)}>
      {#if kind === "done"}<SquareCheckBig class="icon" />{:else if kind === "dropped"}<SquareOff class="icon" />{:else}<Hourglass class="icon" />{/if}
      <span class="visibility__name">{labels[kind].label}</span>
    </button>
  {/each}
</div>
