# 0031. Keyboard keymap

## Status

Accepted

## Context

Task lists already move with the keyboard: arrow keys change the focused
row, Tab and the bracket keys indent, and Alt-arrow keys reorder siblings
(ADR 0009). Those keys are what someone expects from a list. A Vim-style
map is wanted as well, and it should not be the one a new account gets.

The choice is a preference, so it belongs on `user_preferences` and syncs
with the others (ADR 0023). The names are on the wire, and the two maps
are the product, so they are recorded here.

## Decision

- One preference, **`keymap`**, with values **`standard`** (the default)
  and **`vim`**, shown as "Vim-style", like the legendary text editor, where
  instead of complicated chords with modifier keys, the plain keys are used
  as shortcuts.
  The preference is a typed column with a check, a client may patch it, and
  a client that already pulled asks for a snapshot.
- Row keys apply while focus is on a task row, and not while it is in a
  text field or an open dialog. What Vim would call insert mode happens when
  a text field has focus. Arrow keys, Space, Delete, the outline keys, and
  the letters `f` and `n` work in both maps. Vim-style adds more letters.
- Movement works on every task list. Indent, outdent, and reordering stay
  on an outline. Collapse and expand stay where a row has subtasks: Left
  and `h` collapse an open row, Right and `l` expand a collapsed one.
- **Check** does what the checkbox does: a To-Do task becomes Done, and
  any other state becomes To-Do. **Drop** sets Dropped and says so in a
  flash, since it needs no confirmation. **Flag** toggles the task's own
  flag, not a flag inherited from its project (ADR 0025).
- **New below** (`n`, and `o` in Vim-style) and **New above** (`O`) add a
  task inline on an outline, as a sibling of the current row. Below a row
  whose subtasks show, the new task is its first subtask, where it reads
  on screen. A title is required, so no blank task is saved.
  Enter adds it and opens the next row below it. Once a title has been
  typed, leaving the field adds it too, and the inspector edits that
  saved task. Escape, or leaving the row empty, ends without saving and
  returns to the last row. A list without an outline
  has no place to put it, so there the keys focus the page's add field,
  or the inbox capture when the page has none.
  The add field below a task list (inbox, project, tag) works the same
  way: once a title is typed, the inspector shows it, leaving the field
  adds the task and the inspector edits it, and Enter adds it and keeps
  the field for the next. The page files the task where its field says.
  While a new task is typed, the inspector shows the whole task form,
  with where the task will go. Only the title takes typing: the first use
  of any other field saves the task, and that field goes on in the saved
  task, a click included. Without a title, focus stays on the title.
  All of this is for an inspector beside the list. Where it is a sheet
  over the list, it would cover what is typed, so a new task has no
  inspector: only Enter adds it, and a typed title waits when the row
  or field is left.
- One current row. A click and the movement keys both select it, and it
  has one highlight. Where the inspector is a pane beside the list, it
  shows the current row, and focus stays on the list, so the keys go on
  from a clicked row. Enter moves focus into the inspector to edit, and
  Escape there closes it and returns to the row. Where the inspector is a
  sheet over the list, the keys move the highlight only, and Enter opens
  the sheet.
- Getting to the list takes no mouse. With nothing focused, Down (and `j`
  in Vim-style) focuses the current row, else the row last focused, else
  the first. Escape in a task add field does the same.
- `?` opens a reference of the keys, for the user's map, on any page.

| Action | Standard | Vim-style, as well |
|---|---|---|
| Previous and next row | Up, Down | `k`, `j` |
| First and last row | Home, End | `gg`, `G` |
| Collapse and expand | Left, Right | `h`, `l` |
| Indent and outdent | Tab, Shift-Tab, Cmd-], Cmd-[ | `>`, `<`, or `L`, `H` |
| Move among siblings | Alt-Up, Alt-Down | `K`, `J` |
| Check | Space | `x` |
| Drop | Delete, Backspace | `dd` |
| Flag | `f` | |
| New task below | `n` | `o` |
| New task above | | `O` |
| Edit in the inspector | Enter | |
| Open the task menu | Shift-F10, or the menu key | |
| Go to the list | Down, or Escape in an add field | `j` |
| Go to the sidebar, from a top row | Left | `h` |
| Back from the sidebar | Right | `l` |
| Show the keys | `?` | |

Cmd-] and Cmd-[ are Ctrl-] and Ctrl-[ off a Mac, as before. Escape still
closes the inspector and the phone navigation.

### The sidebar (2026-10-18)

- The sidebar is a list the keys move through: the views at the top, then
  folders and projects, then tags. Up, Down, Home, End (and `k`, `j`, `gg`,
  `G`) move; Enter opens the row's page. Only folders, projects, and tags
  rearrange, with the outline keys above (ADR 0009). The views stay put, and
  Tab on one leaves it as usual.
- Left and `h` on a list's top row, with nothing to collapse, go to the
  sidebar's current row. Right and `l` in the sidebar, with nothing to
  expand, go back to the list. Shift-Tab still reaches the sidebar too.
- A folder's page and a tag's page list what is inside as the same outline,
  with the same keys.

### Project boards and sections (2026-12-15)

ADR 0041 adds a board layout and section headings to the project page.

- On a board the focus stops are cards and column headings, so an empty
  column is reached through its heading. Up, Down, Home, End (`k`, `j`,
  `gg`, `G`) move within a column. Left and Right (`h`, `l`) collapse and
  expand a card's subtasks, or go to the previous or next column; Left
  from the first column goes to the sidebar.
- Alt-Left and Alt-Right (`H`, `L`) move a card one column. Right of the
  last section is Done; on a Done card, Alt-Left reopens it into its own
  section. Alt-Up and Alt-Down (`K`, `J`) reorder within Backlog or a
  section. Space, Delete, `f`, `n`, `o`, `O`, and Enter act on the card as
  on a row; `n` below a card with its subtasks showing adds its first
  subtask.
- Tab moves browser focus on a board. It does not indent, and `>` and `<`
  do nothing there.
- On a focused section heading, in either layout: Enter renames it,
  Delete, Backspace, or `dd` removes it, and Alt-Left and Alt-Right (`H`,
  `L`) move it among the sections. In the list, Alt-Up and Alt-Down move
  it too. Up and Down go on between a heading and the outlines around it.
- `s` adds a section on any project page. In list layout each heading's
  outline keeps the outline keys, `H` and `L` included.

### The task menu (2026-12-29)

- A right-click on a task row or a board card opens a menu of our own:
  Copy link, and the row's check, flag, and drop. Shift-F10, or the menu
  key, opens it on the focused row, below its title.
- Copy link copies `/tasks/<id>`, which opens the task wherever it is by
  then, not the address of the page it was copied from.
- In the menu, Up, Down, Home, and End move, Enter chooses, and Escape
  closes it and returns to the row.
- The browser's own menu stays for a link or a field in the row, and
  for Shift with a right-click. It stays for touch, where a long press
  drags the row.

## Consequences

- A task that the key resolves stays on the list until the user leaves the
  view, as a click on the checkbox does, so the same key can reopen it.
  That is the undo for Drop.
- `gg` and `dd` are the only two-key sequences, and a sequence waits one
  second. Another key after the first does that key's own action, so a
  single `d` does nothing.
- Moving with the keys replaces the browser history entry for the
  selection, rather than adding one per row, and the inspector loads once
  the keys pause.
- Down on a page with nothing focused moves to the list instead of
  scrolling. Once a row has focus, the page scrolls with it.
- The terminal UI and the iOS app can read the same preference. This ADR
  does not bind keys there.
