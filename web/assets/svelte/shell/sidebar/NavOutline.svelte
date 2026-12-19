<script lang="ts">
  // One outline of folders and projects, or of tags: flat, with a depth on
  // each row. A folder takes folders and projects, a tag takes tags, and a
  // project takes nothing. Rows move by drag and drop
  // here, and by the outline keys in Sidebar.svelte.
  import { combine } from "@atlaskit/pragmatic-drag-and-drop/combine"
  import { draggable, dropTargetForElements, monitorForElements } from "@atlaskit/pragmatic-drag-and-drop/element/adapter"
  import {
    attachInstruction,
    extractInstruction,
    type Instruction,
    type ItemMode,
  } from "@atlaskit/pragmatic-drag-and-drop-hitbox/tree-item"
  import { router } from "@inertiajs/svelte"
  import {
    ChevronRight,
    Circle,
    CircleCheckBig,
    CircleDashed,
    CircleOff,
    Folder,
    Tag,
  } from "@lucide/svelte"
  import type { Attachment } from "svelte/attachments"
  import { draggedOf, dragData } from "../../lib/drag"
  import { closeInspector, inspect, paths } from "../../lib/shell"
  import { t } from "../../lib/text"
  import type { Current, Inspector } from "../../lib/types"
  import { isCollapsed, toggle, visible } from "./collapsed.svelte"
  import { placeFor, placeOf, within } from "./place"
  import type { Row } from "./types"
  import { place, refocus } from "./writes"

  let {
    id,
    rows,
    label,
    current,
    inspector,
    rootId = null,
  }: {
    id: string
    rows: Row[]
    label: string
    current: Current
    inspector: Inspector
    /** The folder or tag the top rows are in, on its page; nil in the sidebar. */
    rootId?: string | null
  } = $props()

  const shown = $derived(visible(rows))
  const indexOf = $derived(new Map(rows.map((row, index) => [row.id, index])))

  let dragging: string | null = $state(null)
  let indicator: { id: string; instruction: Instruction } | null = $state(null)

  // The dragged row's subtree fades with it.
  const fading = $derived.by(() => {
    const from = dragging === null ? undefined : indexOf.get(dragging)
    if (from === undefined) return new Set<string>()
    const ids = new Set([rows[from]!.id])
    for (let i = from + 1; i < rows.length && rows[i]!.depth > rows[from]!.depth; i++) ids.add(rows[i]!.id)
    return ids
  })

  // The record's page, with the inspector open on it.
  function path(row: Row) {
    if (row.type === "project") return paths.project(row.id)
    if (row.type === "folder") return paths.folder(row.id)
    return paths.tag(row.id)
  }
  const href = (row: Row) => `${path(row)}?${row.type}=${encodeURIComponent(row.id)}`

  const narrow = window.matchMedia("(max-width: 64rem)")

  // A record link opens the inspector with its page only when there is
  // room for three panes. On that page already, it only moves the inspector.
  function open(event: MouseEvent, row: Row) {
    if (event.button !== 0 || event.metaKey || event.ctrlKey || event.shiftKey || event.altKey) return
    event.preventDefault()
    if (current.id === row.id) {
      if (!narrow.matches) inspect(row.type, row.id)
      else if (inspector) closeInspector()
      return
    }
    const to = narrow.matches ? path(row) : href(row)
    router.visit(to)
  }

  // Rows are indented this much per level; the CSS uses the same.
  const indentPx = () => parseFloat(getComputedStyle(document.documentElement).fontSize) * 1.25

  // An expanded row's lower half means its first child; the last of a
  // group can also be dropped below at a shallower level.
  function modeOf(row: Row, index: number): ItemMode {
    if (row.children && !isCollapsed(row)) return "expanded"
    const next = shown[index + 1]
    return !next || next.depth < row.depth ? "last-in-group" : "standard"
  }

  function dnd(row: Row, mode: ItemMode): Attachment<HTMLElement> {
    return (element) =>
      combine(
        draggable({
          element,
          dragHandle: element.querySelector<HTMLElement>(":scope > a") ?? undefined,
          getInitialData: () => dragData({ kind: "nav", type: row.type, id: row.id, from: id }),
          onDragStart: () => (dragging = row.id),
          onDrop: () => (dragging = null),
        }),
        dropTargetForElements({
          element,
          // Within this outline, not onto itself or into its own subtree.
          canDrop: ({ source }) => {
            const dragged = draggedOf(source.data, "nav")
            if (dragged?.from !== id) return false
            const from = indexOf.get(dragged.id)
            const to = indexOf.get(row.id)
            return from !== undefined && to !== undefined && !within(rows, to, from)
          },
          getData: ({ input, element }) =>
            attachInstruction(
              { id: row.id },
              {
                input,
                element,
                currentLevel: row.depth,
                indentPerLevel: indentPx(),
                mode,
                // A project holds nothing.
                block: row.type === "project" ? ["make-child"] : [],
              },
            ),
          onDrag: ({ self }) => {
            const instruction = extractInstruction(self.data)
            indicator = instruction ? { id: row.id, instruction } : null
          },
          onDragLeave: () => {
            if (indicator?.id === row.id) indicator = null
          },
          onDrop: () => (indicator = null),
        }),
      )
  }

  $effect(() =>
    monitorForElements({
      canMonitor: ({ source }) => draggedOf(source.data, "nav")?.from === id,
      onDrop: ({ source, location }) => {
        const target = location.current.dropTargets[0]
        const nav = draggedOf(source.data, "nav")
        const from = nav ? indexOf.get(nav.id) : undefined
        const to = typeof target?.data.id === "string" ? indexOf.get(target.data.id) : undefined
        const instruction = target && extractInstruction(target.data)
        if (from === undefined || to === undefined || !instruction) return
        const dragged = rows[from]!
        const next = placeFor(rows, to, instruction, dragged.id, rootId)
        if (!next) return
        const now = placeOf(rows, from, rootId)
        if (next.parent_id === now.parent_id && next.after?.id === now.after?.id) return
        place(id, dragged, next)
      },
    }),
  )

  const selected = (row: Row) => inspector?.type === row.type && inspector.id === row.id

  // A moved row was put back in the DOM, which drops focus: once the
  // server's rows are in, it gets it back.
  let list: HTMLElement | undefined = $state()
  $effect(() => {
    void rows
    if (list) refocus(list)
  })
</script>

<ul bind:this={list} {id} class="nav-outline nav-tree" aria-label={label}>
  {#each shown as row, index (`${row.type}:${row.id}`)}
    {@const drop = indicator?.id === row.id ? indicator.instruction : null}
    <li
      class={["nav-row", row.tone && `is-${row.tone}`, fading.has(row.id) && "is-drag-ghost"]}
      style:--depth={row.depth > 0 ? row.depth : null}
      style:--shift={drop?.type === "reparent" ? drop.currentLevel - drop.desiredLevel : null}
      data-type={row.type}
      data-id={row.id}
      data-depth={row.depth}
      data-container={row.type !== "project" ? "" : undefined}
      data-drop={drop?.type}
      {@attach dnd(row, modeOf(row, index))}
    >
      {#if row.children}
        <button
          type="button"
          class="nav-toggle"
          aria-expanded={!isCollapsed(row)}
          aria-label={t("Contents of %{name}", { name: row.label })}
          onclick={() => toggle(row)}
        >
          <ChevronRight class="icon" />
        </button>
      {/if}
      <a
        href={href(row)}
        data-opens-inspector
        class={["inspect-row", current.id === row.id && "is-current", selected(row) && "is-selected"]}
        aria-current={current.id === row.id ? "page" : undefined}
        data-nav-stop
        draggable="false"
        onclick={(event) => open(event, row)}
      >
        {#if row.type === "folder"}
          <Folder class="icon" />
        {:else if row.type === "tag"}
          <Tag class="icon" />
        {:else if row.tone === "done"}
          <CircleCheckBig class="icon" />
        {:else if row.tone === "dropped"}
          <CircleOff class="icon" />
        {:else if row.tone === "deferred"}
          <CircleDashed class="icon" />
        {:else}
          <Circle class="icon" />
        {/if}
        <span class="nav-label" title={row.label}>{row.label}</span>
      </a>
    </li>
  {/each}
</ul>

<style>
  /* A long press on a row drags it; iOS would open the link's preview
     instead. */
  .nav-row > a {
    -webkit-touch-callout: none;
  }

  /* Where a drop lands: a line above or below the row, indented one level
     for a child, or out by --shift levels below the last of a group. */
  .nav-row[data-drop]::after {
    content: "";
    position: absolute;
    right: 0;
    left: 0;
    height: 2px;
    background: var(--accent);
    pointer-events: none;
  }

  .nav-row[data-drop="reorder-above"]::after {
    top: -1px;
  }

  .nav-row[data-drop="reorder-below"]::after,
  .nav-row[data-drop="make-child"]::after,
  .nav-row[data-drop="reparent"]::after {
    bottom: -1px;
  }

  .nav-row[data-drop="make-child"]::after {
    left: 1.25rem;
  }

  .nav-row[data-drop="reparent"]::after {
    left: calc(var(--shift, 0) * -1.25rem);
  }
</style>
