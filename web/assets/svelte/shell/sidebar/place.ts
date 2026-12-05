// Where a drop puts a row in a flat outline (rows in outline order, each
// with its depth), as the LiveView outline hook worked it out. The server
// makes the move (MarskalWeb.Shell.NavController.place/2).
import type { Instruction } from "@atlaskit/pragmatic-drag-and-drop-hitbox/tree-item"
import type { Place, Row } from "./types"

/** The index of the row `index` is in, or -1 at the top. */
export function parentIndex(rows: Row[], index: number): number {
  const depth = rows[index]!.depth
  for (let i = index - 1; i >= 0; i--) if (rows[i]!.depth < depth) return i
  return -1
}

/** The sibling just above row `index`, passing over `skip` (the dragged row). */
function siblingAbove(rows: Row[], index: number, skip: string): Row | null {
  const depth = rows[index]!.depth
  for (let i = index - 1; i >= 0; i--) {
    const row = rows[i]!
    if (row.depth < depth) return null
    if (row.depth === depth && row.id !== skip) return row
  }
  return null
}

const parentId = (rows: Row[], index: number) => rows[parentIndex(rows, index)]?.id ?? null

/** Whether row `index` is row `ancestor` or below it. */
export function within(rows: Row[], index: number, ancestor: number): boolean {
  for (let at = index; at >= 0; at = parentIndex(rows, at)) if (at === ancestor) return true
  return false
}

/** Where the row stands now. */
export function placeOf(rows: Row[], index: number): Place {
  return { parent_id: parentId(rows, index), after: siblingAbove(rows, index, rows[index]!.id) }
}

/** Where the dragged row goes, dropped on row `target` as `instruction` says. */
export function placeFor(rows: Row[], target: number, instruction: Instruction, dragged: string): Place | null {
  const row = rows[target]!
  switch (instruction.type) {
    case "reorder-above":
      return { parent_id: parentId(rows, target), after: siblingAbove(rows, target, dragged) }
    case "reorder-below":
      return { parent_id: parentId(rows, target), after: row }
    case "make-child":
      return { parent_id: row.id, after: null }
    case "reparent": {
      let ancestor = target
      for (let level = instruction.currentLevel; level > instruction.desiredLevel; level--) {
        const parent = parentIndex(rows, ancestor)
        if (parent < 0) break
        ancestor = parent
      }
      return { parent_id: parentId(rows, ancestor), after: rows[ancestor]! }
    }
    case "instruction-blocked":
      return null
  }
}
