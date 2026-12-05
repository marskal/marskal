// Spike: task writes without a page visit.
//
// `write` posts JSON and swaps the props its answer carries in with
// `router.replaceProp`: one round trip, no redirect, no page visit. It sends
// the page's socket id, so the server marks the change as this page's and
// the live props (lib/phoenix_live.ts) skip its echo.
import { router } from "@inertiajs/svelte"
import { socketId } from "./phoenix_live"

type Errors = Record<string, string>

let latest = 0

const csrfToken = () => document.querySelector<HTMLMetaElement>('meta[name="csrf-token"]')?.content ?? ""

export async function write(url: string, body: unknown): Promise<{ ok: true } | { ok: false; errors: Errors }> {
  const seq = ++latest

  try {
    const response = await fetch(url, {
      method: "POST",
      headers: { "content-type": "application/json", "x-csrf-token": csrfToken(), "x-socket-id": socketId },
      body: JSON.stringify(body),
    })
    const data = await response.json()
    if (!response.ok) return { ok: false, errors: data.errors ?? {} }

    // An older answer than one already on its way is stale.
    if (seq === latest) for (const [name, value] of Object.entries(data)) router.replaceProp(name, value)
    return { ok: true }
  } catch {
    return { ok: false, errors: {} }
  }
}
