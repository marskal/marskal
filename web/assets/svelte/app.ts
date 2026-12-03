// Spike: the Inertia app. Each server-rendered page names a component here.
import { createInertiaApp } from "@inertiajs/svelte"
import * as ProjectShow from "./pages/Projects/Show.svelte"

// esbuild has no import.meta.glob, so pages are listed by hand. Inertia
// wants the module (its `default`), not the component.
const pages = {
  "Projects/Show": ProjectShow,
}

// The page's CSP nonce, from the inline script the layout gives one. The
// progress bar injects a <style> that needs it.
const nonce = document.querySelector<HTMLScriptElement>("script[nonce]")?.nonce

createInertiaApp({
  resolve: (name) => pages[name as keyof typeof pages],
  nonce,
  // Phoenix reads the CSRF token from this header (the adapter's README).
  http: { xsrfHeaderName: "x-csrf-token" },
})
