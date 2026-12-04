// The project's tasks as a tree, from the flat rows in outline order.

export type Task = {
  id: string
  title: string
  state: "to_do" | "done" | "dropped"
  parent_id: string | null
  url: string | null
  flagged: boolean
  repeating: boolean
  deferred: boolean
  unavailable: boolean
  tags: { id: string; name: string; inherited: boolean }[]
  due: string | null
  overdue: boolean
  planned: string | null
}

export type Node = { task: Task; children: Node[] }

export function tree(tasks: Task[]): Node[] {
  const nodes = new Map(tasks.map((task) => [task.id, { task, children: [] as Node[] }]))
  const roots: Node[] = []

  for (const node of nodes.values()) {
    const parent = node.task.parent_id && nodes.get(node.task.parent_id)
    if (parent) parent.children.push(node)
    else roots.push(node)
  }

  return roots
}

/**
 * `fresh`, with the rows the user resolved on this page put back after the
 * row they followed in `shown`, so a slip can be undone in place. The same
 * rule as `MarskalWeb.TaskList.merge/4`, kept on the client.
 */
export function keepResolved(shown: Task[], fresh: Task[], resolved: Map<string, Task>): Task[] {
  const freshIds = new Set(fresh.map((task) => task.id))
  const after = new Map<string, Task[]>()
  let anchor = ""

  for (const task of shown) {
    const kept = !freshIds.has(task.id) && resolved.get(task.id)
    if (kept) after.set(anchor, [...(after.get(anchor) ?? []), kept])
    else if (freshIds.has(task.id)) anchor = task.id
  }

  return [...(after.get("") ?? []), ...fresh.flatMap((task) => [task, ...(after.get(task.id) ?? [])])]
}

/** Where a task goes: under `parent_id`, right after `after_id` (nil: first). */
export type Place = { parent_id: string | null; after_id: string | null }

/** Whether `id` is `ancestor` or below it. */
export function within(tasks: Task[], id: string, ancestor: string): boolean {
  const parents = new Map(tasks.map((task) => [task.id, task.parent_id]))
  for (let at: string | null | undefined = id; at; at = parents.get(at)) if (at === ancestor) return true
  return false
}

/**
 * `tasks`, in outline order, with `id` and its subtree moved to `place`:
 * what the server will answer, shown before it does.
 */
export function placeTask(tasks: Task[], id: string, { parent_id, after_id }: Place): Task[] {
  // Outline order puts a parent before its subtasks, so one pass finds them.
  const moving = new Set([id])
  for (const task of tasks) if (task.parent_id && moving.has(task.parent_id)) moving.add(task.id)

  const block = tasks.filter((task) => moving.has(task.id)).map((task) => (task.id === id ? { ...task, parent_id } : task))
  const rest = tasks.filter((task) => !moving.has(task.id))

  // After a sibling means after its subtree too; first means right below
  // the parent, or the top of the list.
  let index = 0
  if (after_id) {
    const subtree = new Set([after_id])
    index = rest.findIndex((task) => task.id === after_id) + 1
    while (index > 0 && index < rest.length && subtree.has(rest[index]!.parent_id ?? "")) subtree.add(rest[index++]!.id)
  } else if (parent_id) {
    index = rest.findIndex((task) => task.id === parent_id) + 1
  }

  return [...rest.slice(0, index), ...block, ...rest.slice(index)]
}
