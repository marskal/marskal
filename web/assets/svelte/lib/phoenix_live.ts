// Inertia's live props over Phoenix Channels: a transport that joins a
// channel for each topic a live prop listens on (inertia_live/2 on the
// server), and leaves it when none does. The adapter's README gives the
// same transport; it lives here until @inertiajs/core has one.
import type { LiveTransport } from "@inertiajs/core"
import type { Channel, Socket } from "phoenix"

/** Sent as X-Socket-Id: the server marks this page's writes with it. */
export const socketId = crypto.randomUUID()

export function phoenixLive(socket: Socket): LiveTransport {
  const channels = new Map<string, { channel: Channel; count: number }>()

  return {
    socketId: () => socketId,

    subscribe({ name, params }, event, handler) {
      let entry = channels.get(name)
      if (!entry) {
        const channel = socket.channel(name, params ?? {})
        channel.join()
        entry = { channel, count: 0 }
        channels.set(name, entry)
      }
      const joined = entry
      joined.count++
      const ref = joined.channel.on(event, handler)

      return () => {
        joined.channel.off(event, ref)
        if (--joined.count === 0) {
          joined.channel.leave()
          channels.delete(name)
        }
      }
    },

    // Inertia reloads every live prop when a dropped connection returns.
    onStatusChange(callback) {
      const refs = [
        socket.onOpen(() => callback(true)),
        socket.onClose(() => callback(false)),
        socket.onError(() => callback(false)),
      ]
      return () => socket.off(refs)
    },
  }
}
