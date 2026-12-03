# 0043. Inertia and Svelte for the web UI

## Status

Proposed

Amends [ADR 0016](0016-elixir-phoenix-web.md): its UI layer (LiveView,
HEEx function components) for the pages this ADR moves. Phoenix, Ecto,
Oban, the contexts, and the write path stay. Amends
[ADR 0012](0012-viewcomponent-scoped-css.md)'s isolation rule for
Svelte components, which scope their own styles.

## Context

The web app is LiveView (ADR 0016). For forms and plain pages that has
held up. For the pages people work in all day, the outline, the
inspector, Go to, the keymap (ADR 0031), it has not:

- **State lives in three places.** Socket assigns on the server, local
  state in TypeScript hooks, and the DOM that LiveView patches under those
  hooks. One interaction crosses all three and the network between them.
  The app has 18 colocated hooks; `task_components.ex` alone has a dozen
  `pushEvent`/`handleEvent` crossings, and `inspector_panel.ex` is 2,160
  lines.
- **Every interaction waits for the server.** On a fast line that is
  invisible. With the browser's Good 3G throttling, checking a task on the
  LiveView project page has an appreciable delay. Making it instant means
  optimistic state in hooks, which is the first problem again.
- **What comes next makes both worse.** Boards with cards moving between
  sections (ADR 0041), drag and indent in the outliner, and live updates
  once sharing arrives (ADR 0003) all want fast state in the browser.

### Options

- **Keep LiveView** and move more state into hooks. No migration, but the
  cost above grows with each feature.
- **LiveSvelte**: Svelte components inside LiveViews, over the same
  socket. Keeps one round trip per event and server push. A community
  library hooked into LiveView's DOM patching: a small project within a
  small ecosystem, and hard to take over if it stalls.
- **Inertia with Svelte**: the server answers each route with a component
  name and props; the component owns the UI. Inertia's core and its Svelte
  adapter are maintained with Laravel's backing. The Phoenix adapter
  (`inertia` on Hex) is official too, smaller, and thin enough to maintain
  ourselves if it had to be.
- **The web app as a replica shell**: `core/replica` compiled to WASM,
  SQLite in OPFS, the UI rendering from local data (ADR 0018, 0039).
  Instant and offline, and one client model across shells. Reverses ADR
  0014's "the web app stays online" and is the largest change. Inertia
  does not rule it out (below).
- **Laravel for Rust** (with its Inertia support): rewrites the server,
  not the UI, on a 0.x framework. Not considered further.

### Spike

The project page was built with Inertia 3 and Svelte 5 beside the
LiveView one (branch `spike/inertia-project-page`, `/spike/projects/:id`):
the outline with collapse, checking tasks off, adding tasks, the counts,
the empty states, project Done/Drop/Reopen. Findings:

- The page is one Svelte file with one state model: props in, local
  state, writes out. No hooks, no `phx-update="ignore"`.
- With optimistic updates it feels as smooth as LiveView on a good line
  and clearly faster on Good 3G.
- Inertia's own write path is a POST, a redirect, and a GET: two round
  trips. A JSON request that answers with the fresh props, swapped in
  with `router.replaceProp`, is one, like a LiveView event.
- Server push works with a plain Phoenix Channel on `Marskal.Changes`,
  the broadcasts LiveViews get: the page reloads only the props that may
  show the change. A change in another session showed in about 0.3 s.
  The Phoenix adapter does not yet support Inertia 3's live props, the
  built-in mechanism for this.
- Racing answers are the page's to handle: only the latest write's
  answer is applied, and a row changed on the page stays until the user
  leaves (as `MarskalWeb.TaskList` does on the server).
- The production bundle (Inertia, Svelte, the page) is 69 KB gzipped.

## Decision

### Which pages

The pages people work in move to Inertia with Svelte 5, route by route:
the project page, the task lists (Open, Inbox, Agenda, Flagged, tags,
folders), the inspector, Go to, and Review. LiveView stays for pages that
are forms or flows: sign-in and account settings, imports, OAuth consent
and device verification, LiveDashboard. Both live in one app until the
move is done, and a page moves whole.

### Server

- A page is a controller action that loads through the contexts and
  answers with `render_inertia`. Props are plain maps built in
  `MarskalWeb`: what the page shows, already derived (effective dates and
  tags, dates formatted in the user's zone and locale per ADR 0027), never
  Ecto structs.
- Writes still go through the context functions and `Changes.apply/4`
  (ADR 0014, 0016). A client-named id (ADR 0011) lets an optimistic row be
  the real one.
- **Frequent writes** (state, title, move, rank, dates) are JSON requests
  that answer with the props they may have changed: one round trip.
  **Navigation-like writes** (a project resolved, a page left) may be
  Inertia visits.
- **Push**: one channel per user on the `Marskal.Changes` topic, joined
  with the session (the CSRF token in the connect params, as LiveView's
  socket). An event names what changed; the page reloads the props that
  may show it, throttled and paused while hidden. The broadcast and the
  write's answer carry the change-feed cursor, so a page skips the echo
  of its own write.

### Client

- Svelte 5 with runes. Scripts are `lang="ts"`; Svelte strips types the
  way the erasable-syntax rule (AGENTS.md) already requires.
- Styles are the component's own `<style>`, scoped by Svelte, using the
  tokens on `:root`. No Tailwind, no UI kit (ADR 0012, 0016).
- Icons from `@lucide/svelte`, the same set as `lucide_icons`.
- Pure rules the server also has (rank, dates, path search) are not
  rewritten in TypeScript. Where a page needs one before the server
  answers, that is a reason to bring in `core/rules` as WASM, not a port.

### Text

Svelte has no Gettext. Text stays in the Gettext catalogues (ADR 0028),
and `mix precommit` still extracts it. Until a client catalogue exists, a
page's strings are translated by its controller and passed as a prop;
plurals are formatted where the count is. A client catalogue, built from
the `.po` files, replaces that before many pages have moved.

### Build

esbuild's plugin API is needed for Svelte, which the Hex esbuild binary
does not offer. The Svelte bundle is built by esbuild from npm with
`esbuild-svelte`, from a Node script that `mix assets.build`,
`assets.deploy`, and the dev watcher run. The Nix package build runs the
same script, with esbuild pointed at nixpkgs' binary.

### Toward the replica

Svelte components take their data as props. A page that later needs to
work offline or without waiting, the outline first, can feed the same
components from `core/replica` in WASM instead of from the server. That
is a separate decision, and this one does not make it harder.

## Consequences

- One UI model for the busy pages, in one language at the boundary the
  page draws: props in, writes out. Optimistic updates are ordinary
  component state.
- Two UI stacks during the move, and HEEx and Svelte versions of shared
  pieces (task row, date fields) until the last list moves.
- The server keeps no per-page state. What LiveView did in its process
  (ordering of answers, rows kept after a change) is the page's job.
- Live updates are built, not given: a channel, the cursor in broadcasts
  and answers, reload throttling. Contributing live-prop support to the
  Phoenix adapter would replace most of it.
- `.svelte` files are not type-checked: `svelte-check` does not support
  TypeScript 7 yet. `.ts` files are. Revisit when it does.
- The npm `dependencies` grow by Svelte and Inertia; esbuild and
  `esbuild-svelte` are build dependencies the Nix build must install.
- AGENTS.md changes when this is accepted: the UI rule, the JavaScript
  rule, and where page code lives (`assets/svelte/`).
- Tests: controller tests for props and writes (`Inertia.Testing`),
  channel tests for push. Browser-level tests for optimistic behavior are
  new and still to be chosen.

### Open questions

- The client catalogue's format and how it is loaded per locale.
- Whether to contribute live props to the Phoenix adapter or keep the
  channel.
- Browser tests: Playwright beside ExUnit, or Wallaby.
