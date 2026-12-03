// Spike: how an Inertia page stays current without a LiveView.
//
// - `write` posts JSON and swaps the props its answer carries in with
//   `router.replaceProp`: one round trip, no redirect, no page visit.
// - `listen` joins MarskalWeb.SpikeChangesChannel and reloads the given
//   props when the user's data changes elsewhere (the CLI, a phone, another
//   tab), as a LiveView's handle_info would.
import { router } from "@inertiajs/svelte"
import { Socket } from "phoenix"

type Errors = Record<string, string>

let inFlight = 0
let latest = 0
// A change arrived while it could not be shown: during a write, whose
// answer may predate it, or while the tab was hidden.
let missed = false
let reloadProps: string[] = []

const csrfToken = () => document.querySelector<HTMLMetaElement>('meta[name="csrf-token"]')?.content ?? ""

export async function write(url: string, body: unknown): Promise<{ ok: true } | { ok: false; errors: Errors }> {
  const seq = ++latest
  inFlight++

  try {
    const response = await fetch(url, {
      method: "POST",
      headers: { "content-type": "application/json", "x-csrf-token": csrfToken() },
      body: JSON.stringify(body),
    })
    const data = await response.json()
    if (!response.ok) return { ok: false, errors: data.errors ?? {} }

    // An older answer than one already on its way is stale.
    if (seq === latest) for (const [name, value] of Object.entries(data)) router.replaceProp(name, value)
    return { ok: true }
  } catch {
    return { ok: false, errors: {} }
  } finally {
    inFlight--
    if (inFlight === 0 && missed) reload()
  }
}

function reload() {
  if (inFlight > 0 || document.hidden) {
    missed = true
    return
  }
  missed = false
  router.reload({ only: reloadProps })
}

/** Reloads `props` on a change from elsewhere. Returns the teardown. */
export function listen(props: string[]): () => void {
  reloadProps = props
  // Phoenix hands the socket the session only with the CSRF token.
  const socket = new Socket("/spike/socket", { params: { _csrf_token: csrfToken() } })
  const channel = socket.channel("changes")
  let timer: number | undefined
  let opened = false

  // A burst of changes (a project and its tasks) becomes one reload.
  channel.on("change", () => {
    clearTimeout(timer)
    timer = window.setTimeout(reload, 100)
  })

  // Back after a dropped connection, events may have been lost.
  socket.onOpen(() => {
    if (opened) reload()
    opened = true
  })

  const onVisible = () => {
    if (!document.hidden && missed) reload()
  }
  document.addEventListener("visibilitychange", onVisible)

  socket.connect()
  channel.join()

  return () => {
    clearTimeout(timer)
    document.removeEventListener("visibilitychange", onVisible)
    channel.leave()
    socket.disconnect()
  }
}
