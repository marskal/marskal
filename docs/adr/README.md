# Architecture decision records

This directory holds **ADRs** — durable decisions and their context.

- **`AGENTS.md`** (repo root): short, actionable rules for day-to-day work.
- **`docs/adr/`**: why we chose something, alternatives considered, consequences.

## Index

| ADR | Title | Status |
|-----|--------|--------|
| [0001](0001-record-architecture-decisions.md) | Record architecture decisions | Accepted |
| [0002](0002-single-postgres-database.md) | Single PostgreSQL app database | Accepted |
| [0003](0003-rails-auth-and-sharing.md) | Rails auth, multi-user, folder sharing | Accepted |
| [0004](0004-hosting-vps-nix.md) | VPS hosting (Nix); local = development | Accepted |
| [0005](0005-soft-gtd-nested-tags.md) | Soft-GTD and nested tags | Accepted |
| [0006](0006-task-defer-planned-due.md) | Defer, Planned, Due (tasks & projects) | Accepted |
| [0007](0007-recurrence.md) | Recurrence (anchor + interval rules) | Accepted; amended 2026-10-02 |
| [0008](0008-task-states.md) | Task & project states (To-Do, Done, Dropped) | Accepted |
| [0009](0009-structure-outliner-and-folders.md) | Nested tasks, flat projects, project folders | Accepted |
| [0010](0010-task-lists-and-phase1-defaults.md) | Task model, inbox boolean, Phase 1 defaults | Accepted; inbox amended by [0017](0017-inbox-location.md) |
| [0011](0011-uuidv7-primary-keys.md) | UUIDv7 primary keys | Accepted |
| [0012](0012-viewcomponent-scoped-css.md) | ViewComponent widgets with CSS `@scope` | Accepted; widgets superseded at the port by [0016](0016-elixir-phoenix-web.md) |
| [0013](0013-import-framework.md) | Import framework (file and Todoist OAuth) | Accepted; re-import updates (2026-10-04) |
| [0014](0014-offline-sync.md) | Offline sync (field patches, change feed) | Accepted; client set amended by [0018](0018-rust-client-sync-library.md); wire format in [0019](0019-sync-api-and-oauth-sign-in.md); recurrence amended 2026-10-03 |
| [0015](0015-repository-layout.md) | Repository layout (web app, future clients) | Accepted; sharing amended by [0018](0018-rust-client-sync-library.md); layout by [0039](0039-replica-and-rules.md) |
| [0016](0016-elixir-phoenix-web.md) | Elixir and Phoenix for the web app | Accepted |
| [0017](0017-inbox-location.md) | The inbox is a location beside projects | Accepted |
| [0018](0018-rust-client-sync-library.md) | Rust client sync library | Accepted; shells amended by [0020](0020-terminal-client.md); split by [0039](0039-replica-and-rules.md) |
| [0019](0019-sync-api-and-oauth-sign-in.md) | Sync API and OAuth sign-in | Accepted; sign-in replaced by [0021](0021-ory-hydra-authorization-server.md); errors amended by [0040](0040-client-versions.md) |
| [0020](0020-terminal-client.md) | Terminal client | Accepted |
| [0021](0021-ory-hydra-authorization-server.md) | Ory Hydra as the authorization server | Accepted |
| [0022](0022-task-and-project-url.md) | A URL on tasks and projects | Accepted |
| [0023](0023-user-preferences.md) | User preferences | Accepted |
| [0024](0024-thunderbird-extension.md) | Thunderbird extension | Accepted |
| [0025](0025-flagged.md) | Flagged tasks and projects | Accepted |
| [0026](0026-project-review.md) | Project review | Proposed |
| [0027](0027-locale-formatting.md) | Locale for dates and times | Accepted |
| [0028](0028-translatable-text.md) | Translatable text | Accepted |
| [0029](0029-ios-app.md) | iOS app | Accepted |
| [0030](0030-sync-event-stream.md) | Sync event stream | Accepted |
| [0031](0031-keyboard-keymap.md) | Keyboard keymap | Accepted |
| [0032](0032-date-shorthand.md) | Typed dates and the calendar | Accepted |
| [0033](0033-go-to.md) | Go to, and search later | Accepted |
| [0034](0034-builtin-collation.md) | Built-in collation (`PG_UNICODE_FAST`) | Accepted |
| [0035](0035-browser-extension.md) | Browser extension | Accepted |
| [0036](0036-desktop-capture.md) | Desktop capture widget | Accepted |
| [0037](0037-github.md) | Development on GitHub | Accepted |
| [0038](0038-changelog-and-releases.md) | Changelog and releases | Accepted |
| [0039](0039-replica-and-rules.md) | Replica and rules (client library split) | Accepted |
| [0040](0040-client-versions.md) | Client versions (minimum per client, `426`) | Accepted |
| [0041](0041-project-boards.md) | Project boards and sections | Proposed |
| [0042](0042-agenda-email.md) | Daily agenda email | Proposed |
| [0043](0043-inertia-svelte-web-ui.md) | Inertia and Svelte for the web UI | Accepted |

## When to add an ADR

Write an ADR when a choice is hard to reverse, has meaningful alternatives, or would otherwise bloat `AGENTS.md` with rationale. Keep `AGENTS.md` to rules agents must follow; put narrative and tradeoffs here.

## Template

```markdown
# NNNN. Title

## Status

Accepted | Proposed | Superseded by ADR-NNNN

## Context

What problem and constraints?

## Decision

What we will do.

## Consequences

What becomes easier, harder, or required next.
```
