<script lang="ts">
  // A task list, flat or as an outline, for every page that lists tasks.
  //
  // - Rows come from the page's `tasks` prop (MarskalWeb.TaskProps), in
  //   list order; depth and collapse are worked out here.
  // - A row resolved on this page, or elsewhere while it shows, stays until
  //   the user leaves it, so a slip can be undone in place
  //   (MarskalWeb.TaskList); a change of what is shown (done, dropped,
  //   deferred) starts over.
  // - The list keys (ADR 0031, lib/keymap.ts) work on the focused row: move,
  //   collapse, indent and reorder in an outline, check, drop, flag, add a
  //   task inline (an outline) or in the add field, and open the inspector.
  //   The selected row follows the keys, and the inspector follows it when
  //   they pause.
  // - Rows drag (Pragmatic drag and drop) in an outline, to another place
  //   or level (ADR 0009), or into a list the page says trades with it
  //   (`accepts`, a project's headings).
  // - With `pageSize`, the list shows that many rows, and Show more the
  //   next ones; it loads by itself as it scrolls into view.
  //
  // Writes are the page's (writes.ts), shown at once on the `tasks` prop.
  import { combine } from "@atlaskit/pragmatic-drag-and-drop/combine"
  import { draggable, dropTargetForElements, monitorForElements } from "@atlaskit/pragmatic-drag-and-drop/element/adapter"
  import {
    attachInstruction,
    extractInstruction,
    type Instruction,
    type ItemMode,
  } from "@atlaskit/pragmatic-drag-and-drop-hitbox/tree-item"
  import { page } from "@inertiajs/svelte"
  import type { Snippet } from "svelte"
  import { tick, untrack } from "svelte"
  import type { Attachment } from "svelte/attachments"
  import { SvelteMap } from "svelte/reactivity"
  import { draggedOf, dragData } from "../../lib/drag"
  import { endDraft, startDraft, type Draft, type DraftPlace } from "../../lib/draft.svelte"
  import { binding, focusNew, outlineOnly, sequences, sequenceWait, typing, type Action, type Keymap, type Prefix } from "../../lib/keymap"
  import { inspect } from "../../lib/shell"
  import { openTaskMenu } from "../../lib/task_menu.svelte"
  import { t } from "../../lib/text"
  import { toast } from "../../lib/toast.svelte"
  import type { SharedProps } from "../../lib/types"
  import { uuidv7 } from "../../lib/uuidv7"
  import { collapsed, toggleCollapsed } from "./collapsed.svelte"
  import { belowResolved, lingering, resolvedRow } from "./kept"
  import NewRow from "./NewRow.svelte"
  import {
    draftRow,
    keepResolved,
    shape,
    siblingGroups,
    subtree,
    uncollapsed,
    windowed,
    within,
    type Mode,
    type NewPlace,
    type Place,
    type Row,
    type State,
  } from "./rows"
  import TaskRow from "./TaskRow.svelte"
  import type { TaskWrites } from "./writes"

  type Props = {
    id: string
    tasks: Row[]
    mode: Mode
    writes: TaskWrites
    /** Where a new task goes, which the inspector shows while it is typed. */
    place: DraftPlace
    markInbox?: boolean
    pageSize?: number | null
    /** Shown when there are no tasks. */
    empty?: Snippet
    /** Bindable: how many rows are on screen, rows kept after resolving included. */
    count?: number
    /** A project's section the list shows (null: the backlog), where new tasks go (ADR 0041). */
    section?: string | null
    /** Up from the first row or Down from the last: true if the page moved focus on. */
    onedge?: (direction: "up" | "down") => boolean
    /**
     * Whether a row dragged from the list with this element id drops here
     * too: the other headings of a project (ADR 0041). Only this list's own
     * rows otherwise.
     */
    accepts?: (from: string) => boolean
    /** Alt-Up on the first root or Alt-Down on the last: true if the page moved it on. */
    oncross?: (row: Row, direction: "up" | "down") => boolean
  }

  let {
    id,
    tasks,
    mode,
    writes,
    place,
    markInbox = false,
    pageSize = null,
    empty,
    count = $bindable(0),
    section,
    onedge,
    accepts,
    oncross,
  }: Props = $props()

  const shared = $derived(page.props as unknown as SharedProps)
  const keymap: Keymap = $derived(shared.user.keymap)
  const outline = $derived(mode === "outline")
  const nested = $derived(mode !== "flat")

  // Where the inspector is a sheet over the list, not a pane beside it.
  // Must match shell/Shell.svelte.
  const narrow = window.matchMedia("(max-width: 64rem)")

  let list: HTMLUListElement | undefined = $state()

  // --- Rows ------------------------------------------------------------------

  // Rows resolved while the list shows, by id, with their latest state;
  // `previous` is what was on screen last time.
  const kept = new SvelteMap<string, Row>()
  let previous: Row[] = []
  // Rows that left in the last update, not resolved here, and what was on
  // screen before it, to put back the ones resolved elsewhere where they
  // were.
  let vanished: { ids: string[]; shown: Row[] } | null = null
  let restoreFrom: Row[] | null = null
  // Ids already asked about, so a row that left for good is asked once.
  const asked = new Set<string>()
  const rows = $derived.by(() => {
    const shown = restoreFrom ?? previous
    restoreFrom = null
    const freshIds = new Set(tasks.map((row) => row.id))
    const gone = shown
      .filter((row) => !freshIds.has(row.id) && !kept.has(row.id) && !asked.has(row.id))
      .map((row) => row.id)
    if (gone.length) vanished = { ids: gone, shown }
    const merged = keepResolved(shown, tasks, kept)
    previous = merged
    return merged
  })

  // A row that left in an update was resolved elsewhere, or moved, or
  // deleted; only the server can tell (MarskalWeb.TaskListController). The
  // resolved ones come back, after the row each followed.
  let generation = 0
  $effect(() => {
    void rows
    const question = vanished
    vanished = null
    if (!question) return
    for (const id of question.ids) asked.add(id)
    const at = generation
    lingering(question.ids, mode).then((back) => {
      if (at !== generation || back.length === 0) return
      for (const row of back) if (!kept.has(row.id)) kept.set(row.id, row)
      restoreFrom = question.shown
    })
  })

  // A change of what is shown is a new view: kept rows start over, and so
  // does the window.
  let shownKinds = untrack(() => shared.visibility.join(","))
  $effect(() => {
    const kinds = shared.visibility.join(",")
    if (kinds === shownKinds) return
    shownKinds = kinds
    generation++
    asked.clear()
    kept.clear()
    previous = []
    restoreFrom = null
    pages = 1
  })

  // What the page reads of the rows on screen, kept ones too.
  $effect(() => {
    count = rows.length
  })

  // A resolved row's subtasks are resolved along with it, and stay too.
  function keep(row: Row, state: State) {
    for (const below of subtree(rows, row.id))
      if (below.id !== row.id) kept.set(below.id, belowResolved(kept.get(below.id) ?? below, state))
    kept.set(row.id, resolvedRow(row, state))
  }

  // Kept rows are copies, so each update of the list fetches them afresh:
  // an edit in the inspector, or marks a resolve takes away, show on them
  // too (MarskalWeb.TaskList reloads them the same way).
  let refreshes = 0
  $effect(() => {
    void tasks
    const ids = untrack(() => [...kept.keys()])
    if (ids.length === 0) return
    const at = generation
    const call = ++refreshes
    lingering(ids, mode).then((fresh) => {
      if (at !== generation || call !== refreshes) return
      for (const row of fresh) if (kept.has(row.id)) kept.set(row.id, row)
    })
  })

  // A task resolved in the inspector stays too.
  $effect(() => {
    const onState = (event: Event) => {
      const { id: taskId, state } = (event as CustomEvent<{ id: string; state: State }>).detail
      const row = rows.find((other) => other.id === taskId)
      if (row) keep(row, state)
    }
    window.addEventListener("marskal:task-state", onState)
    return () => window.removeEventListener("marskal:task-state", onState)
  })

  // Collapsed rows are kept per browser (collapsed.svelte.ts).
  const toggle = (row: Row) => toggleCollapsed(row.id)

  const shaped = $derived(shape(rows, mode))
  const visible = $derived(nested ? uncollapsed(shaped, collapsed) : shaped)

  let pages = $state(1)
  const shown = $derived(windowed(visible, pageSize === null ? null : pageSize * pages))
  const disclosures = $derived(nested && shown.rows.some((item) => item.children))
  const byId = $derived(new Map(rows.map((row) => [row.id, row])))
  const siblings = $derived(siblingGroups(rows))

  // --- Selection -------------------------------------------------------------

  // The row the keys moved to shows as selected at once; the inspector
  // follows when they pause.
  const inspected = $derived(shared.inspector?.type === "task" ? shared.inspector.id : null)
  let pending: string | null = $state(null)
  const selected = $derived(pending ?? inspected)
  let selectTimer = 0

  $effect(() => {
    if (inspected !== null && inspected === untrack(() => pending)) pending = null
  })

  function rowEl(taskId: string) {
    return document.getElementById(`task-${taskId}`)
  }

  function focusRow(taskId: string) {
    rowEl(taskId)?.querySelector<HTMLElement>("button.select")?.focus()
  }

  // Where the inspector is a pane, the focused row is the selected one;
  // where it is a sheet, the keys only move focus.
  function select(taskId: string) {
    if (narrow.matches) return
    pending = taskId
    clearTimeout(selectTimer)
    selectTimer = window.setTimeout(() => inspect("task", taskId, { replace: true }), 150)
  }

  // Enter opens the row in the inspector and, beside the list, moves focus
  // there to edit. A sheet takes focus as it opens.
  function open(taskId: string) {
    clearTimeout(selectTimer)
    pending = narrow.matches ? null : taskId
    inspect("task", taskId, { replace: !narrow.matches })
    if (!narrow.matches) document.querySelector<HTMLElement>(".app-inspector")?.focus()
  }

  // A click on the title selects the row, and focus stays on the list so
  // the keys go on from there.
  function onselect(row: Row) {
    clearTimeout(selectTimer)
    pending = narrow.matches ? null : row.id
    inspect("task", row.id)
  }

  function onclick(event: MouseEvent) {
    if (narrow.matches || !(event.target instanceof Element)) return
    if (event.target.closest("a, input, textarea, select, button:not(.select)")) return
    const row = event.target.closest<HTMLElement>(".task-row")
    if (row && list?.contains(row)) row.querySelector<HTMLElement>("button.select")?.focus({ preventScroll: true })
  }

  // --- Row actions -----------------------------------------------------------

  function check(row: Row) {
    const state: State = row.state === "to_do" ? "done" : "to_do"
    keep(row, state)
    writes.setState(row, state)
  }

  async function drop(row: Row) {
    if (row.state === "dropped") return
    keep(row, "dropped")
    const result = await writes.setState(row, "dropped")
    if (result.ok) toast("info", t("Dropped “%{title}”.", { title: row.title }))
  }

  function flag(row: Row) {
    writes.setFlag(row, !row.own_flag)
  }

  function neighbors(row: Row) {
    const group = siblings.get(row.id) ?? []
    const index = group.findIndex((node) => node.row.id === row.id)
    return { group, index, above: group[index - 1], below: group[index + 1] }
  }

  // A row moved keeps focus; a moved element may lose it.
  function move(row: Row, to: Place, failure?: string) {
    const { above } = neighbors(row)
    if (to.parent_id === row.parent_id && to.after_id === (above?.row.id ?? null)) return
    if (to.parent_id) collapsed.delete(to.parent_id)
    const focused = document.activeElement?.closest(".task-row") === rowEl(row.id)
    writes.place(row, to, failure)
    if (focused) keepFocus(row.id)
  }

  // A row the DOM moves loses focus; it gets it back once the rows are
  // redrawn, as the move shows and again as the answer arrives.
  let refocus: string | null = $state(null)
  let refocusTimer = 0

  function keepFocus(taskId: string) {
    refocus = taskId
    clearTimeout(refocusTimer)
    refocusTimer = window.setTimeout(() => (refocus = null), 2000)
  }

  $effect(() => {
    void shown
    const taskId = refocus
    if (!taskId) return
    tick().then(() => {
      // Only focus lost to the move: the user may have gone on elsewhere.
      const active = document.activeElement
      if (active === null || active === document.body) focusRow(taskId)
    })
  })

  // The moves of Marskal.Tasks' indent_task, outdent_task, move_task_up,
  // and move_task_down, worked out here to show at once.
  const keyMoveFailed = () => t("Could not move that task.")
  function indent(row: Row) {
    const { above } = neighbors(row)
    if (above) move(row, { parent_id: above.row.id, after_id: above.children.at(-1)?.row.id ?? null }, keyMoveFailed())
  }

  function outdent(row: Row) {
    const parent = row.parent_id ? byId.get(row.parent_id) : undefined
    if (parent) move(row, { parent_id: parent.parent_id, after_id: parent.id }, keyMoveFailed())
  }

  function moveUp(row: Row) {
    const { group, index } = neighbors(row)
    if (index > 0) move(row, { parent_id: row.parent_id, after_id: group[index - 2]?.row.id ?? null }, keyMoveFailed())
    else if (!row.parent_id) oncross?.(row, "up")
  }

  function moveDown(row: Row) {
    const { below } = neighbors(row)
    if (below) move(row, { parent_id: row.parent_id, after_id: below.row.id }, keyMoveFailed())
    else if (!row.parent_id) oncross?.(row, "down")
  }

  function oncontextmenu(event: MouseEvent) {
    openTaskMenu(event, (id) => byId.get(id), { check, flag, drop })
  }

  // --- Keys (ADR 0031) -------------------------------------------------------

  let prefix: Prefix | null = null
  let prefixTimer = 0

  function clearPrefix() {
    clearTimeout(prefixTimer)
    prefix = null
  }

  function rowEls(): HTMLElement[] {
    return list ? Array.from(list.querySelectorAll<HTMLElement>(":scope > .task-row")) : []
  }

  // Indent and reorder belong to an outline. Collapse only when the row
  // can change: Left closes an open row, Right opens a closed one.
  function allowed(name: Action, el: HTMLElement): boolean {
    if (outlineOnly.includes(name) && !outline) return false
    if (name !== "collapse" && name !== "expand") return true
    const button = el.querySelector(".disclosure button")
    if (!button) return false
    const expanded = button.getAttribute("aria-expanded") === "true"
    return name === "collapse" ? expanded : !expanded
  }

  function moveFocus(name: Action, el: HTMLElement) {
    const els = rowEls()
    const index = els.indexOf(el)
    const target =
      name === "move-prev"
        ? els[index - 1]
        : name === "move-next"
          ? els[index + 1]
          : name === "move-first"
            ? els[0]
            : els[els.length - 1]
    if (target && target !== el) {
      target.querySelector<HTMLElement>("button.select")?.focus()
      if (target.dataset.inspectId) select(target.dataset.inspectId)
      return
    }
    if (!target && name === "move-prev" && onedge?.("up")) return
    if (!target && name === "move-next" && !shown.more && onedge?.("down")) return
    // Down at the last row loads the next page and steps into it. End
    // stays put: a long list does not load the rest to jump to the end.
    if (name === "move-next" && shown.more) {
      pages++
      tick().then(() => {
        const next = rowEls()[index + 1]
        next?.querySelector<HTMLElement>("button.select")?.focus()
        if (next?.dataset.inspectId) select(next.dataset.inspectId)
      })
    }
  }

  function run(name: Action, el: HTMLElement, row: Row) {
    switch (name) {
      case "move-prev":
      case "move-next":
      case "move-first":
      case "move-last":
        return moveFocus(name, el)
      case "collapse":
      case "expand":
        return toggle(row)
      case "indent":
        return indent(row)
      case "outdent":
        return outdent(row)
      case "sibling-up":
        return moveUp(row)
      case "sibling-down":
        return moveDown(row)
      case "check":
        return check(row)
      case "drop":
        return drop(row)
      case "flag":
        return flag(row)
      // In an outline, `n` (and `o`) and `O` add a task inline beside the
      // row. Other lists have no place for it, so they use the add field.
      case "new-below":
      case "new-above":
        if (outline) openNewRow(row, name === "new-below" ? "below" : "above")
        else focusNew()
        return
      case "open":
        return open(row.id)
    }
  }

  function onkeydown(event: KeyboardEvent) {
    if (typing(event.target) || document.querySelector("dialog[open]")) return
    if (!(event.target instanceof HTMLElement)) return
    const el = event.target.closest<HTMLElement>(".task-row")
    if (!el || !list?.contains(el)) return
    const row = el.dataset.inspectId ? byId.get(el.dataset.inspectId) : undefined
    if (!row) return

    let name = binding(event, keymap)
    const held = prefix
    if (held) {
      clearPrefix()
      if (name === held) name = sequences[held]
    }
    if (name === "g" || name === "d") {
      prefix = name
      prefixTimer = window.setTimeout(clearPrefix, sequenceWait)
      event.preventDefault()
      return
    }
    if (!name) return
    // Left at the top, with nothing to collapse, goes to the sidebar.
    if (name === "collapse" && Number(el.dataset.depth ?? 0) === 0 && !allowed(name, el)) {
      event.preventDefault()
      window.dispatchEvent(new CustomEvent("marskal:focus-sidebar"))
      return
    }
    if (!allowed(name, el)) return
    event.preventDefault()
    run(name, el, row)
  }

  // --- New task inline (ADR 0031) ---------------------------------------------

  type NewRowState = {
    anchorId: string
    where: "above" | "below"
    /** Below a row whose subtasks show: the new task is its first subtask. */
    child: boolean
    /** Where the inspector is beside the list, so it shows the draft. */
    beside: boolean
    draft: Draft
  }

  let newRow: NewRowState | null = $state(null)

  function newPlace(state: NewRowState): NewPlace | null {
    const anchor = byId.get(state.anchorId)
    if (!anchor) return null
    if (state.child) {
      // Rows are in outline order: the first found is the first subtask.
      const first = rows.find((other) => other.parent_id === anchor.id)
      return { parent_id: anchor.id, before_id: first?.id ?? null }
    }
    if (state.where === "below") return { parent_id: anchor.parent_id, after_id: anchor.id }
    return { parent_id: anchor.parent_id, before_id: anchor.id }
  }

  function openNewRow(anchor: Row, where: "above" | "below", child?: boolean) {
    const item = shaped.find((other) => other.row.id === anchor.id)
    const isChild = child ?? (where === "below" && !!item?.children && !collapsed.has(anchor.id))
    const beside = !narrow.matches
    const draftId = uuidv7()
    const state: NewRowState = {
      anchorId: anchor.id,
      where,
      child: isChild,
      beside,
      draft: undefined as unknown as Draft,
    }
    const init = {
      id: draftId,
      title: "",
      place: { ...place, parent_id: isChild ? anchor.id : anchor.parent_id },
      fieldId: `task-new-title-${anchor.id}`,
      submit: () => enterNew(),
      commit: () => commitNew(),
      cancel: (refocus = true) => closeNew(refocus),
    }
    if (newRow) endDraft(newRow.draft)
    // Beside the list, the inspector shows the new task; on a sheet it
    // would cover the list, so the row is on its own.
    state.draft = beside ? startDraft(init) : { ...init, saving: false }
    newRow = state
  }

  // Focus goes back to the row the new one was opened from, or the last
  // task added.
  function closeNew(refocus: boolean) {
    const state = newRow
    if (!state) return
    newRow = null
    endDraft(state.draft)
    if (refocus) {
      tick().then(() => {
        focusRow(state.anchorId)
        select(state.anchorId)
      })
    }
  }

  async function save(state: NewRowState, title: string) {
    const to = newPlace(state)
    const filed = section === undefined ? {} : { section_id: section }
    const result = await writes.create(state.draft.id, title, to && { ...to, ...filed }, {
      project_id: place.project_id ?? null,
      inbox: place.inbox ?? false,
      ...filed,
    })
    if (!result.ok) toast("error", Object.values(result.errors)[0] ?? t("Could not add the task."))
    return result.ok
  }

  // Enter adds the task and opens the next row below it, for a list typed
  // in one go. An empty row ends.
  function enterNew() {
    const state = newRow
    if (!state) return
    const title = state.draft.title.trim()
    if (title === "") return closeNew(true)
    const parent = newPlace(state)?.parent_id ?? null
    save(state, title)
    // The next row opens under the task just added, which shows at once.
    openNewRow(draftRow(state.draft.id, title, parent), "below", false)
  }

  // Leaving a title with text saves it, and the inspector edits the task.
  // Focus stays where it went: the inspector's form for the draft is the
  // saved task's.
  async function commitNew() {
    const state = newRow
    if (!state) return
    const title = state.draft.title.trim()
    if (title === "") return closeNew(false)
    state.draft.saving = true
    newRow = null
    const ok = await save(state, title)
    if (!ok) return endDraft(state.draft)
    // The inspector ends the draft when the saved task shows.
    inspect("task", state.draft.id, { replace: true })
  }

  // Leaving the row: an empty title stays open while the inspector's copy
  // has focus. Where the inspector is a sheet, a typed title waits for
  // Enter.
  function leaveNew() {
    const state = newRow
    if (!state) return
    const active = document.activeElement
    if (active instanceof HTMLElement && active.id === state.draft.fieldId) return
    const empty = state.draft.title.trim() === ""
    const onTitle = active instanceof Element && active.closest("#task-new, #inspector-task-title")
    if (onTitle && empty) return
    if (!empty && !state.beside) return
    if (state.beside && active instanceof HTMLElement && active.id === "inspector-task-title") return
    if (empty) return closeNew(false)
    commitNew()
  }

  // --- Drag (ADR 0009) --------------------------------------------------------

  let dragging: string | null = $state(null)
  // The dragged row's subtasks go with it, so they hide while it moves.
  const carried = $derived(
    new Set(dragging ? subtree(rows, dragging).flatMap((row) => (row.id === dragging ? [] : [row.id])) : []),
  )
  let indicator: { id: string; instruction: Instruction } | null = $state(null)

  // One level of the outline, as the rows' --depth margin.
  const indentPx = () => parseFloat(getComputedStyle(document.documentElement).fontSize) * 1.75

  // A row dragged from this list, or from one the page says trades with it.
  const ours = (from: string) => from === id || (accepts?.(from) ?? false)

  // At the top of a project, a place first in the list goes in its section.
  const filed = (to: Place): Place => (to.parent_id || section === undefined ? to : { ...to, section_id: section })

  // What a drop on `target` asks for, as a place. Pragmatic's tree hitbox
  // reads the pointer: the top or bottom edge of a row, its middle (a
  // subtask), or, below the last of a group, how far left (out a level).
  function placeFor(target: Row, instruction: Instruction, dragged: string): Place | null {
    switch (instruction.type) {
      case "reorder-above": {
        const { group, index } = neighbors(target)
        const before = group.slice(0, index).filter((node) => node.row.id !== dragged)
        return { parent_id: target.parent_id, after_id: before.at(-1)?.row.id ?? null }
      }
      case "reorder-below":
        return { parent_id: target.parent_id, after_id: target.id }
      case "make-child":
        return { parent_id: target.id, after_id: null }
      case "reparent": {
        let ancestor = target
        for (let level = instruction.currentLevel; level > instruction.desiredLevel; level--) {
          const parent = ancestor.parent_id ? byId.get(ancestor.parent_id) : undefined
          if (!parent) break
          ancestor = parent
        }
        return { parent_id: ancestor.parent_id, after_id: ancestor.id }
      }
      case "instruction-blocked":
        return null
    }
  }

  // An expanded row's lower half means its first subtask; the last of a
  // group can also be dropped below at a shallower level.
  function modeOf(row: Row, children: boolean): ItemMode {
    if (children && !collapsed.has(row.id)) return "expanded"
    const { group, index } = neighbors(row)
    return index === group.length - 1 ? "last-in-group" : "standard"
  }

  function dnd(row: Row, depth: number, children: boolean): Attachment<HTMLElement> {
    return (element) =>
      combine(
        draggable({
          element,
          // Not from its controls, nor a link in it.
          canDrag: ({ input }) => {
            const target = document.elementFromPoint(input.clientX, input.clientY)
            return !target?.closest("a, input, button:not(.select), .disclosure")
          },
          getInitialData: () => dragData({ kind: "task", id: row.id, from: id }),
          onDragStart: () => (dragging = row.id),
          onDrop: () => (dragging = null),
        }),
        dropTargetForElements({
          element,
          // Not onto itself or into its own subtree, nor from another list.
          // Another list's row cannot be in this one's subtree.
          canDrop: ({ source }) => {
            const task = draggedOf(source.data, "task")
            if (!task || !ours(task.from)) return false
            return task.from !== id || (byId.has(task.id) && !within(rows, row.id, task.id))
          },
          getData: ({ input, element }) =>
            attachInstruction(
              { list: id, id: row.id },
              { input, element, currentLevel: depth, indentPerLevel: indentPx(), mode: modeOf(row, children) },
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

  $effect(() => {
    if (!outline) return
    return monitorForElements({
      canMonitor: ({ source }) => {
        const task = draggedOf(source.data, "task")
        return task !== null && ours(task.from)
      },
      // The list dropped on makes the move; from another list, it shows
      // there once the rows are in.
      onDrop: ({ source, location }) => {
        const target = location.current.dropTargets[0]
        const task = draggedOf(source.data, "task")
        if (!task || target?.data.list !== id) return
        const onto = typeof target.data.id === "string" ? byId.get(target.data.id) : undefined
        const instruction = extractInstruction(target.data)
        if (!onto || !instruction) return
        const to = placeFor(onto, instruction, task.id)
        if (!to) return
        const dragged = byId.get(task.id)
        if (dragged) move(dragged, filed(to))
        else writes.place({ id: task.id }, filed(to))
      },
    })
  })

  // --- Show more ---------------------------------------------------------------

  let more: HTMLButtonElement | undefined = $state()

  // Watched afresh after each page, so a button still in view once the
  // rows are in loads the next one too.
  $effect(() => {
    void pages
    if (!more) return
    const observer = new IntersectionObserver((entries) => {
      if (entries.some((entry) => entry.isIntersecting)) pages++
    })
    observer.observe(more)
    return () => observer.disconnect()
  })

  $effect(() => () => {
    clearTimeout(selectTimer)
    clearPrefix()
    if (newRow) endDraft(newRow.draft)
  })
</script>

{#if rows.length === 0 && !newRow}
  {@render empty?.()}
{/if}
<!-- svelte-ignore a11y_no_noninteractive_element_interactions, a11y_click_events_have_key_events -->
<ul bind:this={list} {id} class="task-list" data-outline={outline || undefined} data-nested={nested || undefined} {onkeydown} {onclick} {oncontextmenu}>
  {#each shown.rows as item (item.row.id)}
    {@const row = item.row}
    {@const drop = indicator?.id === row.id ? indicator.instruction : null}
    {#if newRow && newRow.anchorId === row.id && newRow.where === "above"}
      <NewRow
        row={newRow.draft}
        fieldId={newRow.draft.fieldId}
        depth={item.depth}
        {disclosures}
        onenter={enterNew}
        onescape={() => closeNew(true)}
        onleave={leaveNew}
      />
    {/if}
    <TaskRow
      shown={item}
      {nested}
      {disclosures}
      collapsed={collapsed.has(row.id)}
      selected={selected === row.id}
      {markInbox}
      drop={drop?.type ?? null}
      shift={drop?.type === "reparent" ? drop.currentLevel - drop.desiredLevel : null}
      dragging={dragging === row.id}
      carried={carried.has(row.id)}
      dnd={outline ? dnd(row, item.depth, item.children) : undefined}
      oncheck={check}
      ontoggle={toggle}
      {onselect}
    />
    {#if newRow && newRow.anchorId === row.id && newRow.where === "below"}
      <NewRow
        row={newRow.draft}
        fieldId={newRow.draft.fieldId}
        depth={item.depth + (newRow.child ? 1 : 0)}
        {disclosures}
        onenter={enterNew}
        onescape={() => closeNew(true)}
        onleave={leaveNew}
      />
    {/if}
  {/each}
</ul>
{#if shown.more}
  <button bind:this={more} id={`${id}-more`} type="button" class="task-more" onclick={() => pages++}>
    {t("Show more")}
  </button>
{/if}

<style>
  .task-list {
    list-style: none;
    margin: 0;
    padding: 0;
  }

  .task-more {
    display: block;
    width: 100%;
    margin-top: 0.75rem;
    border-color: var(--border);
    background: transparent;
    color: var(--muted);
  }
</style>
