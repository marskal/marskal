// What a drag carries, for every surface that drags (Pragmatic drag and
// drop): task outlines, boards, and the sidebar's outlines. A drag says only
// what moves and where it started; a drop target decides what a drop on it
// means, so a new kind of target needs no change to what drags.
//
// - `task`: a task row or a board card. `from` is the element id of the
//   list or board it left.
// - `section`: a project's section heading.
// - `nav`: a folder, project, or tag row in an outline of them. `from` is
//   that outline's element id, since one record can show in two outlines.
type Data = Record<string | symbol, unknown>

export type Dragged =
  | { kind: "task"; id: string; from: string }
  | { kind: "section"; id: string }
  | { kind: "nav"; type: "folder" | "project" | "tag"; id: string; from: string }

export type Kind = Dragged["kind"]

const key = "dragged"

/** A draggable's initial data, for `getInitialData`. */
export const dragData = (dragged: Dragged): Data => ({ [key]: dragged })

/** What a drag carries, when it is of `kind`: from a source's data. */
export function draggedOf<K extends Kind>(data: Data, kind: K): Extract<Dragged, { kind: K }> | null {
  const dragged = data[key] as Dragged | undefined
  return dragged?.kind === kind ? (dragged as Extract<Dragged, { kind: K }>) : null
}
