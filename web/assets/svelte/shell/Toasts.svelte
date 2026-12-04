<script lang="ts">
  import { page } from "@inertiajs/svelte"
  import { CircleAlert, Info, X } from "@lucide/svelte"
  import { t } from "../lib/text"
  import { dismiss, toast, toasts } from "../lib/toast.svelte"

  // The server's flash, once per page it arrives with.
  let seen: unknown = null
  $effect(() => {
    const flash = page.flash as Record<string, unknown> | undefined
    if (!flash || flash === seen) return
    seen = flash
    if (typeof flash.info === "string") toast("info", flash.info)
    if (typeof flash.error === "string") toast("error", flash.error)
  })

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
