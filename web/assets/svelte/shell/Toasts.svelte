<script lang="ts">
  import { page, router } from "@inertiajs/svelte"
  import { CircleAlert, Info, X } from "@lucide/svelte"
  import { t } from "../lib/text"
  import { dismiss, toast, toasts } from "../lib/toast.svelte"

  // The server's flash, as each response brings it. The first page's may
  // fire before this listens, so it is read once here too; toast() drops
  // the repeat.
  function show(flash: Record<string, unknown> | undefined) {
    if (typeof flash?.info === "string") toast("info", flash.info)
    if (typeof flash?.error === "string") toast("error", flash.error)
  }

  show(page.flash as Record<string, unknown> | undefined)
  $effect(() => router.on("flash", (event) => show(event.detail.flash as Record<string, unknown> | undefined)))

  function autoHide(node: HTMLElement, kind: "info" | "error") {
    if (kind !== "info") return
    const id = Number(node.dataset.id)
    let timer = 0
    const start = () => (timer = window.setTimeout(() => dismiss(id), 5000))
    const stop = () => window.clearTimeout(timer)
    node.addEventListener("pointerenter", stop)
    node.addEventListener("focusin", stop)
    node.addEventListener("pointerleave", start)
    node.addEventListener("focusout", start)
    start()
    return { destroy: stop }
  }
</script>

<div id="flash-group" aria-live="polite">
  {#each toasts as item (item.id)}
    <div
      class={["toast", `toast--${item.kind}`]}
      role={item.kind === "error" ? "alert" : "status"}
      data-id={item.id}
      use:autoHide={item.kind}
    >
      {#if item.kind === "info"}<Info class="icon toast__icon" />{:else}<CircleAlert class="icon toast__icon" />{/if}
      <div class="toast__body"><p>{item.message}</p></div>
      <button type="button" class="toast__close" aria-label={t("close")} onclick={() => dismiss(item.id)}>
        <X class="icon" />
      </button>
    </div>
  {/each}
</div>
