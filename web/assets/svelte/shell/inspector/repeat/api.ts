// The repeat panel's requests (MarskalWeb.Shell.RepeatController). Writes go
// through lib/live.ts's `write`, which swaps the inspector prop they answer
// with and reloads the page's live props. The draft and History are reads.
import type { Attachment } from "svelte/attachments"
import { write } from "../../../lib/live"
import type { Dialog, History, RepeatKind } from "./types"

export const repeatUrl = (kind: RepeatKind, id: string, action = "") =>
  `/next/shell/repeat/${kind}/${encodeURIComponent(id)}${action ? `/${action}` : ""}`

export type Answer<T> = { ok: true; value: T } | { ok: false; error: string | null }

function errorOf(errors: Record<string, string>): string | null {
  return errors.repeat ?? Object.values(errors)[0] ?? null
}

/** The draft after `body`'s form values or row change, with the dates it gives. */
export async function draft(kind: RepeatKind, id: string, body: Record<string, unknown>): Promise<Answer<Dialog>> {
  const result = await write(repeatUrl(kind, id, "draft"), body)
  return result.ok
    ? { ok: true, value: result.data.repeat_dialog as Dialog }
    : { ok: false, error: errorOf(result.errors) }
}

export async function history(kind: RepeatKind, id: string): Promise<Answer<History>> {
  try {
    const response = await fetch(repeatUrl(kind, id, "history"), { headers: { accept: "application/json" } })
    const data = await response.json()
    return response.ok
      ? { ok: true, value: data.repeat_history as History }
      : { ok: false, error: errorOf(data.errors ?? {}) }
  } catch {
    return { ok: false, error: null }
  }
}

/** A write; the inspector it answers with replaces the panel's props. */
export async function change(
  kind: RepeatKind,
  id: string,
  action: "" | "pause" | "resume",
  body: unknown = {},
  method: "POST" | "DELETE" = "POST",
): Promise<Answer<null>> {
  const result = await write(repeatUrl(kind, id, action), body, { reload: true, method })
  return result.ok ? { ok: true, value: null } : { ok: false, error: errorOf(result.errors) }
}

/**
 * A modal dialog, shown while it is on the page. Esc stops at the dialog,
 * so it does not also close the inspector, and asks as Cancel does; a
 * dialog the browser closed some other way cancels too.
 */
export function modal(cancel: () => void): Attachment<HTMLDialogElement> {
  return (dialog) => {
    const keydown = (event: KeyboardEvent) => {
      if (event.key === "Escape") event.stopPropagation()
    }
    const onCancel = (event: Event) => {
      event.preventDefault()
      cancel()
    }
    dialog.addEventListener("keydown", keydown)
    dialog.addEventListener("cancel", onCancel)
    dialog.addEventListener("close", cancel)
    dialog.showModal()

    return () => {
      dialog.removeEventListener("keydown", keydown)
      dialog.removeEventListener("cancel", onCancel)
      dialog.removeEventListener("close", cancel)
    }
  }
}
