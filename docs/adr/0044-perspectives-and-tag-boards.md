# 0044. Perspectives and tag boards

## Status

Accepted

Builds on [ADR 0041](0041-project-boards.md), which left tag boards for
later, and [ADR 0005](0005-soft-gtd-nested-tags.md) for tag matching.

## Context

Project boards (ADR 0041) file a task in a section with a column on
`tasks`. That works because a task has one project. A task has many tags,
so a tag board needs a place for the card that belongs to the board, not
to the task: a placement table, with an order of its own, since writing
`tasks.rank` from a tag board would reorder the project.

A tag board is also the first of a wider kind of page. Later the user
should be able to define perspectives of their own: "flagged and due this week",
"tagged Errands, not in a project tagged Work", and draw them as a list or
a board. If the placement table is keyed by tag, every later kind of perspective
needs another one. So the board should belong to something more general
than a tag: a **perspective** whose contents are decided by a **rule**, with the
tag board as the first perspective and `tag` as the first rule.

## Decision

A **perspective** is a stored rule plus a layout. Its rule decides which tasks
it shows. On a board, its own **sections** and **placements** decide
where each card sits. A tag board is a perspective whose rule is "has this tag,
with its subtree". Nothing in the perspective's tables names tags; only the rule
does.

Project boards are unchanged. They keep `tasks.section_id`, where a card's
place is the outline's own order and the foreign key keeps it in its
project (ADR 0041). A board read hides the difference from the page.

### The word

The concept is a **perspective**, in code and on screen. "View" means
too many other things here: a Postgres view, a SwiftUI `View`, the
web layer's views. Copy may describe a perspective as a smart list,
which is what most to-do apps call the same idea.

### Concepts

| Term | Meaning |
|---|---|
| **Perspective** | A user's stored rule, layout, and (for a board) sections. Synced. |
| **Rule** | A small JSON expression over a task's read values. It decides membership only, never position. |
| **Section** (of a perspective) | A named, ordered column on a perspective's board. The same word and behavior as a project's sections (ADR 0041); a different table. |
| **Placement** | One row per (perspective, task) that has been moved on that board: its section and its rank in the perspective. |
| **Backlog** | Matching To-Do cards with no section. First column. Not stored. |
| **Done column** | Matching Done cards. Derived from state, as on project boards. |

### Rules

A rule is a JSON value, stored in `perspectives.rule` (`jsonb`). v1 has one
operator:

```json
{"tag": "0193…"}
```

It matches a task whose **effective** tags (ADR 0005) include that tag or
one of its descendants, exactly as the tag page matches today.

The grammar is built to grow, one operator at a time:

```json
{"all": [{"tag": "…"}, {"not": {"flagged": true}}]}
```

Planned later, not now: `all`, `any`, `not`, `flagged`, `project`,
`folder`, `location` (inbox / no project), `untagged`, and date tests on
effective Planned, Due, and Defer with relative bounds (`"today"`,
`"+7d"`) read in the user's zone. Each arrives with its fixtures.

- **Read values only.** A rule sees what a task row shows: effective
  tags, effective dates, flag, location, project, and folder. It never
  sees section, rank, or placements, so a perspective cannot depend on another
  perspective.
- **State is not in the rule.** Columns handle state: To-Do in the
  backlog and sections, Done in the Done column, Dropped behind the
  Dropped toggle. Tasks resolved by something above them (ADR 0009) and
  unavailable tasks (ADR 0005) follow the same toggles as on project
  boards.
- **Ids, not names.** A rule names tags, projects, and folders by id. A
  merged tag is followed through `merged_into_id` at read time, as
  `Tags.resolve_tag` already does, so a merge never rewrites rules. A
  discarded tag, project, or folder matches nothing.
- **Unknown operators.** A client that meets an operator it does not know
  shows the perspective's name with "Update the app to see this perspective." It never
  treats the unknown part as true or false. The server refuses a rule it
  cannot read.
- **Validated on write.** `Marskal.Perspectives.Rule.parse/1` checks shape,
  operators, and ids that belong to the user. Depth is capped at 8 and
  size at 4 KiB.
- **Two evaluators, one set of vectors.** The server compiles a rule to an
  Ecto query (`Marskal.Perspectives.Rule.where/3`). `core/rules` evaluates it
  as a pure function of a rule and a task's read values, for the replica.
  Both run `core/fixtures/perspective_rules.json`, generated from Elixir.

### A tag's board

The tag page gets the List / Board switch project pages have.

- `tags.perspective_id` (nullable, unique, FK to `perspectives`) points at the tag's own
  perspective. The first switch to Board creates the perspective, with rule
  `{"tag": <tag id>}` and layout `board`, and sets `tags.perspective_id`, in one
  command. Later switches patch the perspective's `layout`.
- A tag's own perspective has no name of its own (`perspectives.name` is null); the page
  shows the tag's path. Its rule cannot be edited, and it is not listed
  among the user's perspectives. It is discarded with the tag.
- **List layout** stays today's tag outline (ADR 0005), grouped by child
  tag. A tag's sections are columns on the board only. Showing them as
  headings in the list would compete with the child-tag groups.
- **Merge** (ADR 0005, ADR 0014): if the target tag has no perspective, it takes
  the duplicate's. If both have one, the target's stays and the
  duplicate's is discarded with its sections and placements.

The perspectives themselves know nothing of this link: a tag points at its perspective,
not the other way round.

### The board

As in ADR 0041 — Backlog, the perspective's live sections by `rank`, Done, then
Dropped when the toggle is on — with these differences:

- **Sub-tags are included.** The rule matches the tag's subtree, so a
  board for `Person` holds the tasks tagged `Person › Wife` and
  `Person › Family › Kid` as well as those tagged `Person` itself, all
  as cards on one board. A task tagged both `Person` and `Person › Wife`
  is one card, with one placement: the board is the perspective's, not the
  tag's. In v1 the cards do not show which sub-tag brought them in,
  beyond the tags a card already shows. Grouping by sub-tag comes later
  ([Sub-tag groups, later](#sub-tag-groups-later)).
- **Which tasks are cards.** A matching task is a card unless one of its
  ancestor tasks is also a card; then it shows inside that card, in
  outline order, with the card's other subtasks. A matching subtask whose
  parent does not match is a card of its own, because effective tags are
  not inherited from parent tasks (ADR 0005).
- **Order.** Backlog and sections order cards by placement `rank`. A
  matching task with no placement is in the backlog, after the ranked
  cards, oldest `inserted_at` first, the order the tag outline uses. Its
  first move writes its placement. Matching a rule never writes a row, so
  tagging a task, or tagging a project with 200 tasks, writes nothing to
  perspectives.
- **Moving among unplaced cards.** Unplaced cards have no rank to go
  between. A card put after or before one of them, or at the end of the
  backlog, first files the unplaced To-Do cards ahead of where it goes,
  in the order shown, in the same command; then it takes the next rank.
  The card lands where it was put and nothing before it moves. The rows
  written are the ones the user moved past, never more than the backlog
  holds.
- **Untagging keeps the placement.** A placement whose task stops
  matching is dormant: hidden, kept, and used again if the task matches
  again. It is discarded with its perspective. A discarded task keeps its
  placements, as it keeps its tag links; no read sees them. Removing a section
  sends its placements to the end of the backlog, in order, as ADR 0041
  does for a project.
- **Adding a card** creates the task with what makes it match: on a tag's
  board, the tag. A later rule that cannot say how to make a task match
  (`not`, date ranges) has no add field. A new card from a section's add
  field gets a placement in that section.
- **Moving cards** follows ADR 0041's table, with one placement upsert in
  place of the `section_id` patch: reorder, backlog ↔ section, and between
  sections write `section_id` and `rank` on the placement. To Done is
  `Tasks.complete_task/3`; the placement keeps its section, and reopening
  returns the card there.
- Keys, text, and the Done column's 7-day window are ADR 0041's.

### Recurrence

When an occurrence spawns the next (ADR 0007), every live placement of the
latest is copied to the new task in the same command: same perspective and
section, rank right after the latest. The copy's id is the placement id
rule below, so a replay names the same row. A project occurrence's copied
tasks copy their placements the same way.

### Data model

```sql
CREATE TABLE perspectives (
  id uuid PRIMARY KEY DEFAULT uuidv7(),
  user_id uuid NOT NULL REFERENCES users (id) ON DELETE CASCADE,
  name text CHECK (name <> ''),
  rule jsonb NOT NULL,
  layout text NOT NULL DEFAULT 'list'
    CONSTRAINT perspectives_layout CHECK (layout IN ('list', 'board')),
  rank text COLLATE "C" NOT NULL,
  discarded_at timestamp(0),
  inserted_at timestamp(0) NOT NULL,
  updated_at timestamp(0) NOT NULL,
  CONSTRAINT perspectives_id_user_id_key UNIQUE (id, user_id)
);

CREATE TABLE perspective_sections (
  id uuid PRIMARY KEY DEFAULT uuidv7(),
  user_id uuid NOT NULL,
  perspective_id uuid NOT NULL,
  name text NOT NULL CHECK (name <> ''),
  rank text COLLATE "C" NOT NULL,
  discarded_at timestamp(0),
  inserted_at timestamp(0) NOT NULL,
  updated_at timestamp(0) NOT NULL,
  CONSTRAINT perspective_sections_id_perspective_id_key UNIQUE (id, perspective_id),
  CONSTRAINT perspective_sections_perspective_id_fkey
    FOREIGN KEY (perspective_id, user_id) REFERENCES perspectives (id, user_id)
);

CREATE TABLE perspective_placements (
  id uuid PRIMARY KEY,          -- UUIDv5(perspective_id, task_id)
  user_id uuid NOT NULL,
  perspective_id uuid NOT NULL,
  task_id uuid NOT NULL,
  section_id uuid,
  rank text COLLATE "C" NOT NULL,
  discarded_at timestamp(0),
  inserted_at timestamp(0) NOT NULL,
  updated_at timestamp(0) NOT NULL,
  CONSTRAINT perspective_placements_perspective_id_task_id_key UNIQUE (perspective_id, task_id),
  CONSTRAINT perspective_placements_perspective_id_fkey
    FOREIGN KEY (perspective_id, user_id) REFERENCES perspectives (id, user_id),
  CONSTRAINT perspective_placements_task_id_fkey
    FOREIGN KEY (task_id, user_id) REFERENCES tasks (id, user_id),
  CONSTRAINT perspective_placements_section_id_fkey
    FOREIGN KEY (section_id, perspective_id) REFERENCES perspective_sections (id, perspective_id)
);

ALTER TABLE tags
  ADD COLUMN perspective_id uuid UNIQUE,
  ADD CONSTRAINT tags_perspective_id_fkey
    FOREIGN KEY (perspective_id, user_id) REFERENCES perspectives (id, user_id);
```

Plus the index `perspective_sections (perspective_id, rank) WHERE discarded_at IS NULL`
and `perspective_placements (task_id)` for the recurrence copy and task discard.

- **Composite keys** keep every row in one user, and a placement's section
  in the placement's perspective, as `sections` does for projects.
- **Placement ids** are UUIDv5 of the pair, as `task_tags` are (ADR 0005),
  so two offline devices that move the same card write the same row, and
  the later patch wins field by field.
- **Not on `tasks`.** Nothing about perspectives is added to `tasks`, so the
  outline and every other page are untouched.
- Sections keep ADR 0041's rules: names trimmed and NFC, 1–200
  characters, duplicates allowed, 50 live per perspective, removal with no
  confirmation.

### Sync

- **New entities** `perspective`, `perspective_section`, `perspective_placement`.
  - `perspective`: client fields on insert `name`, `rule`, `layout`, `rank`; on
    patch the same. A tag's own perspective refuses a `rule` patch (`invalid`).
  - `perspective_section`: as `section` in ADR 0041, with `perspective_id` for
    `project_id`.
  - `perspective_placement`: insert `perspective_id`, `task_id`, `section_id`, `rank`;
    patch `section_id`, `rank`. An insert whose id is not the pair's
    UUIDv5 is `invalid`.
- **`tag`** gains `perspective_id`, writable on patch, and only to a perspective of the
  user's that no other tag points at.
- **Apply order** becomes `user_preferences`, `recurrence_series`,
  `project_folder`, `project`, `section`, `perspective`, `perspective_section`, `tag`,
  `task`, `task_tag`, `project_tag`, `perspective_placement`, in Elixir
  `@entities` and Rust `Entity::ALL`. A perspective's rule refers to tags only
  inside `jsonb`, so perspectives can come before tags.
- **Old clients** skip the unknown entities and `tags.perspective_id`.
- **Replica:** the three tables and `tags.perspective_id`, a schema bump that
  sets `needs_snapshot`, and the rule evaluator from `core/rules`. No
  terminal or iOS screen in v1.

### User-defined perspectives, later

What this ADR leaves room for, and does not build:

- A free-standing perspective: `name` set, no tag pointing at it, listed under
  **Perspectives** in the sidebar by `rank`, with a rule built in the UI.
- More operators, each a PR with fixtures on both sides.
- Columns derived from data (by project, by child tag, by date), as a
  `perspectives.columns` setting beside the manual sections. A task in two
  derived columns shows in both; that is why manual sections come first.
- Sharing a perspective, with the rule's ids checked against what the viewer can
  see (ADR 0003).

None of these needs a change to the three tables.

### Sub-tag groups, later

A tag's board may later split into groups stacked vertically, one per
child tag, the way the tag outline groups its tasks (ADR 0005): first the
tag's own cards, then a group for each child tag in `rank` order, each
group crossing every column. The sections stay the columns; the groups
are rows across them.

- A group is derived from the tag tree, not stored. It is a display
  setting on the perspective, a `perspectives.groups` column added then (default
  none), not part of the rule, so the same cards are on the board either way.
- A card's placement does not change with grouping: its column and its
  rank are still the perspective's, and a group shows the cards in that rank.
- A task under two child tags shows in both groups, as it does in the tag
  outline. Moving it between columns in one group moves it in both,
  because there is one placement.
- Moving a card from one group to another would mean retagging it. That
  is not a move; dragging across groups is refused, or comes as its own
  decision.
- The setting generalizes to user-defined perspectives: group by child tag, by
  project, or by folder, each derived from read values.

### Alternatives considered

- **A placement table keyed by tag** (task, tag, section, rank), as ADR
  0041 sketched. It works for tags and nothing else; every later kind of
  perspective would need its own.
- **Moving project boards onto perspectives.** It would trade `tasks.section_id`'s
  foreign key and one-patch moves for a placement row per card, and the
  project's order would stop being the outline's. ADR 0041's reasons
  stand.
- **A rule as a query string** (`tag:Errands and due<7d`). It needs a
  parser in two languages before anything else, and a typed-in syntax is
  a UI choice that can sit on top of the JSON later.
- **A placement for every matching task.** Tagging a project would write
  a row per task per perspective, and sync them all. Rows only for moved cards
  keep writes proportional to what the user did.
- **Columns from child tags.** A task tagged with two children would be
  in two columns, and a move would mean retagging. Derived columns may
  come later as an option; they are not the board.
- **The perspective pointing at its tag** (`perspectives.tag_id`). It would put a tag
  column on the general table. The tag pointing at its perspective keeps perspectives
  generic.

## Consequences

- Three new tables and synced entities, and `tags.perspective_id`. Nothing on
  `tasks` changes, and project boards are untouched.
- A rule grammar shared by Elixir and `core/rules`, with fixtures, that
  every later perspective builds on.
- The recurrence copy list (ADR 0007, AGENTS.md) gains placements.
- ADR 0031's board keys apply to tag boards unchanged.

### PR plan

| # | PR | Changelog |
|---|---|---|
| 1 | This ADR. AGENTS.md: the ADR row and the vocabulary rows (Perspective, Rule, Placement). | `no changelog` |
| 2 | Migration, `Marskal.Perspectives` with the `tag` rule, placements, the recurrence copy, tag merge, sync and the apply order, fixtures, tests. | `no changelog` |
| 3 | The tag page board: List / Board switch, sections, moves. | Web, Added: "A tag can be drawn as a board, with sections you name." |
| 4 | The replica: tables, pull, the rule evaluator in `core/rules`, the move operation. | `no changelog` |

Follow-ups: free-standing perspectives and the rule builder, more operators,
derived columns.
