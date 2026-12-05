// Spike: the Inertia app. Each server-rendered page names a component here.
import { createInertiaApp } from "@inertiajs/svelte"
import { Socket } from "phoenix"
import { phoenixLive } from "./lib/phoenix_live"
import * as ProjectShow from "./pages/Projects/Show.svelte"

// esbuild has no import.meta.glob, so pages are listed by hand. Inertia
// wants the module (its `default`), not the component.
const pages = {
  "Projects/Show": ProjectShow,
}

// The page's CSP nonce, from the inline script the layout gives one. The
// progress bar injects a <style> that needs it.
const nonce = document.querySelector<HTMLScriptElement>("script[nonce]")?.nonce
const csrfToken = document.querySelector<HTMLMetaElement>('meta[name="csrf-token"]')?.content ?? ""

// Live props listen here (MarskalWeb.SpikeSocket). Phoenix hands the socket
// the session only with the CSRF token.
const socket = new Socket("/spike/socket", { params: { _csrf_token: csrfToken } })
socket.connect()

createInertiaApp({
  resolve: (name) => pages[name as keyof typeof pages],
  nonce,
  // Phoenix reads the CSRF token from this header (the adapter's README).
  http: { xsrfHeaderName: "x-csrf-token" },
  // A burst of changes (a project and its tasks) becomes one reload.
  live: { transport: phoenixLive(socket), throttle: 100 },
})
