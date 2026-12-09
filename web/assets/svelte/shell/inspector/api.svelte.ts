// The inspector's calls to MarskalWeb.Shell.InspectorController.
//
// `save` is a write: it answers with the fresh `inspector` and `nav`, which
// `write` swaps in, and the page's live props reload after it, since an edit
// here may show in the page. A refused save shows its message at the top of
// the form, as the LiveView inspector did, until a save goes through.
//
// `ask` is a read the server answers because it holds the rule (tag and
// location search, what a typed date reads as, the calendar). Only the
// latest answer on a channel counts: an older one comes back as null.
import { write, type WriteResult } from "../../lib/live"
import { socketId } from "../../lib/phoenix_live"
import { t } from "../../lib/text"

const base = "/next/shell/inspector"

/** The form's error line: the latest refused save's message. */
export const status = $state({ error: "" })

export async function save(
  path: string,
  body: Record<string, unknown> = {},
  { method = "POST" }: { method?: "POST" | "DELETE" } = {},
): Promise<WriteResult> {
  const result = await write(`${base}/${path}`, body, { reload: true, method })
  if (result.ok) status.error = ""
  else if (result.errors.message) status.error = result.errors.message
  else if (Object.keys(result.errors).length === 0) status.error = t("Could not save.")
  return result
}

const csrfToken = () => document.querySelector<HTMLMetaElement>('meta[name="csrf-token"]')?.content ?? ""
const latest = new Map<string, number>()

export async function ask<T>(path: string, body: Record<string, unknown>, channel = path): Promise<T | null> {
  const seq = (latest.get(channel) ?? 0) + 1
  latest.set(channel, seq)

  try {
    const response = await fetch(`${base}/${path}`, {
      method: "POST",
      headers: {
        "content-type": "application/json",
        accept: "application/json",
        "x-csrf-token": csrfToken(),
        "x-socket-id": socketId,
      },
      body: JSON.stringify(body),
    })
    if (!response.ok) return null
    const data = (await response.json()) as T
    return latest.get(channel) === seq ? data : null
  } catch {
    return null
  }
}

/**
 * The inspector a save answered with. `write` swaps it in too, but Inertia
 * applies that a little later, so a field that shows the saved value at
 * once reads it from here.
 */
export function answered<T>(result: WriteResult): T | null {
  return result.ok ? ((result.data.inspector as T | undefined) ?? null) : null
}
