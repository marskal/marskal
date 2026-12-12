// Whether the live connection (MarskalWeb.ChangesSocket) is down, for the
// shell to say so, as LiveView's reconnecting notice does. A short
// drop, such as a server restart, says nothing.
import type { Socket } from "phoenix"

export const connection = $state({ lost: false })

const grace = 2000

export function watchConnection(socket: Socket) {
  let timer = 0
  const down = () => {
    if (!timer && !connection.lost) timer = window.setTimeout(() => (connection.lost = true), grace)
  }
  socket.onOpen(() => {
    window.clearTimeout(timer)
    timer = 0
    connection.lost = false
  })
  socket.onClose(down)
  socket.onError(down)
}
