// Writes without a page visit (ADR 0042).
//
// `write` posts JSON and swaps the props its answer carries in with
// `router.replaceProp`: one round trip, no redirect, no page visit. It sends
// the page's socket id, so the server marks the change as this page's and
// the live props (lib/phoenix_live.ts) skip its echo.
//
// A write from the shell (the sidebar, the inspector, quick capture) may
// change what the page shows, which its answer does not carry: pass
// `reload: true`, and the page's live props reload after it.
import { page, router } from "@inertiajs/svelte"
import { socketId } from "./phoenix_live"

type Errors = Record<string, string>
export type WriteResult = { ok: true; data: Record<string, unknown> } | { ok: false; errors: Errors }

let latest = 0

const csrfToken = () => document.querySelector<HTMLMetaElement>('meta[name="csrf-token"]')?.content ?? ""

export async function write(
  url: string,
  body: unknown,
  { reload = false, method = "POST" }: { reload?: boolean; method?: "POST" | "DELETE" } = {},
): Promise<WriteResult> {
  const seq = ++latest

  try {
    const response = await fetch(url, {
      method,
      headers: {
        "content-type": "application/json",
        accept: "application/json",
        "x-csrf-token": csrfToken(),
        "x-socket-id": socketId,
      },
      body: JSON.stringify(body),
    })
    const data = response.status === 204 ? {} : await response.json()
    if (!response.ok) return { ok: false, errors: data.errors ?? {} }

    // An older answer than one already on its way is stale.
    if (seq === latest) {
      for (const [name, value] of Object.entries(data)) if (name in page.props) router.replaceProp(name, value)
    }
    if (reload) reloadLive()
    return { ok: true, data }
  } catch {
    return { ok: false, errors: {} }
  }
}

/** Reloads every live prop the page has: what a change may show in. */
export function reloadLive() {
  const only = Object.keys(page.liveProps ?? {})
  if (only.length) router.reload({ only })
}
