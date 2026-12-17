    if (!tag || tag.layout === layout) return
    // Not shown before the answer: the tasks come in another shape for each.
<script lang="ts">
  // The tag page: the tags above, the heading, the
  // state note and actions, the tag's own tasks with the add field below
  // them, then one group per child tag, nested the same way (ADR 0005),
  // and the tags inside with their add field.
  //
  // Props come from MarskalWeb.TagPageController.show/2, and are live.
  // `tasks` holds each task once; its `groups` say which tags it shows
  // under, and the groups follow the tag rows in `tag.children`. A group
  // with nothing in it, or below it, is left out.
  //
  // A task resolved here stays in its groups until the user leaves the
  // page, and so does a group it would empty (MarskalWeb.TaskList).
  //
  // Drawn as a board (ADR 0044), the tag's tasks are cards instead, in the
  // board's `sections` and its `done` column, and the key `s` adds a
  // section. The tags inside stay below.
  import { Link, page, router } from "@inertiajs/svelte"
  import { Info, Tag } from "@lucide/svelte"
  import { untrack } from "svelte"
  import { SvelteMap } from "svelte/reactivity"
  import AddForm from "../../components/AddForm.svelte"
  import Board from "../../components/board/Board.svelte"
  import LayoutSwitch from "../../components/board/LayoutSwitch.svelte"
  import { sectionWrites as makeSectionWrites, type Layout, type Section } from "../../components/board/sections"
  import PageOutline from "../../components/PageOutline.svelte"
  import AddTask from "../../components/tasks/AddTask.svelte"
  import { belowResolved, lingering, resolvedRow } from "../../components/tasks/kept"
  import { keepResolved, type Row, type RowTag, type State } from "../../components/tasks/rows"
  import TaskList from "../../components/tasks/TaskList.svelte"
  import { taskWrites, type TaskWrites } from "../../components/tasks/writes"
  import { addSectionKey } from "../../lib/keymap"
  import { reloadLive, write } from "../../lib/live"
  import { inspect, paths } from "../../lib/shell"
  import { t } from "../../lib/text"
  import { toast } from "../../lib/toast.svelte"
  import type { Current, SharedProps } from "../../lib/types"
  import type { Row as NavRow } from "../../shell/sidebar/types"

  type TagState = RowTag["state"]
  type TagRow = Row & { groups: string[] }
  type Props = {
    current: Current
    tag: {
      id: string
      name: string
      path: string[]
      state: TagState
      tree_state: TagState
      layout: Layout
      ancestors: { id: string; name: string }[]
      children: NavRow[]
    } | null
    tasks: TagRow[]
    /** The board's sections and Done column; a list has neither. */
    sections: Section[]
    done: Row[]
  }
  type Group = { id: string; name: string; rows: TagRow[]; children: Group[] }

  let { current, tag, tasks, sections, done }: Props = $props()

  const shared = $derived(page.props as unknown as SharedProps)
  const base = $derived(tag ? `/tags/${tag.id}` : "")
  const inspected = $derived(shared.inspector?.type === "tag" && shared.inspector.id === tag?.id)
  const place = $derived({ inbox: false, tag_ids: tag ? [tag.id] : [] })
  const board = $derived(tag?.layout === "board")
  const boardWrites = $derived(taskWrites(base))
  const sectionWrites = $derived(makeSectionWrites(base))
  const tagRow = $derived(
    tag ? ({ tags: [{ id: tag.id, path: tag.path, state: tag.state, inherited: false }] } as Partial<Row>) : {},
  )

  // A tag deleted or merged away elsewhere: the live reload goes to the home
  // view, which says so (MarskalWeb.TagPageController). One the tree no
  // longer shows leaves for it too.
  $effect(() => {
    if (tag === null) router.visit(paths[shared.user.home](), { replace: true })
  })

  // --- Kept rows ----------------------------------------------------------

  // Rows resolved here, by id, with their latest state; `previous` is what
  // was on screen last time.
  const kept = new SvelteMap<string, TagRow>()
  let previous: TagRow[] = []
  const rows = $derived.by(() => {
    const merged = keepResolved(previous, tasks, kept)
    previous = merged
    return merged
  })

  // Another tag, or a change of what is shown, is a new view: kept rows
  // start over.
  let view = untrack(() => `${tag?.id}|${shared.visibility.join(",")}`)
  $effect(() => {
    const now = `${tag?.id}|${shared.visibility.join(",")}`
    if (now === view) return
    view = now
    kept.clear()
    previous = []
  })

  // A resolved task's subtasks are resolved along with it, and stay too.
  function keep(id: string, state: State) {
    const ids = new Set([id])
    for (const row of rows) {
      if (ids.has(row.id) || (row.parent_id && ids.has(row.parent_id))) {
        ids.add(row.id)
        if (row.id === id) kept.set(id, resolvedRow(row, state))
        else kept.set(row.id, belowResolved(kept.get(row.id) ?? row, state))
      }
    }
  }

  // Kept rows are copies, so each update fetches them afresh, keeping the
  // groups they show under (TaskList does the same).
  let refreshes = 0
  $effect(() => {
    void tasks
    const ids = untrack(() => [...kept.keys()])
    if (ids.length === 0) return
    const at = view
    const call = ++refreshes
    lingering(ids, "outline").then((fresh) => {
      if (at !== view || call !== refreshes) return
      for (const row of fresh) {
        const old = kept.get(row.id)
        if (old) kept.set(row.id, { ...row, groups: old.groups })
      }
    })
  })

  $effect(() => {
    const onState = (event: Event) => {
      const { id, state } = (event as CustomEvent<{ id: string; state: State }>).detail
      keep(id, state)
    }
    window.addEventListener("marskal:task-state", onState)
    return () => window.removeEventListener("marskal:task-state", onState)
  })

  const writes: TaskWrites = $derived.by(() => {
    const own = taskWrites(base)
    return {
      ...own,
      setState(row: Row, state: State) {
        keep(row.id, state)
        return own.setState(row, state)
      },
    }
  })

  // --- Groups -------------------------------------------------------------

  const groups: Group | null = $derived.by(() => {
    if (!tag) return null
    const inGroup = (id: string) => rows.filter((row) => (row.groups ?? [tag.id]).includes(id))
    const root: Group = { id: tag.id, name: tag.name, rows: inGroup(tag.id), children: [] }
    const stack: { depth: number; group: Group }[] = [{ depth: -1, group: root }]
    for (const child of tag.children) {
      const group: Group = { id: child.id, name: child.label, rows: inGroup(child.id), children: [] }
      while (stack.length > 1 && stack.at(-1)!.depth >= child.depth) stack.pop()
      stack.at(-1)!.group.children.push(group)
      stack.push({ depth: child.depth, group })
    }
    const prune = (group: Group): Group => ({
      ...group,
      children: group.children.map(prune).filter((child) => child.rows.length > 0 || child.children.length > 0),
    })
    return prune(root)
  })

  // --- Board ------------------------------------------------------------

  let boardView: { addSection: () => void } | undefined = $state()

  async function setLayout(layout: Layout) {
    if (!tag || tag.layout === layout) return
    router.replaceProp("tag", (old: NonNullable<Props["tag"]>) => ({ ...old, layout }))
    const result = await write(`${base}/layout`, { layout })
    if (!result.ok) {
      toast("error", result.errors.message ?? t("Could not update tag."))
      reloadLive()
    }
  }

  // `s` adds a section to the board.
  function onkeydown(event: KeyboardEvent) {
    if (event.defaultPrevented || document.querySelector("dialog[open]") || !addSectionKey(event)) return
    if (!board || !boardView) return
    event.preventDefault()
    boardView.addSection()
  }

  // --- Tag writes ---------------------------------------------------------

  async function setState(state: TagState) {
    const result = await write(`${base}/state`, { state })
    if (!result.ok) toast("error", result.errors.message ?? t("Could not update tag."))
  }

  const addTag = (name: string) => write(`${base}/tags`, { name })

  function stateNote(): string | null {
    if (!tag) return null
    if (tag.state === "on_hold") return t("On hold. Tasks with this tag are unavailable.")
    if (tag.state === "dropped") return t("Dropped. This tag and the tags inside it are hidden from lists.")
    if (tag.tree_state === "dropped") return t("Inside a dropped tag, so it is hidden from lists.")
    return null
  }
</script>

{#snippet outlineNode(group: Group, rootId: string)}
  <section class="tag-group" id="tag-group-{group.id}">
    {#if group.id !== rootId}
      <h2><Link href={paths.tag(group.id)}>{group.name}</Link></h2>
    {/if}
    {#if group.rows.length > 0 || group.id === rootId}
      <TaskList id="tag-tasks-{group.id}" tasks={group.rows} mode="flat" {writes} {place} markInbox>
        {#snippet empty()}<p class="empty">{t("No tasks carry this tag itself.")}</p>{/snippet}
      </TaskList>
    {/if}
    {#if group.id === rootId && tag}
      <!-- Below the tag's own tasks, where a new one goes. -->
      <AddTask
        id="new-tag-task"
        label={t("Add a task with this tag")}
        {writes}
        {place}
        rowBase={{ groups: [tag.id], tags: [{ id: tag.id, path: tag.path, state: tag.state, inherited: false }] } as Partial<Row>}
      />
    {/if}
    {#each group.children as child (child.id)}
      {@render outlineNode(child, rootId)}
    {/each}
  </section>
{/snippet}

<svelte:window {onkeydown} />

{#if tag}
  {#if tag.ancestors.length > 0}
    <p class="lede tag-ancestors">
      {#each tag.ancestors as ancestor, index (ancestor.id)}
        {#if index > 0}<span aria-hidden="true">›</span>{/if}
        <Link href={paths.tag(ancestor.id)}>{ancestor.name}</Link>
      {/each}
    </p>
  {/if}

  <div class="page-heading">
    <div class="page-heading__main">
      <h1>{tag.name}</h1>
    </div>
    <LayoutSwitch id="tag-layout" layout={tag.layout} onchange={setLayout} />
    {#if !inspected}
      <button type="button" class="page-heading__details" onclick={() => inspect("tag", tag.id)}>
        <Info class="icon" />
        {t("Details")}
      </button>
    {/if}
  </div>

  {#if stateNote()}<p class="lede">{stateNote()}</p>{/if}
  <p class="actions">
    {#if tag.state !== "on_hold"}
      <button type="button" onclick={() => setState("on_hold")}>{t("Put on hold")}</button>
    {/if}
    {#if tag.state !== "dropped"}
      <button type="button" onclick={() => setState("dropped")}>{t("Drop")}</button>
    {/if}
    {#if tag.state !== "active"}
      <button type="button" onclick={() => setState("active")}>{t("Activate")}</button>
    {/if}
  </p>

  {#key tag.id}
    {#if board}
      <Board
        bind:this={boardView}
        boardId="tag-board"
        newTaskId="new-tag-task"
        rowBase={tagRow}
        {tasks}
        {done}
        {sections}
        writes={boardWrites}
        {sectionWrites}
        {place}
      />
    {:else if groups}
      {@render outlineNode(groups, tag.id)}
    {/if}

    <h2>{t("Tags inside")}</h2>
    <PageOutline
      id="tag-outline"
      listId="tag-children"
      rows={tag.children}
      rootId={tag.id}
      label={t("Tags inside")}
      {current}
    />

    <AddForm id="new-child-tag" name="name" label={t("New tag inside")} failed={t("Could not add tag.")} icon={Tag} onadd={addTag} />
  {/key}
{/if}
