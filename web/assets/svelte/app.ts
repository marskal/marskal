// The Inertia app (ADR 0043). Each server-rendered page names a component
// here, and renders inside the persistent shell.
import { createInertiaApp } from "@inertiajs/svelte"
import { Socket } from "phoenix"
import { watchConnection } from "./lib/connection.svelte"
import { phoenixLive } from "./lib/phoenix_live"
import * as Agenda from "./pages/Agenda.svelte"
import * as Inbox from "./pages/Inbox.svelte"
import * as Open from "./pages/Open.svelte"
import * as FolderShow from "./pages/Folders/Show.svelte"
import * as ProjectShow from "./pages/Projects/Show.svelte"
import * as TagShow from "./pages/Tags/Show.svelte"
import * as TagUntagged from "./pages/Tags/Untagged.svelte"
import * as ReviewIndex from "./pages/Review/Index.svelte"
import Shell from "./shell/Shell.svelte"

// esbuild has no import.meta.glob, so pages are listed by hand. Inertia
// wants the module (its `default`), not the component.
const pages = {
  "Projects/Show": ProjectShow,
  Open,
  Inbox,
  Agenda,
  "Tags/Show": TagShow,
  "Tags/Untagged": TagUntagged,
  "Folders/Show": FolderShow,
  "Review/Index": ReviewIndex,
}

// The page's CSP nonce, from the inline script the layout gives one. The
// progress bar injects a <style> that needs it.
const nonce = document.querySelector<HTMLScriptElement>("script[nonce]")?.nonce
const csrfToken = document.querySelector<HTMLMetaElement>('meta[name="csrf-token"]')?.content ?? ""

// Live props listen here (MarskalWeb.ChangesSocket). Phoenix hands the
// socket the session only with the CSRF token.
const socket = new Socket("/next/socket", { params: { _csrf_token: csrfToken } })
watchConnection(socket)
socket.connect()

createInertiaApp({
  resolve: (name) => pages[name as keyof typeof pages],
  // Every page renders in the shell, which stays mounted across visits.
  layout: () => Shell,
  nonce,
  // Phoenix reads the CSRF token from this header (the adapter's README).
  http: { xsrfHeaderName: "x-csrf-token" },
  // A burst of changes (a project and its tasks) becomes one reload.
  live: { transport: phoenixLive(socket), throttle: 100 },
})
