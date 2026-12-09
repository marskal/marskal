// A new task being typed (ADR 0031): into a list's add field, or into the
// row `o` and `O` open in an outline. While it has a title, the inspector
// shows it in "New task" mode (MarskalWeb.NewTaskDraft, and the outline's
// new row in MarskalWeb.Outline), and its title there is the same string.
//
// The list owns the draft and saves it; the inspector only shows it and
// calls back. The client names the task (ADR 0011), so the inspector's
// form for the draft is the saved task's form too: once the inspector's
// props show that id, the draft ends and the same fields, with the same
// `inspector-task-*` ids, go on editing the saved task.

/** Where the list files the new task, which the inspector shows. */
export type DraftPlace = {
  project_id?: string | null
  inbox?: boolean
  parent_id?: string | null
  tag_ids?: string[]
}

export type Draft = {
  /** The id the task is saved under. */
  id: string
  title: string
  place: DraftPlace
  /** The id of the field the list's copy of the title is in. */
  fieldId: string
  /** The task is on its way; the inspector waits for the saved one. */
  saving: boolean
  /** Enter in the inspector's copy: saved, as Enter in the list's. */
  submit: () => void
  /**
   * Leaving the title with text in it: saved, and the inspector edits the
   * task. Focus stays where it went, as the saved task has the same form.
   */
  commit: () => void
  /** Escape, the inspector's close, or leaving an empty title. */
  cancel: (refocus?: boolean) => void
}

export const drafting: { draft: Draft | null } = $state({ draft: null })

/** Starts a draft, which the inspector then shows; it replaces any other. */
export function startDraft(init: Omit<Draft, "saving">): Draft {
  const draft: Draft = $state({ ...init, saving: false })
  drafting.draft = draft
  return draft
}

/** Ends `draft`, if it is still the one shown. */
export function endDraft(draft: Draft | null) {
  if (draft && drafting.draft?.id === draft.id) drafting.draft = null
}
