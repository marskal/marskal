# Changelog

What changed in each release of Marskal, by component. One version
covers every component; a component without a section did not change
(ADR 0038).

## 0.7.0 - 2026-12-19

### Web

#### Added

- A project can be drawn as a board, with sections you name, which are headings in the list. ([#276](https://github.com/marskal/marskal/pull/276))
- You can import a Trello board from its JSON export. The board becomes a project drawn as a board, its lists become sections, and its checklists become subtasks. ([#281](https://github.com/marskal/marskal/pull/281))
- A tag can be drawn as a board, with sections you name. Its tasks, and those of the tags inside it, become cards you can move between the sections. ([#288](https://github.com/marskal/marskal/pull/288))
- In a project's list, you can drag a task to another section, onto a section's heading to put it first, or below its tasks to put it last. Alt-Up and Alt-Down move a task past the start or end of its section into the next one. You can also drag a section's heading to put the section somewhere else. ([#292](https://github.com/marskal/marskal/pull/292))

#### Changed

- A Todoist import now brings sections over as sections, and a project shown as a board in Todoist becomes a board. ([#279](https://github.com/marskal/marskal/pull/279))
- Places to add a task, section, project, folder, or tag are now one quiet "+ Add" line each, which opens into a field when you click it or press Enter, so a page with several no longer shows a row of empty fields. The inbox's field stays open. ([#277](https://github.com/marskal/marskal/pull/277))
- On a board, "Add a section" is a narrow strip with its label on its side, and widens when you use it. ([#290](https://github.com/marskal/marskal/pull/290))

### Browser extension

#### Fixed

- In Chrome and other Chromium browsers, right-clicking a link no longer offers to add the page as well as the link. There is now one Add to Marskal inbox item, which adds the link you right-clicked, or else the page. ([#269](https://github.com/marskal/marskal/pull/269))

## 0.6.1 - 2026-12-12

### Browser extension

#### Fixed

- In Firefox, right-clicking a link now offers only to add the link, not the page as well. ([#267](https://github.com/marskal/marskal/pull/267))

## 0.6.0 - 2026-12-12

### Web

#### Added

- An opt-in daily email with your agenda, what is due, overdue, and planned, at the quarter hour you choose in Settings. A day with nothing on it sends nothing. It carries an `X-Marskal-Email: agenda` header to filter on. ([#235](https://github.com/marskal/marskal/pull/235))

#### Changed

- When Marskal loses its connection to the server, the notice now says so plainly, instead of saying it can't find the internet, and tells you that changes can't be saved until it reconnects. ([#257](https://github.com/marskal/marskal/pull/257))
- The task lists, project, folder, and tag pages, the sidebar, and the inspector are rebuilt so they respond at once. Checking off, flagging, moving, and adding tasks now show right away instead of waiting for the server, which you notice most on a slow connection. They look and work as before. ([#260](https://github.com/marskal/marskal/pull/260))
- Settings, Import, and the sign-in and app authorization pages now have a simpler header without the sidebar, since they are forms you visit now and then rather than places you work in. Click the Marskal logo to get back to your tasks. ([#260](https://github.com/marskal/marskal/pull/260))

#### Fixed

- On a server whose database uses a local time zone rather than UTC, the agenda no longer shows tasks on the wrong day, and Defer, Planned, and Due taken from the task or project above are no longer off by that zone's offset. ([#237](https://github.com/marskal/marskal/pull/237))

### Terminal

#### Added

- `marskal agenda` lists today's agenda, earliest first, and counts what is on it, overdue, in the inbox, and flagged. ([#256](https://github.com/marskal/marskal/pull/256))

### iOS

#### Added

- A Flagged tab lists the open tasks you flagged, or whose project you flagged, Inbox included. ([#220](https://github.com/marskal/marskal/pull/220))
- A task's detail shows its tags, with those from its project marked. Add Tags puts more on it, and a swipe takes one off. ([#254](https://github.com/marskal/marskal/pull/254))

#### Changed

- The Inbox, Today, and Flagged are now on a Home tab, which opens your home view at launch and after an hour away. Long-press the app icon to add to the Inbox or open one of them. ([#220](https://github.com/marskal/marskal/pull/220))
- The app and its widgets use the web app's teal as their accent color, in place of the system blue. ([#225](https://github.com/marskal/marskal/pull/225))

## 0.5.0 - 2026-11-29

### Web

#### Added

- A task typed into an outline shows in the inspector beside the list. Leaving its title saves it, and the inspector goes on editing it. ([#122](https://github.com/marskal/marskal/pull/122))
- The add field below the inbox, a project, or a tag shows the new task in the inspector too, with the whole task form, and the first use of a field other than the title saves the task. On a narrow window, where the inspector would cover the list, a new task stays out of it. ([#122](https://github.com/marskal/marskal/pull/122))

### iOS

#### Added

- Indent and outdent tasks from a swipe or a task’s menu, and collapse a task’s subtasks with the chevron before it. ([#192](https://github.com/marskal/marskal/pull/192))

## 0.4.0 - 2026-11-21

### Web

#### Added

- The Inbox link shows how many tasks are waiting to be processed. ([#190](https://github.com/marskal/marskal/pull/190))

#### Changed

- The current sidebar view is highlighted like a selected project, with the disclosure triangle inside the bar, and hovering a row shows a lighter highlight. ([#190](https://github.com/marskal/marskal/pull/190))
- The Review list no longer says how long a project has been due. ([#195](https://github.com/marskal/marskal/pull/195))
- The header badge takes its own color, so two people with the same initials are easy to tell apart. ([#197](https://github.com/marskal/marskal/pull/197))

### Browser extension

#### Added

- A Marskal release that changes the browser extension now has its Firefox and Chromium packages attached on GitHub, with their source. ([#196](https://github.com/marskal/marskal/pull/196))

### Thunderbird extension

#### Added

- A Marskal release that changes the Thunderbird extension now has its .xpi attached on GitHub, with its source. ([#196](https://github.com/marskal/marskal/pull/196))

## 0.3.0 - 2026-11-17

### Web

#### Added

- A Review view lists the projects due for review, with a count in the sidebar. Open one to look it over and mark it reviewed, and the next one due follows. Set how often a project is reviewed in its inspector, and the interval new projects take in Settings.
- Set a name in Settings, or when you register; the header shows its initials instead of your email.
- The sync API turns away an app or extension older than the server supports, and tells it which version to update to.

#### Changed

- The field that adds a task now sits below the list on project, tag, and inbox pages, and the task it adds goes at the bottom. A tag page lists its tasks oldest first. Captures from elsewhere still go to the top of the inbox.

#### Fixed

- Typing Chinese, Japanese, or Korean, the Enter that confirms a character no longer saves a date or picks an option in Go to or a picker, and selecting notes text by dragging out of the notes window no longer closes it.

### Terminal

#### Added

- When the server needs a newer marskal, syncing says which version to update to, and exits with code 6.

#### Security

- Saving your sign-in now makes the token file readable only by you, also when an older file had looser permissions.

### iOS

#### Added

- Add a task straight into a project, or as a subtask from a task's menu or detail, with its Defer, Planned, Due, and tags chosen as you capture it. Pick a place by typing part of a project or folder name, as on the web.
- When the server needs a newer version of the app, Marskal says which one, and keeps your changes to send after the update.

### Browser extension

#### Added

- When the server needs a newer version of the extension, adding a task says which one.

### Thunderbird extension

#### Added

- When the server needs a newer version of the extension, adding a task says which one.

## 0.2.0 - 2026-11-08

### Web

#### Added

- The sidebar shows which version of Marskal is running, at its bottom.

#### Changed

- Task rows mark Defer with an hourglass, Planned with a calendar, and Due with an alarm clock instead of words, and the inspector labels its date fields with the same icons.

#### Fixed

- Live reload works again in development, so saving a file reloads the open browser tab.

### iOS

#### Added

- Set a task's Defer, Planned, and Due in its detail, on a calendar that starts your week where your preferences do, with Today, Tomorrow, and Next Week a tap away. Defer can be indefinite.
- Task lists show each task's Defer, Planned, and Due under its title: the time when it is today, otherwise the day.

#### Changed

- Deferred tasks and projects are hidden from lists until their Defer passes. The Show Deferred button in the toolbar brings them back, on that device.

## 0.1.0 - 2026-11-08

### Web

#### Added

- Capture tasks into the Inbox, then move them to a project or to No project. The Open tasks stream lists what is ready to do. A task is To-Do, Done, or Dropped.
- Projects, filed in project folders that nest. Tasks nest under tasks as an outline: drag a row to reorder or indent it, and collapse what you are not working on.
- Nested tags on tasks and projects. A project's tags count for its tasks, and each tag has a page. A tag can be Active, On Hold, or Dropped; an on-hold or dropped tag makes its tasks unavailable.
- Defer, Planned, and Due dates on tasks and projects. The agenda lists each day's planned and due items, overdue ones included, and deferred tasks wait until their day.
- Repeating tasks and projects: every few minutes to every few years, on chosen weekdays or days of the month (also counted from the end), on a fixed schedule or counted from completion, ending on a date or after a number of times. The next occurrence keeps the subtasks, and a task shows its earlier occurrences.
- A URL on each task and project, and a flag to mark what matters.
- Import from Todoist and from OmniFocus backups: folders, projects, tags, subtasks, dates, and repeats. Importing again updates what you have not changed since. Anything an import could not bring over is tagged "Import problems", with a note saying what.
- Type dates as you would say them, such as "tomorrow", "next fri evening", "in 2 weeks", or "i morgen", in English or Danish, or pick one from a calendar.
- Go to any view, project, folder, or tag by typing its name. The same picker moves a task.
- The inspector edits the selected task: title, URL, notes (in a wide window when they are long), place, tags, dates, flag, and repeat.
- Rearrange folders, projects, and tags as outlines in the sidebar, and collapse them.
- A layout for phones, with a menu drawer, a tab bar, and an add button on every page. The web app can be installed to the home screen.
- Light, dark, and automatic themes, and a choice of standard or Vim keyboard shortcuts.
- Preferences for time zone, locale, first day of the week, and home view. Dates and times follow the chosen locale.
- Show done, dropped, and deferred items when you ask for them. Lists show empty states, and a project shows its task counts.
- Accounts confirm their email address, passwords can be reset, and logging in returns you to the page you were on.
- Sign in apps and devices with a code (the OAuth device grant, through Ory Hydra), and see or sign out devices under Security in the settings.
- A sync API for offline clients: a snapshot and then the changes after it, commands pushed from the device, and a live event stream when your data changes.
- A tab left open across an update asks to reload, and reloads by itself while it is in the background.
- A NixOS package and module, with Postgres and Ory Hydra on the same host, and a health URL that checks the database.

#### Security

- Pages send the OWASP security headers, and cross-site page requests are refused by their Fetch Metadata.

#### Upgrading

- Databases use Postgres's built-in collation, `PG_UNICODE_FAST` (ADR 0034). A database created before cannot be switched: dump it without `--create` and restore it into one created the new way. This applies to `marskal_hydra` too.

### Terminal

#### Added

- `marskal`, a terminal client that works offline: add, list, show, edit, complete, drop, move, and tag tasks, then sync. Every command can answer in JSON for scripts and agents.
- Sign in with a code shown in the terminal and approved in the browser. Tokens are kept in the system keychain, or in a private file where there is none.
- Dates can be typed as shorthand, the same way as on the web, and tasks carry their URL and flag.
- A Nix package.

#### Security

- The data directory, which holds every task, is created readable by you alone.

### iOS

#### Added

- An iOS app that works offline and syncs: the Inbox, today's agenda, Open tasks, projects and folders, tags, and each task's detail and notes.
- Capture tasks, check them off, and move them between the Inbox and projects.
- Home screen widgets, one of them showing today's agenda.
- Add to the Inbox from Shortcuts and Siri, in English or Danish.
- Changes made elsewhere arrive while the app is open.

### Browser extension

#### Added

- An extension for Firefox and Chromium-based browsers that adds the current page to the Inbox: its title, its address, and any selected text.

### Thunderbird extension

#### Added

- An extension that adds a mail message to the Inbox.

