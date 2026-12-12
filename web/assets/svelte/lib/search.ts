// Search as the user types, over the page's socket (MarskalWeb.SearchChannel,
// ADR 0033): `open` loads the targets on the server once, and each `query`
// matches them there in memory. Only the latest answer counts: an older one
// comes back as null, and so does a failure. A query the server cannot
// answer, because its targets went with a reconnect, opens again first.
import { page } from "@inertiajs/svelte"
import type { Channel } from "phoenix"
import type { SharedProps } from "./types"
import { socket } from "./socket"

let channel: Channel | null = null

function joined(): Channel {
  if (!channel) {
    const { user } = page.props as unknown as SharedProps
    channel = socket.channel(`search:${user.id}`)
    channel.join()
  }
  return channel
}

type Reply<T> = { ok: true; value: T } | { ok: false; reason: string | null }

function push<T>(event: string, payload: object): Promise<Reply<T>> {
  return new Promise((resolve) => {
    joined()
      .push(event, payload, 10000)
      .receive("ok", (value) => resolve({ ok: true, value: value as T }))
      .receive("error", (error) => resolve({ ok: false, reason: (error as { reason?: string }).reason ?? null }))
      .receive("timeout", () => resolve({ ok: false, reason: null }))
  })
}

export type Search<T> = {
  /** Loads the targets, and answers what a blank query shows. */
  open(payload?: object): Promise<T | null>
  query(text: string): Promise<T | null>
}

/** A search over `kind`'s targets ("go_to", "location"). */
export function search<T>(kind: string): Search<T> {
  let opened: object = {}
  let latest = 0

  const latestOnly = async (reply: Promise<Reply<T>>): Promise<T | null> => {
    const seq = ++latest
    const answer = await reply
    return answer.ok && seq === latest ? answer.value : null
  }

  return {
    open(payload = {}) {
      opened = payload
      return latestOnly(push<T>(`${kind}:open`, payload))
    },
    query(text) {
      return latestOnly(
        push<T>(`${kind}:query`, { query: text }).then(async (answer) => {
          if (answer.ok || answer.reason !== "closed") return answer
          await push<T>(`${kind}:open`, opened)
          return push<T>(`${kind}:query`, { query: text })
        }),
      )
    },
  }
}
