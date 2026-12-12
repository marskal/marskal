<script lang="ts">
  // A tab left open across a deploy keeps the stylesheets and script it
  // loaded, while the server answers with new props. Every answer carries
  // the server's `assets` digest (MarskalWeb.InertiaShared); when it
  // differs from the one this page loaded with, this says so, as LiveView's
  // banner does (MarskalWeb.StaticChanged, assets/js/app.ts).
  //
  // The tab reloads by itself a few seconds after it goes to the
  // background, unless that would lose something: an open dialog, a request
  // still on its way, a new task being typed, or a field with focus, whose
  // text may not be saved yet. It never reloads while in view.
  import { page } from "@inertiajs/svelte"
  import { untrack } from "svelte"
  import { drafting } from "../lib/draft.svelte"
  import { busy } from "../lib/live"
  import { t } from "../lib/text"

  const loaded = untrack(() => page.props.assets as string | undefined)
  const updated = $derived(loaded !== undefined && page.props.assets !== undefined && page.props.assets !== loaded)

  const settle = 5000

  function unsaved(): boolean {
    if (document.querySelector("dialog[open]") || busy() || drafting.draft) return true
    const active = document.activeElement
    return active instanceof HTMLTextAreaElement || (active instanceof HTMLInputElement && active.type !== "checkbox")
  }

  $effect(() => {
    if (!updated) return
    let pending = 0
    const onVisibility = () => {
      window.clearTimeout(pending)
      // Back in view: never reload under the user's eyes.
      if (!document.hidden) return
      pending = window.setTimeout(() => {
        if (document.hidden && !unsaved()) window.location.reload()
      }, settle)
    }
    onVisibility()
    document.addEventListener("visibilitychange", onVisibility)
    return () => {
      window.clearTimeout(pending)
      document.removeEventListener("visibilitychange", onVisibility)
    }
  })
</script>

{#if updated}
  <div class="app-updated" role="status">
    <span>{t("Marskal has been updated. Reload to use the new version.")}</span>
    <button type="button" class="btn-primary" onclick={() => window.location.reload()}>{t("Reload")}</button>
  </div>
{/if}
