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
