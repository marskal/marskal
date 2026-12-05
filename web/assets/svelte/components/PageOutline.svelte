<script lang="ts">
  // An outline of folders and projects, or of tags, on a page: a folder's
  // contents, or the tags inside a tag (MarskalWeb.NavOutline.scope/1 and
  // list/1 on FolderLive and TagLive). The rows are the sidebar's
  // (shell/sidebar/NavOutline.svelte), with the folder or tag as the root a
  // drop at the top goes into.
  //
  // The keys (ADR 0031, shell/sidebar/keys.ts) move through its rows,
  // collapse and expand them, and rearrange them. Left at the top, with
  // nothing to collapse, goes to the sidebar.
  import { page } from "@inertiajs/svelte"
  import { binding, moves, type Action } from "../shell/sidebar/keys"
  import { isCollapsed, toggle } from "../shell/sidebar/collapsed.svelte"
  import NavOutline from "../shell/sidebar/NavOutline.svelte"
  import type { Row } from "../shell/sidebar/types"
  import { move } from "../shell/sidebar/writes"
  import type { Current, Inspector, SharedProps } from "../lib/types"

  type Props = { id: string; listId: string; rows: Row[]; rootId: string; label: string; current: Current }

  let { id, listId, rows, rootId, label, current }: Props = $props()

  const shared = $derived(page.props as unknown as SharedProps)
  const inspector = $derived((shared.inspector ?? null) as Inspector)

  let scope: HTMLElement | undefined = $state()
  let prefix: "g" | null = null
  let prefixTimer = 0

  function clearPrefix() {
    window.clearTimeout(prefixTimer)
    prefix = null
  }

  const stops = () => Array.from(scope?.querySelectorAll<HTMLElement>("[data-nav-stop]") ?? [])

  function rowFor(el: HTMLElement): Row | undefined {
    return rows.find((row) => row.type === el.dataset.type && row.id === el.dataset.id)
  }

  function run(name: Action, stop: HTMLElement): boolean {
    const el = stop.closest<HTMLElement>(".nav-row")
    const row = el ? rowFor(el) : undefined

    if (name.startsWith("move-")) {
      const all = stops()
      const index = all.indexOf(stop)
      const next =
        name === "move-prev"
          ? all[index - 1]
          : name === "move-next"
            ? all[index + 1]
            : name === "move-first"
              ? all[0]
              : all[all.length - 1]
      next?.focus()
      return true
    }

    if (name === "collapse" || name === "expand") {
      if (row?.children && (name === "collapse") === !isCollapsed(row)) {
        toggle(row)
        return true
      }
      if (name === "collapse" && (!row || row.depth === 0)) {
        window.dispatchEvent(new CustomEvent("marskal:focus-sidebar"))
        return true
      }
      return false
    }

    const to = moves[name]
    if (!to || !row) return false
    move(listId, row, to)
    return true
  }

  function onkeydown(event: KeyboardEvent) {
    if (document.querySelector("dialog[open]")) return
    if (!(event.target instanceof HTMLElement)) return
    const stop = event.target.closest<HTMLElement>("[data-nav-stop]")
    if (!stop || !scope?.contains(stop)) return

    let name = binding(event, shared.user.keymap)
    const held = prefix
    if (held) {
      clearPrefix()
      if (name === held) name = "move-first"
    }
    if (name === "g") {
      prefix = name
      prefixTimer = window.setTimeout(clearPrefix, 1000)
      event.preventDefault()
      return
    }
    if (!name) return
    if (run(name, stop) || name in moves) event.preventDefault()
  }

  $effect(() => () => clearPrefix())
</script>

<!-- svelte-ignore a11y_no_static_element_interactions -->
<div bind:this={scope} {id} data-nav-scope {onkeydown}>
  <NavOutline id={listId} {rows} {label} {current} {inspector} {rootId} />
</div>
