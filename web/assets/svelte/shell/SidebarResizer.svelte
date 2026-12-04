<script lang="ts">
  // Drag the handle, or focus it and press the arrow keys, to set the
  // sidebar's width; a double click puts it back. The width is this
  // browser's, kept in localStorage; the root layout applies it before the
  // first paint. The CSS clamps it as the window narrows, too.
  import { t } from "../lib/text"

  const key = "marskal:sidebar-width"
  const root = document.documentElement
  const min = 192
  const max = () => Math.max(min, Math.min(640, window.innerWidth / 2))
  const clamp = (px: number) => Math.round(Math.min(max(), Math.max(min, px)))
  const width = () => document.getElementById("sidebar")?.getBoundingClientRect().width ?? 256

  let el: HTMLDivElement | undefined = $state()
  let now = $state(256)

  function set(px: number) {
    root.style.setProperty("--sidebar-width", `${clamp(px)}px`)
    now = Math.round(width())
  }

  function save() {
    const value = root.style.getPropertyValue("--sidebar-width")
    try {
      if (value) localStorage.setItem(key, String(parseInt(value)))
    } catch {}
  }

  function onpointerdown(event: PointerEvent) {
    if (event.button !== 0 || !el) return
    event.preventDefault()
    el.setPointerCapture(event.pointerId)
    document.body.classList.add("is-resizing-sidebar")
  }

  function onpointermove(event: PointerEvent) {
    if (!el?.hasPointerCapture(event.pointerId)) return
    const left = el.parentElement?.getBoundingClientRect().left ?? 0
    set(event.clientX - left)
  }

  function onlostpointercapture() {
    document.body.classList.remove("is-resizing-sidebar")
    save()
  }

  function onkeydown(event: KeyboardEvent) {
    const steps: Record<string, number> = { ArrowLeft: -16, ArrowRight: 16 }
    if (event.key in steps) set(width() + (steps[event.key] ?? 0))
    else if (event.key === "Home") set(min)
    else if (event.key === "End") set(max())
    else return
    event.preventDefault()
    event.stopPropagation()
    save()
  }

  function ondblclick() {
    root.style.removeProperty("--sidebar-width")
    try {
      localStorage.removeItem(key)
    } catch {}
    now = Math.round(width())
  }

  $effect(() => {
    now = Math.round(width())
  })
</script>

<!-- A separator with a value is focusable and takes keys (WAI-ARIA window splitter). -->
<!-- svelte-ignore a11y_no_noninteractive_element_interactions, a11y_no_noninteractive_tabindex -->
<div
  bind:this={el}
  class="sidebar-resizer"
  role="separator"
  aria-orientation="vertical"
  aria-controls="sidebar"
  aria-label={t("Sidebar width")}
  aria-valuemin={min}
  aria-valuemax={Math.round(max())}
  aria-valuenow={now}
  tabindex="0"
  {onpointerdown}
  {onpointermove}
  {onlostpointercapture}
  {onkeydown}
  {ondblclick}
></div>
