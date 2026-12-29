<script lang="ts">
  // The menu a right-click on a task opens (lib/task_menu.svelte.ts).
  //
  // It is a manual popover: an auto one closes as the right button is let
  // go, where the browser opens menus on the press (macOS, Linux). So
  // closing on a press outside, on Escape, and as focus leaves is done here.
  import { router } from "@inertiajs/svelte"
  import { Flag, FlagOff, Link, Square, SquareCheckBig, SquareOff } from "@lucide/svelte"
  import { untrack } from "svelte"
  import type { Row } from "../components/tasks/rows"
  import { taskMenu, type OpenTaskMenu } from "../lib/task_menu.svelte"
  import { t } from "../lib/text"
  import { toast } from "../lib/toast.svelte"

  const open = $derived(taskMenu.open)
  let menu: HTMLElement | undefined = $state()
  // What had focus before the menu, which gets it back.
  let before: HTMLElement | null = null

  // The task's own address: it opens the task wherever it is by then.
  async function copyLink(row: Row) {
    try {
      await navigator.clipboard.writeText(new URL(`/tasks/${row.id}`, window.location.origin).href)
      toast("info", t("The link to the task was copied."))
    } catch {
      toast("error", t("The link could not be copied. Your browser may be blocking access to the clipboard."))
    }
  }

  function close({ refocus = true } = {}) {
    if (!taskMenu.open) return
    const to = before
    before = null
    taskMenu.open = null
    if (refocus && to?.isConnected) to.focus({ preventScroll: true })
  }

  // Focus is back on the row before the action, which may move the row.
  function choose(action: (row: Row) => void) {
    const row = taskMenu.open?.row
    close()
    if (row) action(row)
  }

  // At the point, or on its other side where it would leave the window.
  function show(node: HTMLElement, { x, y, keyboard }: OpenTaskMenu) {
    if (!node.matches(":popover-open")) {
      before = document.activeElement instanceof HTMLElement ? document.activeElement : null
      node.showPopover()
    }
    const { offsetWidth: width, offsetHeight: height } = node
    const left = x + width > window.innerWidth ? x - width : x
    const top = y + height > window.innerHeight ? y - height : y
    node.style.left = `${Math.max(0, left)}px`
    node.style.top = `${Math.max(0, top)}px`
    const target = keyboard ? node.querySelector<HTMLElement>("[role='menuitem']") : node
    target?.focus({ preventScroll: true })
  }

  $effect(() => {
    const now = open
    const node = menu
    if (now && node) untrack(() => show(node, now))
  })

  $effect(() => {
    if (!open) return
    const outside = (event: Event) => {
      if (!(event.target instanceof Node && menu?.contains(event.target))) close()
    }
    const away = () => close()
    window.addEventListener("pointerdown", outside, true)
    window.addEventListener("scroll", away, true)
    window.addEventListener("resize", away)
    // Another page, not the inspector following the selection.
    const path = window.location.pathname
    const off = router.on("navigate", () => window.location.pathname !== path && close())
    return () => {
      window.removeEventListener("pointerdown", outside, true)
      window.removeEventListener("scroll", away, true)
      window.removeEventListener("resize", away)
      off()
    }
  })

  function onfocusout(event: FocusEvent) {
    // Nothing takes focus when the window loses it; the menu closes then too.
    if (event.relatedTarget instanceof Node && menu?.contains(event.relatedTarget)) return
    close({ refocus: false })
  }

  function onkeydown(event: KeyboardEvent) {
    if (event.key === "Escape" || event.key === "Tab") {
      event.preventDefault()
      return close()
    }
    if (!menu || !["ArrowDown", "ArrowUp", "Home", "End"].includes(event.key)) return
    event.preventDefault()
    const items = Array.from(menu.querySelectorAll<HTMLElement>("[role='menuitem']"))
    const at = items.indexOf(document.activeElement as HTMLElement)
    const next =
      event.key === "Home" || (event.key === "ArrowDown" && at === items.length - 1)
        ? 0
        : event.key === "End" || (event.key === "ArrowUp" && at <= 0)
          ? items.length - 1
          : at + (event.key === "ArrowDown" ? 1 : -1)
    items[next]?.focus()
  }

  // The pointer and the keys share one highlight.
  function onpointermove(event: PointerEvent) {
    const item = event.target instanceof Element ? event.target.closest<HTMLElement>("[role='menuitem']") : null
    if (item && item !== document.activeElement) item.focus({ preventScroll: true })
  }
</script>

{#if open}
  {@const { row, actions } = open}
  <div
    bind:this={menu}
    id="task-menu"
    class="task-menu"
    popover="manual"
    role="menu"
    tabindex="-1"
    aria-label={t("Actions for “%{title}”", { title: row.title })}
    {onkeydown}
    {onfocusout}
    {onpointermove}
    oncontextmenu={(event) => event.preventDefault()}
  >
    <button type="button" role="menuitem" tabindex="-1" onclick={() => choose(copyLink)}>
      <Link class="icon" aria-hidden="true" />
      {t("Copy link")}
    </button>
    <hr />
    <button type="button" role="menuitem" tabindex="-1" onclick={() => choose(actions.check)}>
      {#if row.state === "to_do"}
        <SquareCheckBig class="icon" aria-hidden="true" />
        {t("Mark as done")}
      {:else}
        <Square class="icon" aria-hidden="true" />
        {t("Reopen")}
      {/if}
    </button>
    <button type="button" role="menuitem" tabindex="-1" onclick={() => choose(actions.flag)}>
      {#if row.own_flag}
        <FlagOff class="icon" aria-hidden="true" />
        {t("Remove flag")}
      {:else}
        <Flag class="icon" aria-hidden="true" />
        {t("Flag")}
      {/if}
    </button>
    {#if row.state !== "dropped"}
      <button type="button" role="menuitem" tabindex="-1" onclick={() => choose(actions.drop)}>
        <SquareOff class="icon" aria-hidden="true" />
        {t("Drop")}
      </button>
    {/if}
  </div>
{/if}

<style>
  .task-menu {
    position: fixed;
    inset: auto;
    min-width: 11rem;
    max-width: calc(100vw - 1rem);
    margin: 0;
    padding: 0.3rem;
    border: 1px solid var(--border);
    border-radius: var(--radius);
    background: var(--surface);
    color: var(--text);
    box-shadow: 0 6px 20px var(--shadow);
  }

  .task-menu:focus {
    outline: none;
  }

  button {
    display: flex;
    gap: 0.6rem;
    align-items: center;
    width: 100%;
    padding: 0.4rem 0.6rem;
    border: 0;
    border-radius: calc(var(--radius) - 3px);
    background: transparent;
    color: inherit;
    font: inherit;
    text-align: left;
    cursor: pointer;
  }

  button:focus {
    outline: none;
    background: var(--accent-tint-strong);
  }

  button :global(.icon) {
    flex: none;
    width: 1rem;
    height: 1rem;
    color: var(--muted);
  }

  hr {
    margin: 0.3rem 0;
    border: 0;
    border-top: 1px solid var(--border);
  }

  @media (forced-colors: active) {
    button:focus {
      outline: 2px solid Highlight;
      outline-offset: -2px;
    }
  }
</style>
