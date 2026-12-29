# 0013. Import framework

## Status

Accepted; amended 2026-10-04 (re-import updates); amended 2026-10-07 (import problems); amended 2026-10-09 (Todoist repeats); amended 2026-10-16 (OmniFocus repeats); amended 2026-12-16 (sections); amended 2026-12-16 (Trello); amended 2026-12-19 (upload format); amended 2026-12-19 (TaskPaper)

The framework stands and is ported to Elixir ([ADR 0016](0016-elixir-phoenix-web.md)):
`Imports.Graph`, `Imports.OmnifocusAdapter`, and Oban jobs in place of Active
Job. The file fetcher stores the upload in `import_batches.payload` instead of
Active Storage, and clears it once the batch is applied, fails, or sits
unapplied for 24 hours.

## Context

Users will migrate from OmniFocus, Todoist, and similar apps. The first product
surface is **upload a backup file**. Later we want **“Sign in to Todoist”** (OAuth)
without a second pipeline. Competing formats differ; Marskal’s model does not
(ADR 0008–0010). Dates, outliner, and recurrence are not in the schema yet
(ADR 0006, 0007, 0009). Tags arrive in Phase 2 (ADR 0005).

## Decision

- **Adapters** parse a source into a canonical `Imports::Graph` (folders,
  projects, tasks). No gems from competing apps.
- **Fetchers** only acquire bytes: **file** (Active Storage) now; **OAuth** later
  as another fetcher that yields a tempfile. OmniFocus has no public API — file
  only. Todoist OAuth is a later adapter + fetcher, not a new framework.
- **`import_batches`** (per user, source, channel, status, stats) own the upload.
  **`import_items`** map `(user, source, source_id)` → Marskal rows (explicit FKs,
  not polymorphic). Re-import **updates** existing source ids by a three-way
  merge (see below).
- Unmapped fields go in **`import_items.extras` jsonb**: structured data for
  us, for mapping them later. What the user needs to fix an item by hand
  goes in its notes, with a tag (see Import problems).
- When a field gains a Marskal home, the adapter maps it and it leaves
  `extras`. Tags do so with the tags slice: the OmniFocus adapter parses tags
  and contexts into the graph as their own items (ADR 0005).
- First adapter: **OmniFocus `.ofocus` / `.ofocus-backup`** (zip-of-zips XML,
  replay master + transactions). A nested action is a subtask of its parent
  action (`tasks.parent_id`), siblings in the backup's rank order. The
  folders and projects of one folder are one sibling list (ADR 0009), also
  in rank order.
- **Todoist** is the OAuth fetcher. The user signs in with scope `data:read`.
  Marskal exchanges the code, downloads one API v1 sync snapshot (`user`,
  `projects`, `items`, `sections`, `labels`, `folders`), stores that JSON as
  the batch payload, and discards the token. Refresh tokens are not kept.
  Client id and secret come from `TODOIST_CLIENT_ID` and
  `TODOIST_CLIENT_SECRET`; the redirect defaults to
  `/imports/todoist/callback` on the public host (`TODOIST_REDIRECT_URI`
  overrides it).
- What already has a home is applied: folders, projects, tasks, and labels
  as tags. The inbox project is not created. A nested Todoist project
  becomes a folder. A parent with no tasks of its own is only that folder;
  a parent that also has tasks keeps them in a project named "<name> tasks"
  inside the folder, first there. A subtask stays under its parent task.
  Folders, projects, and subtasks keep their `child_order`; Todoist orders
  workspace folders apart from the projects beside them, so where those
  meet the order is a guess. A due date is Planned and a deadline Due.
  Priority is a flag or a tag (ADR 0025). Sections are sections, and a
  project with the board view is a board (ADR 0041, amended below). Order
  key, the due date's zone, and the repeat text stay in `extras`. Completed-task history is not in the
  sync snapshot and is not imported.

### Re-import updates (amended 2026-10-04)

Importing the same source again updates what was imported before, so a
source keeps being useful while the user moves over, and adapters can be
tried again as they learn more fields.

- **Base:** `import_items.fields` holds, per merged field, what the source
  said at the last import, plus the tag ids it set. Items imported before
  the column existed take the import's insert from the change feed (it is
  the item's first change), over the defaults it left out. Their tag base is
  the source's tags the item has now.
- **Merge, per field:** a field the source changed since the base is
  written, unless the user changed it too. Then the user's value stays, and
  the batch reports it as kept. Fields that move together merge as one: a
  task's location (`inbox` + `project_id`, ADR 0017) and Defer (ADR 0006).
  Tags merge as a set: the source's additions and removals since the base,
  leaving the tags the user added or removed alone. The base then becomes
  what the source says now.
- Each update is an ordinary command through `Marskal.Changes`, so it syncs.
  An unchanged source writes nothing.
- An item the user **deleted** while the source still has it is imported
  **again, as a new record**, and its item row points at that. Deleting is
  for mistakes (ADR 0014), and tombstones are invisible, so keeping it
  deleted would look like an item that fails to import. The tombstone stays
  as it was, so clients see one delete and one insert. The batch counts
  these, and the result page says so. To keep something out, Drop it.
- An item missing from the source is left alone: a Todoist snapshot leaves
  out completed tasks, so missing does not mean deleted.
- A tag the import **reused** (the user's own, same name and place) is never
  updated. A change that would not validate, such as a folder move into its
  own subtree or a tag rename onto a taken name, is kept as the user has it.
- The whole apply stays one transaction.

### Import problems (amended 2026-10-07)

What an import cannot carry over is easy to find and fix
(`Marskal.Imports.Problems`).

- The item gets a tag under **Import problems**, one per kind: Missing
  recurrence, Approximate repeat rule, Missing section, Shortened title,
  Shortened notes. The tag view
  then lists everything to fix, and the user removes the tag when done.
- Its notes end with a block saying what is missing, e.g. the repeat rule as
  the source stores it, or the rest of a title past the title limit:

      ---
      Imported from OmniFocus:
      - Repeat: FREQ=WEEKLY;BYDAY=TU (schedule from-completion)

- The block is never cut. Notes that do not fit beside it within the notes
  limit are, and the item is tagged Shortened notes; that text is lost.
- Tags and block come out the same on every import, so the three-way merge
  keeps them away once the user removed them, and drops them from untouched
  items once the adapter can map the field.
- A folder has no tags or notes. What one cannot keep is listed on the import
  page instead.
- A source convention with no Marskal column is not a problem; it stays in
  `extras` for now. OmniFocus flagged and Todoist priority have one now
  (ADR 0025).

### Todoist repeats (amended 2026-10-09)

Todoist gives a repeat only as the words the user typed (`due.string`).
`Marskal.Imports.TodoistRecurrence` reads the common forms into a rule
(ADR 0007) on the planned date: every so many units, weekdays, days of the
month and nth weekdays, days of the year, and `every!` as after completion.

- The task becomes the first occurrence of a new series, on import or on
  re-import, so tasks imported before this get their series too. A task
  already in a series, or one the user stopped, keeps what it has.
- Once a task is in a series, a re-import leaves its dates alone. Todoist
  moves a repeating task's date when it is done there; in Marskal the series
  makes the next occurrence instead.
- A repeat with no date, or one in a form not read, stays a Missing
  recurrence problem with its text in the notes block, as before.
- Free-form text, such as "every other tuesday starting next month" or
  "every 3rd workday until june", is not read yet. It could be later,
  through Todoist's own date parser or a language model.
- OmniFocus repeats stay problems. Its RRULE text maps more directly and
  can follow the same way (it does, below).

### OmniFocus repeats (amended 2026-10-16)

OmniFocus stores a repeat as an RFC 5545 RRULE, with how it is scheduled
beside it. `Marskal.Imports.OmnifocusRecurrence` reads it into a rule
(ADR 0007), on the date OmniFocus names, for tasks and projects alike.

- FREQ and INTERVAL, weekdays (BYDAY) for a weekly rule, days of the month
  and nth weekdays for a monthly one (BYMONTHDAY, BYDAY with an ordinal, and
  BYSETPOS over the work or weekend days), the same with BYMONTH for a
  yearly one, COUNT, UNTIL, and WKST.
- Mode and anchor come from `repetition-schedule-type` and
  `repetition-anchor-date`, or, in older backups, `repetition-method`: fixed
  is regular on the Due date (Defer, then Planned, without one),
  start-after-completion is on completion on Defer, due-after-completion on
  Due. The oldest backups' short form, `@1w`, is read too.
- Where Marskal has no exact match, the closest rule is imported and the
  item gets an **Approximate repeat rule** problem saying what differs: a
  repeat from completion with days keeps its interval but not the days
  (ADR 0007 has no day limits after completion), and a regular one with
  catch-up off skips passed dates, as every regular series does.
- Anything else (BYHOUR, BYWEEKNO, BYDAY without an ordinal in a month), or a
  repeat without the date it moves, stays a Missing recurrence problem.
- Re-import works as for Todoist: a task or project becomes a first
  occurrence once, and its series then owns its dates.

### Sections (amended 2026-12-16)

The graph carries a project's sections (ADR 0041), and a project's
layout, `list` or `board`.

- A section node names its project and its rank. A task names its section;
  only a root task of that project is filed in it, as the database
  requires. Sections past the cap of one project
  (`Marskal.Sections.max_per_project/0`) are not made, and their root
  tasks go to the backlog with a **Missing section** problem.
- An archived section is not made: an empty column that never goes away
  helps no one. Its tasks go to the backlog, with the section's name in
  `extras`.
- Re-import merges a section's name, and a project's layout, as fields.
  A task's section merges with its location, as one group: a move
  between sections in the source moves the task, unless the user moved it.
  The source's order of sections is used only when they are made.
- A section the user **removed** stays removed, unlike every other item:
  removing is the only way a section goes away, and it already sent its
  tasks to the backlog. A section whose project the import made again is
  made again with it.
- Todoist sections and its board view map here, so a Todoist task is no
  longer marked Missing section for having one.

### Trello (amended 2026-12-16)

Trello exports one board at a time, as JSON from the board menu. That
file is the source: it holds the lists, cards, checklists, labels, and
the latest actions, comments among them. CSV export is paid-only and
leaves things out, and the API would need an app registration for a
one-off move. It is uploaded on its own page, beside the OmniFocus
backup (see Upload format).

- The board is a project with the board layout, and its open lists are
  its sections, in board order. An archived board is Dropped.
- A card is a root task in its list's section. A card marked complete
  is Done, and an archived card is Dropped, resolved when the actions say
  so, else at its last activity. A card in an archived list is Dropped,
  in the backlog (see Sections). A template card is deferred indefinitely.
- Due is Due, and start is Defer.
- Checklists are subtasks. A card with one checklist has its items right
  below it; a card with several has a subtask per checklist, holding its
  items. A checked item is Done, and an item's due date is Due.
- The first web link attached is the URL. The description, the other
  attachments as links, and the comments, oldest first with author and
  day, are the notes. Uploaded files stay on Trello.
- Labels are tags. A label with no name is named after its color
  ("Green", "Dark green"); one no card uses is left out, since every board
  starts with six of them. Labels with the same name are one tag.
- Members, custom fields, and the Trello links stay in `extras`.
- Each board is its own file and its own project. Trello ids are unique
  across boards, so their items never collide.

### Upload format (amended 2026-12-19)

The user picks what a file is before uploading it: each format has its
own upload page, and the form sends `import_batch[format]`. That format
is the batch's source from the start, and the parser reads the file only
as that format. Guessing from the contents let a file of one format be
read as another, and could only fail with an error that named them all.

- A file that is not the chosen format fails and says so: "This file is
  not a Trello board exported as JSON." When it is another format an
  upload takes, the message names that one and where to upload it.
- An upload with no format, or one the server does not take, is refused
  before a batch is made.
- `Marskal.Imports.upload_formats/0` lists the formats. A new file format
  adds its key there, an upload page, and its own message in the parser.

### TaskPaper (amended 2026-12-19)

TaskPaper's plain-text outline is an interchange file that several other
task tools read and write, OmniFocus's "Copy as TaskPaper" among them. Marskal
imports that file through the same adapter path, uploaded as TaskPaper
on its own page (see Upload format). Writing the outline back out is a
later change.

Reading the outline into items, notes, and tags is a library of our own,
[`taskpaper`](https://github.com/marskal/taskpaper_ex), and writing one goes
there too. It knows nothing of Marskal: what a tag, a folder, or an Inbox
means here stays in the adapter.

**Import** (`Marskal.Imports.TaskpaperAdapter`). A file is this format
when it is UTF-8 text with a task or project line among its first lines;
its name does not count. A task starts with a dash (or `*` or `+`, which
TaskPaper takes too), a project ends with a colon, and any other line is
a note. Indentation is compared with the lines around it, a tab being
four columns, so a file indented by two spaces nests as well. There is
no formal specification; where this differs from the OmniFocus
reference, TaskPaper's own parser (`birch-outline`) decides. Almost any
text has such a line, so when a file uploaded as another format fails,
TaskPaper is the last format it is said to look like.

- A project named Inbox is the inbox. A task with no project is No project.
  OmniFocus writes a project as a task line, with its tasks indented under
  it. A task line that has tasks under it, and is not already inside a
  project or a task, is a project. The tasks under it stay tasks, so a
  group stays nested. A colon line tagged `@folder`, or one that contains
  projects and no tasks of its own, is a project folder. A project inside
  another project is filed in the same folder, and the item is tagged
  Nested project. A task of a folder comes in through the inbox, unless
  that task has tasks under it, in which case it is a project in the
  folder. A folder keeps its name and `@dropped`; the preview lists
  notes, dates, tags, and anything else on one as left out.
- `@done` and `@dropped` are Done and Dropped. `@due`, `@defer` (and
  `@start`), and `@planned` are those dates. `@defer` with no date defers
  indefinitely. `@flagged` is the flag. `@url` is the URL. `@tags` and
  `@context` are the item's own tags. `Parent : Child` is nesting. Any
  other tag is one too, and a value it has is kept in `extras`.
- Tags at the end of a line are taken out of the title or note. One inside
  a sentence counts as well, and stays in the text: "Talk to @Anna about
  it" keeps its words. A tag ends at a space or at the end of the line,
  so `@done,` is text.
- A tag on the item's own line goes before the same one in its notes, where
  it may only be mentioned. Every `@tags` and `@context` counts.
- `@id` is the source id. Only the first line with an id has it; a copy of
  that line is identified as one without. A line without one is identified
  by its title and the titles above it, each with which of its same-titled
  siblings it is, so adding a line elsewhere does not move it to another
  record, and two groups of one name keep their own tasks. Under a line
  with `@id` that path starts at the id, so renaming the line keeps what is
  under it. A renamed line without `@id` is a new record.
- A line that is already a task, project, or folder in Marskal stays that
  kind, by `@id` or by its titles. A linked task that gets subtasks is not
  made a project beside the task, which the shape of the file alone would do.
- An id that is one of this user's tasks, projects,
  or folders links that record. The
  first link takes the record as it is now as the base: an unchanged file
  writes nothing, and a changed one writes the file. Importing again is the
  usual three-way merge. A deleted record stays deleted, and the file
  creates a new one. An outline cannot say a project's layout or a task's
  section, so an import leaves both alone.
- `@repeat-rule` and the OmniFocus repeat parameters are read by
  `Imports.OmnifocusRecurrence`.
- A date or URL that cannot be read is tagged Unread value, and leaves the
  one Marskal has. A line with
  nothing above it to belong to is left out. A project named Archive is a
  project. TaskPaper has no escape for `@`, so an `@` in a title or a note
  that would read as a tag may be written with a word joiner (U+2060)
  before it. Import drops the joiner. Blank lines that only separate
  paragraphs are kept inside a note and dropped at its ends.

## Consequences

- New sources add an adapter + sniff, not new controllers. TaskPaper is one
  outline interchange, for tools that read or write it; a richer source
  still adds an adapter.
- `extras` keeps unmapped values for inspection, not for backfill. The payload
  is gone after apply, so a value is only as complete as what the adapter
  stored. OmniFocus tag definitions, for one, were never stored. Before
  launch, a field that gains a home is picked up by importing again, not by a
  backfill job.
- Jobs run through Oban.
