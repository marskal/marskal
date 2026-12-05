# 0043. Noctalia plugin

## Status

Accepted

## Context

The agenda is already on the phone, as a widget that lists today and
marks a task Done ([ADR 0029](0029-ios-app.md)). On the desktop the same
list should sit on the Noctalia bar: a count, and a panel that can check
a task off.

Noctalia plugins are Luau, one isolated VM per entry. They can draw a bar
widget and a panel, and they can run a program. They cannot link
`core/replica`. A client that shows or edits tasks is supposed to link
that library ([ADR 0018](0018-rust-client-sync-library.md),
[ADR 0039](0039-replica-and-rules.md)). Reimplementing the agenda, or
calling the sync API from the plugin, would be a second copy of the
rules and a second OAuth grant.

The terminal client already keeps the replica, the grant, and `--json`
([ADR 0020](0020-terminal-client.md)). `World::agenda` is the same read
the iOS widget uses. The command line did not expose it.

## Decision

A plugin in **`clients/noctalia`**, id `marskal/tasks`. It is a shell
around the `marskal` binary. It does not link the replica, it does not
read the SQLite file, and it does not get an OAuth client.

- **`marskal agenda`** prints today's agenda, earliest first, and counts
  for the agenda, overdue, the inbox, and flagged. `--json` adds
  `at_unix` on each item and the database path. Today is this device's
  clock, as on the iOS widget. The inbox count is open inbox tasks that
  are not deferred, subtasks included, as the sidebar badge counts them.
- The plugin's service runs `marskal --offline --json agenda` when the
  database or its WAL file changes, and `marskal sync` on a slow
  interval. `--offline` keeps a poll from taking the token lock. Marking
  Done is a normal `marskal done`, which syncs.
- The bar widget shows the agenda count, the inbox count, or both. A
  click opens the panel. The panel lists today's agenda and marks a task
  Done. The bar itself does not complete a task.
- It installs as a Noctalia **path source** pointed at
  `clients/noctalia`. The directory is a plugin catalog: `tasks/` holds
  the plugin whose id ends in `/tasks`. The version in `plugin.toml`
  and `catalog.toml` is the shared Marskal version (`tools/scripts/set-version`).

## Consequences

- The plugin works only where `marskal` is on `PATH` and signed in, and
  only once that binary includes `agenda`.
- A new changelog component, **Noctalia**, covers what the plugin shows.
  [ADR 0038](0038-changelog-and-releases.md) gains that row.
- Another desktop shell would get the same treatment: a thin UI over
  `marskal agenda` and `marskal done`, not a new sync client.
