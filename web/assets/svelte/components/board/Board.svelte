<script lang="ts">
  // A board: a project's (ADR 0041) or a tag's (ADR 0044). Columns, left
  // to right: Backlog, the sections in order, "Add a section", Done, and
  // Dropped while Dropped is shown and it has cards. Cards are the rows
  // with no parent among them: a project's root tasks, or a tag board's
  // matching tasks that no other card holds. A row's `section_id` is its
  // column; the page has made it so.
  //
  // - Backlog and the sections hold To-Do cards in rank order; Done holds
  //   the `done` prop, newest first. A completed card goes to Done at once,
  //   and a reopened one back to its section, or the backlog.
  // - A card moves with one write (writes.ts): a place with its section, a
  //   completion, or, from Done, a place that reopens it too.
  // - Keys (ADR 0031): the focus stops are cards and headings. Up and Down
  //   move in a column, Left and Right collapse and expand, or go to the
  //   next column; Alt-Left and Alt-Right move the card a column (right of
  //   the last section is Done), Alt-Up and Alt-Down reorder. On a heading,
  //   Enter renames, Delete removes, Alt-Left and Alt-Right move it.
  // - Cards and section headings drag (Pragmatic drag and drop).
  // - Each move is announced, in the live region and in a notice.
  import { combine } from "@atlaskit/pragmatic-drag-and-drop/combine"
  import { draggable, dropTargetForElements, monitorForElements } from "@atlaskit/pragmatic-drag-and-drop/element/adapter"
  import { attachClosestEdge, extractClosestEdge, type Edge } from "@atlaskit/pragmatic-drag-and-drop-hitbox/closest-edge"
  import { page, router } from "@inertiajs/svelte"
  import { tick } from "svelte"
  import type { Attachment } from "svelte/attachments"
  import { Columns3 } from "@lucide/svelte"
  import AddForm from "../AddForm.svelte"
  import { openAdder } from "../../lib/adder.svelte"
  import type { DraftPlace } from "../../lib/draft.svelte"
  import { draggedOf, dragData } from "../../lib/drag"
  import { boardBinding, sequences, sequenceWait, typing, type BoardAction, type Prefix } from "../../lib/keymap"
  import { inspect } from "../../lib/shell"
  import { openTaskMenu } from "../../lib/task_menu.svelte"
  import { t } from "../../lib/text"
  import { toast } from "../../lib/toast.svelte"
  import type { SharedProps } from "../../lib/types"
  import { uuidv7 } from "../../lib/uuidv7"
  import AddTask from "../tasks/AddTask.svelte"
  import { collapsed, toggleCollapsed } from "../tasks/collapsed.svelte"
  import { belowResolved, resolvedRow } from "../tasks/kept"
  import { bySection, shape, subtree, uncollapsed, type NewPlace, type Row, type Shown } from "../tasks/rows"
  import type { TaskWrites } from "../tasks/writes"
  import Card from "./Card.svelte"
  import SectionHeading from "./SectionHeading.svelte"
  import { afterForDrop, type Section, type SectionWrites } from "./sections"

  type Props = {
    /** The board's element id; its new task field's is `newTaskId`. */
    boardId: string
    newTaskId: string
    /** What a new card shows until the server's row takes its place. */
    rowBase: Partial<Row>
    tasks: Row[]
    done: Row[]
    sections: Section[]
    writes: TaskWrites
    sectionWrites: SectionWrites
    place: DraftPlace
  }

  let { boardId, newTaskId, rowBase, tasks, done, sections, writes, sectionWrites, place }: Props = $props()

  const shared = $derived(page.props as unknown as SharedProps)
  const narrow = window.matchMedia("(max-width: 64rem)")

  type Kind = "backlog" | "section" | "done" | "dropped"
  type CardItem = { row: Row; below: Shown[]; count: number }
  type Column = { key: string; kind: Kind; section: Section | null; name: string; rows: Row[]; cards: CardItem[] }

  // The rows under the roots `keep` picks, each root followed by its subtree.
  function roots(rows: Row[], keep: (row: Row) => boolean): Row[] {
    const ids = new Set(rows.map((row) => row.id))
    const out: Row[] = []
    let taking = false
    for (const row of rows) {
      if (!row.parent_id || !ids.has(row.parent_id)) taking = keep(row)
      if (taking) out.push(row)
    }
    return out
  }

  function cardsOf(rows: Row[]): CardItem[] {
    const shaped = shape(rows, "outline")
    const cards: CardItem[] = []
    for (const item of shaped) {
      if (item.depth === 0) cards.push({ row: item.row, below: [], count: 0 })
      else if (cards.length) {
        const card = cards[cards.length - 1]!
        card.count++
        card.below.push({ ...item, depth: item.depth - 1 })
      }
    }
    for (const card of cards) card.below = uncollapsed(card.below, collapsed)
    return cards
  }

  const columns: Column[] = $derived.by(() => {
    const groups = bySection(
      tasks,
      sections.map((section) => section.id),
    )
    const open = (row: Row) => row.state === "to_do"
    const column = (key: string, kind: Kind, section: Section | null, name: string, rows: Row[]): Column => ({
      key,
      kind,
      section,
      name,
      rows,
      cards: cardsOf(rows),
    })
    const out = [
      column("backlog", "backlog", null, t("Backlog"), roots(groups.get(null) ?? [], open)),
      ...sections.map((section) =>
        column(section.id, "section", section, section.name, roots(groups.get(section.id) ?? [], open)),
      ),
      column("done", "done", null, t("Done"), done),
    ]
    const dropped = roots(tasks, (row) => row.state === "dropped")
    if (shared.visibility.includes("dropped") && dropped.length > 0)
      out.push(column("dropped", "dropped", null, t("Dropped"), dropped))
    return out
  })

  const columnOf = (key: string) => columns.find((column) => column.key === key)
  const cardColumn = (id: string) => columns.find((column) => column.cards.some((card) => card.row.id === id))
  const findRow = (id: string) => {
    for (const column of columns) for (const row of column.rows) if (row.id === id) return row
    return undefined
  }

  /** Opens the new section's name field: the key `s`. */
  export function addSection() {
    openAdder("add-section")
  }

  // --- Selection --------------------------------------------------------------

  const inspected = $derived(shared.inspector?.type === "task" ? shared.inspector.id : null)
  let pending: string | null = $state(null)
  const selected = $derived(pending ?? inspected)
  let selectTimer = 0

  $effect(() => {
    if (inspected !== null && inspected === pending) pending = null
  })

  function select(id: string) {
    if (narrow.matches) return
    pending = id
    clearTimeout(selectTimer)
    selectTimer = window.setTimeout(() => inspect("task", id, { replace: true }), 150)
  }

  function onselect(row: Row) {
    clearTimeout(selectTimer)
    pending = narrow.matches ? null : row.id
    inspect("task", row.id)
  }

  function open(id: string) {
    clearTimeout(selectTimer)
    pending = narrow.matches ? null : id
    inspect("task", id, { replace: !narrow.matches })
    if (!narrow.matches) document.querySelector<HTMLElement>(".app-inspector")?.focus()
  }

  // --- Announcing moves ---------------------------------------------------------

  let announcement = $state("")

  function announce(message: string) {
    announcement = message
    toast("info", message)
  }

  function movedTo(column: Column) {
    if (column.kind === "backlog") return t("Moved to the backlog.")
    if (column.kind === "done") return t("Moved to Done.")
    return t("Moved to %{name}.", { name: column.name })
  }

  // A card that changes column is drawn afresh, and loses focus; it gets
  // it back once the columns are redrawn, as the move shows and again as
  // the answer arrives.
  let refocus: string | null = $state(null)
  let refocusTimer = 0

  function keepFocus(id: string) {
    refocus = id
    clearTimeout(refocusTimer)
    refocusTimer = window.setTimeout(() => (refocus = null), 2000)
  }

  $effect(() => {
    void columns
    const id = refocus
    if (!id) return
    tick().then(() => {
      const active = document.activeElement
      if (active === null || active === document.body) focusCard(id)
    })
  })

  function focusCard(id: string) {
    document.querySelector<HTMLElement>(`#task-${CSS.escape(id)} > .card-head button.select`)?.focus()
  }

  // --- Card writes --------------------------------------------------------------

  // The card and its subtasks, as a block of rows from where they show now.
  function block(row: Row): Row[] {
    const column = cardColumn(row.id)
    return column ? subtree(column.rows, row.id) : [row]
  }

  // To Done at once: the card shows on top of the Done column before the
  // server answers, as the newest done.
  function complete(row: Row) {
    const moving = block(row)
    const ids = new Set(moving.map((other) => other.id))
    const shown = moving.map((other) => (other.id === row.id ? resolvedRow(other, "done") : belowResolved(other, "done")))
    router.replaceProp("done", (old: Row[]) => [...shown, ...old.filter((other) => !ids.has(other.id))])
    keepFocus(row.id)
    writes.setState(row, "done")
    announce(t("Moved to Done."))
  }

  // A Done card back among the open ones. Unless Done is shown, the open
  // rows do not hold it, so it is put there until the server answers.
  function lift(row: Row) {
    const moving = block(row)
    const ids = new Set(moving.map((other) => other.id))
    router.replaceProp("done", (old: Row[]) => old.filter((other) => !ids.has(other.id)))
    router.replaceProp("tasks", (old: Row[]) =>
      old.some((other) => other.id === row.id)
        ? old
        : [...old, ...moving.map((other) => (other.id === row.id ? resolvedRow(other, "to_do") : belowResolved(other, "to_do")))],
    )
  }

  function reopen(row: Row) {
    lift(row)
    keepFocus(row.id)
    writes.setState(row, "to_do")
    announce(t("Reopened."))
  }

  function check(row: Row) {
    // A subtask in a card is checked in place.
    if (row.parent_id) return writes.setState(row, row.state === "to_do" ? "done" : "to_do")
    if (row.state === "to_do") complete(row)
    else reopen(row)
  }

  async function drop(row: Row) {
    if (row.state === "dropped") return
    const result = await writes.setState(row, "dropped")
    if (result.ok) toast("info", t("Dropped “%{title}”.", { title: row.title }))
  }

  function flag(row: Row) {
    writes.setFlag(row, !row.own_flag)
  }

  /** Moves a card into `column` (Backlog or a section), right after `after_id` (null: first). */
  function moveTo(row: Row, column: Column, after_id: string | null) {
    const from = cardColumn(row.id)
    const section_id = column.section?.id ?? null
    if (from === column) {
      const index = column.cards.findIndex((card) => card.row.id === row.id)
      if ((column.cards[index - 1]?.row.id ?? null) === after_id) return
    }
    if (row.state !== "to_do") lift(row)
    keepFocus(row.id)
    writes.place(row, { parent_id: null, after_id, section_id, ...(row.state === "to_do" ? {} : { state: "to_do" }) })
    if (from !== column) announce(row.state === "to_do" ? movedTo(column) : t("Reopened."))
  }

  const lastCard = (column: Column, except: string) =>
    column.cards.filter((card) => card.row.id !== except).at(-1)?.row.id ?? null

  // Alt-Left and Alt-Right: one column over. Right of the last section is
  // Done; left of Done reopens the card into its own section.
  function shift(row: Row, by: -1 | 1) {
    const column = cardColumn(row.id)
    if (!column || column.kind === "dropped") return
    if (column.kind === "done") {
      if (by === -1) reopen(row)
      return
    }
    const index = columns.indexOf(column)
    const target = columns[index + by]
    if (!target || target.kind === "dropped") return
    if (target.kind === "done") return complete(row)
    moveTo(row, target, lastCard(target, row.id))
  }

  function reorder(row: Row, by: -1 | 1) {
    const column = cardColumn(row.id)
    if (!column || column.kind === "done" || column.kind === "dropped") return
    const index = column.cards.findIndex((card) => card.row.id === row.id)
    if (by === -1 && index > 0) moveTo(row, column, column.cards[index - 2]?.row.id ?? null)
    if (by === 1 && index < column.cards.length - 1) moveTo(row, column, column.cards[index + 1]!.row.id)
  }

  function oncontextmenu(event: MouseEvent) {
    openTaskMenu(event, findRow, { check, flag, drop })
  }

  // --- Keys ---------------------------------------------------------------------

  let root: HTMLElement | undefined = $state()
  let prefix: Prefix | null = null
  let prefixTimer = 0

  function columnEls(): HTMLElement[] {
    return root ? Array.from(root.querySelectorAll<HTMLElement>(":scope > .board-column")) : []
  }

  // A column's focus stops: its heading, then its cards' titles.
  function stopsIn(column: HTMLElement): HTMLElement[] {
    return Array.from(
      column.querySelectorAll<HTMLElement>("[data-section-stop], .column-cards > .board-card > .card-head button.select"),
    )
  }

  function focusStop(stop: HTMLElement | undefined) {
    if (!stop) return false
    stop.focus()
    const card = stop.closest<HTMLElement>(".board-card")
    if (card?.dataset.inspectId) select(card.dataset.inspectId)
    return true
  }

  // To the next column with the same place in it, or its last stop.
  function sideways(from: HTMLElement, by: -1 | 1) {
    const els = columnEls()
    const column = from.closest<HTMLElement>(".board-column")
    if (!column) return
    const index = els.indexOf(column)
    const target = els[index + by]
    if (!target) {
      if (by === -1) window.dispatchEvent(new CustomEvent("marskal:focus-sidebar"))
      return
    }
    const at = stopsIn(column).indexOf(from)
    const stops = stopsIn(target)
    focusStop(stops[Math.min(Math.max(at, 0), stops.length - 1)])
  }

  function vertical(from: HTMLElement, name: BoardAction) {
    const column = from.closest<HTMLElement>(".board-column")
    if (!column) return
    const stops = stopsIn(column)
    const at = stops.indexOf(from)
    const target =
      name === "move-prev"
        ? stops[at - 1]
        : name === "move-next"
          ? stops[at + 1]
          : name === "move-first"
            ? (stops[1] ?? stops[0])
            : stops.at(-1)
    if (target && target !== from) focusStop(target)
  }

  function moveSection(id: string, by: -1 | 1) {
    const index = sections.findIndex((section) => section.id === id)
    const to = index + by
    if (index < 0 || to < 0 || to >= sections.length) return
    const others = sections.filter((section) => section.id !== id)
    sectionWrites.move(id, to === 0 ? null : others[to - 1]!.id)
    requestAnimationFrame(() => document.getElementById(`section-${id}-name`)?.focus())
  }

  let editing: string | null = $state(null)

  function onHeadingKey(event: KeyboardEvent, el: HTMLElement, name: BoardAction) {
    const id = el.dataset.sectionId
    switch (name) {
      case "move-prev":
      case "move-next":
      case "move-first":
      case "move-last":
        event.preventDefault()
        return vertical(el, name)
      case "collapse":
      case "expand":
        event.preventDefault()
        return sideways(el, name === "collapse" ? -1 : 1)
      case "open":
        if (!id) return
        event.preventDefault()
        editing = id
        return
      case "drop":
        if (!id) return
        event.preventDefault()
        sideways(el, -1)
        sectionWrites.remove(id)
        return
      case "column-prev":
      case "column-next":
        if (!id) return
        event.preventDefault()
        moveSection(id, name === "column-prev" ? -1 : 1)
        return
    }
  }

  function onCardKey(event: KeyboardEvent, el: HTMLElement, row: Row, name: BoardAction) {
    const card = el.closest<HTMLElement>(".board-card")!
    const hasSubtasks = card.querySelector(".subtasks-toggle") !== null
    event.preventDefault()
    switch (name) {
      case "move-prev":
      case "move-next":
      case "move-first":
      case "move-last":
        return vertical(el, name)
      case "collapse":
        if (hasSubtasks && !collapsed.has(row.id)) return toggleCollapsed(row.id)
        return sideways(el, -1)
      case "expand":
        if (hasSubtasks && collapsed.has(row.id)) return toggleCollapsed(row.id)
        return sideways(el, 1)
      case "sibling-up":
      case "sibling-down":
        return reorder(row, name === "sibling-up" ? -1 : 1)
      case "column-prev":
      case "column-next":
        return shift(row, name === "column-prev" ? -1 : 1)
      case "check":
        return check(row)
      case "drop":
        vertical(el, "move-next")
        return drop(row)
      case "flag":
        return flag(row)
      case "new-below":
      case "new-above":
        return openNewCard(row, name === "new-below" ? "below" : "above")
      case "open":
        return open(row.id)
      case "indent":
      case "outdent":
        return
    }
  }

  function onkeydown(event: KeyboardEvent) {
    if (typing(event.target) || document.querySelector("dialog[open]")) return
    if (!(event.target instanceof HTMLElement) || !root?.contains(event.target)) return
    const el = event.target
    const heading = el.matches("[data-section-stop]")
    const card = el.matches(".card-head button.select") ? el.closest<HTMLElement>(".board-card") : null
    if (!heading && !card) return

    let name = boardBinding(event, shared.user.keymap)
    const held = prefix
    if (held) {
      clearTimeout(prefixTimer)
      prefix = null
      if (name === held) name = sequences[held]
    }
    if (name === "g" || name === "d") {
      prefix = name
      prefixTimer = window.setTimeout(() => (prefix = null), sequenceWait)
      event.preventDefault()
      return
    }
    if (!name) return
    if (heading) return onHeadingKey(event, el, name)
    const row = card?.dataset.inspectId ? findRow(card.dataset.inspectId) : undefined
    if (row) onCardKey(event, el, row, name)
  }

  // --- New card inline (`n`, `o`, `O`) --------------------------------------------

  type NewCard = { key: string; anchor: string; where: "above" | "below"; child: boolean; title: string }
  let newCard: NewCard | null = $state(null)

  // Below a card with its subtasks showing, the new task is its first
  // subtask (ADR 0031).
  function openNewCard(row: Row, where: "above" | "below", child?: boolean) {
    const column = cardColumn(row.id)
    if (!column || column.kind === "done" || column.kind === "dropped") return
    const item = column.cards.find((card) => card.row.id === row.id)
    const isChild = child ?? (where === "below" && !!item && item.count > 0 && !collapsed.has(row.id))
    newCard = { key: column.key, anchor: row.id, where, child: isChild, title: "" }
  }

  function newCardPlace(state: NewCard): NewPlace | null {
    const column = columnOf(state.key)
    if (!column) return null
    const section_id = column.section?.id ?? null
    if (state.child) {
      const first = column.rows.find((other) => other.parent_id === state.anchor)
      return { parent_id: state.anchor, before_id: first?.id ?? null }
    }
    return state.where === "below"
      ? { parent_id: null, after_id: state.anchor, section_id }
      : { parent_id: null, before_id: state.anchor, section_id }
  }

  async function saveNewCard(state: NewCard, title: string, id: string) {
    const to = newCardPlace(state)
    const result = await writes.create(id, title, to, { ...rowBase, section_id: to?.section_id ?? null })
    if (!result.ok) toast("error", Object.values(result.errors)[0] ?? t("Could not add the task."))
  }

  function closeNewCard(refocusAnchor: boolean) {
    const state = newCard
    newCard = null
    // The card added last may not show yet; it takes focus once it does.
    if (state && refocusAnchor) {
      keepFocus(state.anchor)
      tick().then(() => focusCard(state.anchor))
    }
  }

  // Enter adds it and opens the next one below it; an empty one ends.
  function enterNewCard() {
    const state = newCard
    if (!state) return
    const title = state.title.trim()
    if (title === "") return closeNewCard(true)
    const id = uuidv7()
    saveNewCard(state, title, id)
    // A subtask's next goes on under the same card.
    newCard = state.child
      ? { ...state, title: "", where: "below", child: true }
      : { key: state.key, anchor: id, where: "below", child: false, title: "" }
  }

  function leaveNewCard() {
    const state = newCard
    if (!state) return
    const title = state.title.trim()
    newCard = null
    if (title !== "") saveNewCard(state, title, uuidv7())
  }

  const focusField = (input: HTMLInputElement) => {
    input.focus()
  }

  // --- Drag (cards and section headings) ----------------------------------------

  let dragging: string | null = $state(null)
  let cardEdge: { id: string; edge: Edge } | null = $state(null)
  let headingEdge: { id: string; edge: Edge } | null = $state(null)
  let overColumn: string | null = $state(null)

  // A card from this board; a task from elsewhere does not drop here yet.
  const fromHere = (data: Record<string | symbol, unknown>) => draggedOf(data, "task")?.from === boardId

  function cardDnd(row: Row, column: Column): Attachment<HTMLElement> {
    return (element) =>
      combine(
        draggable({
          element,
          canDrag: ({ input }) => {
            if (column.kind === "dropped") return false
            const target = document.elementFromPoint(input.clientX, input.clientY)
            return !target?.closest("a, input, .check, .subtasks-toggle, .card-subtasks")
          },
          getInitialData: () => dragData({ kind: "task", id: row.id, from: boardId }),
          onDragStart: () => (dragging = row.id),
          onDrop: () => (dragging = null),
        }),
        dropTargetForElements({
          element,
          canDrop: ({ source }) => fromHere(source.data) && column.kind !== "dropped",
          getData: ({ input, element }) =>
            attachClosestEdge({ type: "card", id: row.id, column: column.key }, { input, element, allowedEdges: ["top", "bottom"] }),
          onDrag: ({ self, source }) => {
            const edge = extractClosestEdge(self.data)
            cardEdge = edge && source.data.id !== row.id && column.kind !== "done" ? { id: row.id, edge } : null
          },
          onDragLeave: () => {
            if (cardEdge?.id === row.id) cardEdge = null
          },
          onDrop: () => (cardEdge = null),
        }),
      )
  }

  function columnDnd(column: Column): Attachment<HTMLElement> {
    return (element) =>
      dropTargetForElements({
        element,
        canDrop: ({ source }) => fromHere(source.data) && column.kind !== "dropped",
        getData: () => ({ type: "column", column: column.key }),
        onDragEnter: () => (overColumn = column.key),
        onDragLeave: () => {
          if (overColumn === column.key) overColumn = null
        },
        onDrop: () => (overColumn = null),
      })
  }

  function headingDnd(section: Section): Attachment<HTMLElement> {
    return (element) =>
      combine(
        draggable({
          element,
          canDrag: ({ input }) => !document.elementFromPoint(input.clientX, input.clientY)?.closest("input"),
          getInitialData: () => dragData({ kind: "section", id: section.id }),
        }),
        dropTargetForElements({
          element,
          canDrop: ({ source }) => {
            const dragged = draggedOf(source.data, "section")
            return dragged !== null && dragged.id !== section.id && sections.some((other) => other.id === dragged.id)
          },
          getData: ({ input, element }) =>
            attachClosestEdge({ type: "section", id: section.id }, { input, element, allowedEdges: ["left", "right"] }),
          onDrag: ({ self }) => {
            const edge = extractClosestEdge(self.data)
            headingEdge = edge ? { id: section.id, edge } : null
          },
          onDragLeave: () => {
            if (headingEdge?.id === section.id) headingEdge = null
          },
          onDrop: () => (headingEdge = null),
        }),
      )
  }

  function dropCard(row: Row, column: Column, onto: { id: string; edge: Edge | null } | null) {
    const from = cardColumn(row.id)
    if (column.kind === "dropped") return
    if (column.kind === "done") {
      if (row.state === "to_do") complete(row)
      return
    }
    const others = column.cards.filter((card) => card.row.id !== row.id)
    let after_id: string | null
    if (!onto) after_id = others.at(-1)?.row.id ?? null
    else if (onto.edge === "bottom") after_id = onto.id
    else {
      const index = others.findIndex((card) => card.row.id === onto.id)
      after_id = others[index - 1]?.row.id ?? null
    }
    if (from === column && onto?.id === row.id) return
    moveTo(row, column, after_id)
  }

  function dropSection(id: string, onto: string, edge: Edge | null) {
    const after = afterForDrop(sections, id, onto, edge === "left")
    if (after !== undefined) sectionWrites.move(id, after)
  }

  $effect(() =>
    monitorForElements({
      canMonitor: ({ source }) => fromHere(source.data) || draggedOf(source.data, "section") !== null,
      onDrop: ({ source, location }) => {
        const [target, outer] = location.current.dropTargets
        if (!target) return
        const section = draggedOf(source.data, "section")
        if (section) {
          if (target.data.type === "section") dropSection(section.id, String(target.data.id), extractClosestEdge(target.data))
          return
        }
        const task = draggedOf(source.data, "task")
        const row = task ? findRow(task.id) : undefined
        if (!row) return
        if (target.data.type === "card") {
          const column = columnOf(String(target.data.column))
          if (column) dropCard(row, column, { id: String(target.data.id), edge: extractClosestEdge(target.data) })
        } else if (target.data.type === "column" || outer?.data.type === "column") {
          const column = columnOf(String((target.data.type === "column" ? target : outer)!.data.column))
          if (column) dropCard(row, column, null)
        }
      },
    }),
  )

  $effect(() => () => {
    clearTimeout(selectTimer)
    clearTimeout(refocusTimer)
    clearTimeout(prefixTimer)
  })
</script>

<!-- svelte-ignore a11y_no_static_element_interactions -->
<div bind:this={root} id={boardId} class="board" {onkeydown} {oncontextmenu}>
  {#each columns as column (column.key)}
    {#if column.kind === "done"}
      <div class="board-column board-column--add">
        <AddForm
          id="add-section"
          name="name"
          label={t("Add a section")}
          failed={t("Could not add the section.")}
          icon={Columns3}
          onadd={(name) => sectionWrites.add(name)}
        />
      </div>
    {/if}
    <section
      id={`column-${column.key}`}
      class={["board-column", `board-column--${column.kind}`, overColumn === column.key && "is-over"]}
      aria-labelledby={column.section ? `section-${column.section.id}-name` : `section-${column.key}-name`}
    >
      {#if column.section}
        {@const section = column.section}
        <SectionHeading
          id={`section-${section.id}`}
          name={section.name}
          sectionId={section.id}
          count={column.cards.length}
          edge={headingEdge?.id === section.id ? headingEdge.edge : null}
          dnd={headingDnd(section)}
          bind:editing={() => editing === section.id, (on) => (editing = on ? section.id : null)}
          onrename={(name) => sectionWrites.rename(section.id, name)}
        />
      {:else}
        <SectionHeading id={`section-${column.key}`} name={column.name} count={column.cards.length} />
      {/if}
      {#if column.kind === "done" && !shared.visibility.includes("done")}
        <p class="column-note">{t("Done in the last 7 days. Show Done to see the rest.")}</p>
      {/if}
      <ul class="column-cards" {@attach columnDnd(column)}>
        {#each column.cards as card (card.row.id)}
          {#if newCard && newCard.anchor === card.row.id && newCard.where === "above" && newCard.key === column.key}
            {@render newCardField(newCard)}
          {/if}
          <Card
            row={card.row}
            below={card.below}
            count={card.count}
            {selected}
            dragging={dragging === card.row.id}
            edge={cardEdge?.id === card.row.id ? cardEdge.edge : null}
            dnd={cardDnd(card.row, column)}
            oncheck={check}
            ontoggle={(row) => toggleCollapsed(row.id)}
            {onselect}
          />
          {#if newCard && newCard.anchor === card.row.id && newCard.where === "below" && newCard.key === column.key}
            {@render newCardField(newCard)}
          {/if}
        {/each}
      </ul>
      {#if column.kind === "backlog" || column.kind === "section"}
        <AddTask
          id={column.kind === "backlog" ? newTaskId : `new-section-task-${column.key}`}
          label={column.section ? t("Add a task to %{name}", { name: column.name }) : t("Add a task")}
          {writes}
          {place}
          {rowBase}
          section={column.section?.id ?? null}
        />
      {/if}
    </section>
  {/each}
  <div class="sr-only" aria-live="polite">{announcement}</div>
</div>

{#snippet newCardField(state: NewCard)}
  <li class={["new-card", state.child && "new-card--child"]}>
    <input
      id="task-new-card"
      type="text"
      autocomplete="off"
      enterkeyhint="next"
      placeholder={state.child ? t("New subtask") : t("New task")}
      aria-label={state.child ? t("New subtask") : t("New task")}
      bind:value={state.title}
      onkeydown={(event) => {
        if (event.key === "Enter") {
          event.preventDefault()
          enterNewCard()
        } else if (event.key === "Escape") {
          event.preventDefault()
          event.stopPropagation()
          closeNewCard(true)
        }
      }}
      onblur={() => setTimeout(() => newCard === state && leaveNewCard(), 0)}
      {@attach focusField}
    />
  </li>
{/snippet}

<style>
  /* A board takes the width there is; it scrolls inside itself. */
  :global(.app-main:has(.board)) {
    max-width: none;
    min-width: 0;
  }

  .board {
    display: flex;
    align-items: flex-start;
    gap: 0.9rem;
    margin-inline: -0.25rem;
    padding: 0.25rem 0.25rem 1rem;
    overflow-x: auto;
    overscroll-behavior-x: contain;
    scroll-snap-type: x proximity;
  }

  .board-column {
    display: flex;
    flex: 0 0 17.5rem;
    flex-direction: column;
    gap: 0.6rem;
    min-width: 0;
    padding: 0.75rem;
    border-radius: var(--radius);
    background: color-mix(in oklch, var(--text) 4%, transparent);
    scroll-snap-align: start;
  }

  .board-column.is-over {
    outline: 2px dashed var(--accent);
    outline-offset: -2px;
  }

  .board-column--add {
    flex-basis: 12rem;
    background: transparent;
  }

  /* Closed, "Add a section" is a narrow strip, its label turned on its side. */
  .board-column--add:has(:global(.add-row__button)) {
    flex-basis: auto;
    padding-inline: 0;
  }

  .board-column--add :global(.add-row__button) {
    writing-mode: vertical-rl;
    width: auto;
    min-width: 2.75rem;
    min-height: 0;
    padding: 0.5rem 0;
  }

  .column-note {
    margin: 0;
    color: var(--muted);
    font-size: 0.8rem;
  }

  .column-cards {
    display: flex;
    flex-direction: column;
    gap: 0.5rem;
    min-height: 3.5rem;
    margin: 0;
    padding: 0;
    list-style: none;
  }

  .board-column :global(.add-form) {
    margin-top: 0;
  }

  .new-card input {
    width: 100%;
  }

  .new-card--child {
    margin-inline-start: 1.25rem;
  }

  /* Phones: one column at a time, snapping; the page never scrolls sideways. */
  @media (max-width: 48rem) {
    .board {
      scroll-snap-type: x mandatory;
    }

    .board-column {
      flex-basis: 85%;
    }
  }
</style>
