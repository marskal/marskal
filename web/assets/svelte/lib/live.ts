// Requests without a page visit (ADR 0043).
//
// `request` sends JSON to the server and reads its answer. It sends the
// page's socket id, so the server marks a change as this page's and the
// live props (lib/phoenix_live.ts) skip its echo.
//
// `write` is a request whose answer carries fresh props: it swaps them in
// with `router.replaceProp`. One round trip, no redirect, no page visit.
//
// A write from the shell (the sidebar, the inspector, quick capture) may
// change what the page shows, which its answer does not carry: pass
// `reload: true`, and the page's live props reload after it.
//
// A request the session no longer allows (signed out, here or in another
// tab, or the session expired) reloads the page, which takes the user to
// log in and back here afterwards, as a LiveView page does.
import { page, router } from "@inertiajs/svelte"
import { socketId } from "./phoenix_live"

type Errors = Record<string, string>
export type WriteResult = { ok: true; data: Record<string, unknown> } | { ok: false; errors: Errors }
type Method = "GET" | "POST" | "DELETE"

const csrfToken = () => document.querySelector<HTMLMetaElement>('meta[name="csrf-token"]')?.content ?? ""

/** Requests still on their way: a page with any is not reloaded under them. */
let inFlight = 0
export const busy = () => inFlight > 0

let leaving = false

export async function request(url: string, body?: unknown, { method }: { method?: Method } = {}): Promise<WriteResult> {
  const verb = method ?? (body === undefined ? "GET" : "POST")
  inFlight++

  try {
    const response = await fetch(url, {
      method: verb,
      headers: {
        ...(body === undefined ? {} : { "content-type": "application/json" }),
        accept: "application/json",
        "x-csrf-token": csrfToken(),
        "x-socket-id": socketId,
      },
      body: body === undefined ? undefined : JSON.stringify(body),
    })

    // 401: no user (MarskalWeb.UserAuth). 403: the CSRF token belongs to a
    // session that has ended.
    if (response.status === 401 || response.status === 403) {
      if (!leaving) {
        leaving = true
        window.location.reload()
      }
      return { ok: false, errors: {} }
    }

    const data = response.status === 204 ? {} : await response.json()
    if (!response.ok) return { ok: false, errors: data.errors ?? {} }
    return { ok: true, data }
  } catch {
    return { ok: false, errors: {} }
  } finally {
    inFlight--
  }
}

let latest = 0

export async function write(
  url: string,
  body: unknown,
  { reload = false, method = "POST" }: { reload?: boolean; method?: "POST" | "DELETE" } = {},
): Promise<WriteResult> {
  const seq = ++latest
  const result = await request(url, body, { method })
  if (!result.ok) return result

  // An older answer than one already on its way is stale.
  if (seq === latest) {
    for (const [name, value] of Object.entries(result.data)) if (name in page.props) router.replaceProp(name, value)
  }
  if (reload) reloadLive()
  return result
}

/** Reloads every live prop the page has: what a change may show in. */
export function reloadLive() {
  const only = Object.keys(page.liveProps ?? {})
  if (only.length) router.reload({ only })
}
