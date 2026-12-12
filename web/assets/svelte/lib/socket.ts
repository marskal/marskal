// The page's socket (MarskalWeb.ChangesSocket): live props listen on it,
// and the shell's search asks over it (lib/search.ts). Phoenix hands the
// socket the session only with the CSRF token.
import { Socket } from "phoenix"
import { watchConnection } from "./connection.svelte"

const csrfToken = document.querySelector<HTMLMetaElement>('meta[name="csrf-token"]')?.content ?? ""

export const socket = new Socket("/next/socket", { params: { _csrf_token: csrfToken } })
watchConnection(socket)
socket.connect()
