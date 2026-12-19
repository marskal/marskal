//! UniFFI bindings over `marskal-replica` and `marskal-rules` for the iOS
//! app (ADR 0029, ADR 0039).
//!
//! `core/replica` keeps its borrowed, typed Rust API for the terminal client.
//! This crate puts a [`Store`] behind a mutex, copies every read into an
//! owned record, and passes the sync API's bodies through as JSON text: the
//! shell does the HTTP, and the engine parses what the server sent.
//!
//! Timestamps cross as Unix milliseconds and ids as strings; `uniffi.toml`
//! makes them `Date` and `UUID` in Swift.

use std::sync::{Mutex, MutexGuard};

use jiff::Timestamp;
use marskal_replica as replica;
use marskal_rules as rules;
use uuid::Uuid;

uniffi::setup_scaffolding!();

uniffi::custom_type!(Timestamp, i64, {
    remote,
    lower: |at| at.as_millisecond(),
    try_lift: |ms| Ok(Timestamp::from_millisecond(ms)?),
});

uniffi::custom_type!(Uuid, String, {
    remote,
    lower: |id| id.to_string(),
    try_lift: |text| Ok(Uuid::parse_str(&text)?),
});

/// What can go wrong, as the shell tells them apart.
#[derive(Debug, thiserror::Error, uniffi::Error)]
pub enum StoreError {
    /// No live row has this id.
    #[error("{message}")]
    NotFound { message: String },
    /// The command would break a rule the server also checks.
    #[error("{message}")]
    Invalid { message: String },
    /// The server sent data for another account than the one stored here.
    #[error("this device's local data belongs to another account")]
    OtherAccount,
    /// The store was closed, as when the app leaves the foreground.
    #[error("the store is closed")]
    Closed,
    /// SQLite, or a body that is not what the sync API sends.
    #[error("{message}")]
    Storage { message: String },
}

impl From<replica::Error> for StoreError {
    fn from(error: replica::Error) -> StoreError {
        let message = error.to_string();
        match error {
            replica::Error::NotFound { .. } | replica::Error::Ambiguous { .. } => {
                StoreError::NotFound { message }
            }
            replica::Error::Invalid(_) => StoreError::Invalid { message },
            replica::Error::Sqlite(_) | replica::Error::Json(_) => StoreError::Storage { message },
        }
    }
}

impl From<serde_json::Error> for StoreError {
    fn from(error: serde_json::Error) -> StoreError {
        StoreError::Storage {
            message: error.to_string(),
        }
    }
}

type Result<T> = std::result::Result<T, StoreError>;

/// To-Do, Done, or Dropped, for tasks and projects alike (ADR 0008).
#[derive(Clone, Copy, Debug, PartialEq, Eq, uniffi::Enum)]
pub enum TaskState {
    ToDo,
    Done,
    Dropped,
}

impl From<replica::TaskState> for TaskState {
    fn from(state: replica::TaskState) -> TaskState {
        match state {
            replica::TaskState::ToDo => TaskState::ToDo,
            replica::TaskState::Done => TaskState::Done,
            replica::TaskState::Dropped => TaskState::Dropped,
        }
    }
}

impl From<TaskState> for replica::TaskState {
    fn from(state: TaskState) -> replica::TaskState {
        match state {
            TaskState::ToDo => replica::TaskState::ToDo,
            TaskState::Done => replica::TaskState::Done,
            TaskState::Dropped => replica::TaskState::Dropped,
        }
    }
}

/// Active, On Hold, or Dropped (ADR 0005).
#[derive(Clone, Copy, Debug, PartialEq, Eq, uniffi::Enum)]
pub enum TagState {
    Active,
    OnHold,
    Dropped,
}

/// The view a login opens (ADR 0023).
#[derive(Clone, Copy, Debug, PartialEq, Eq, uniffi::Enum)]
pub enum HomeView {
    Inbox,
    OpenTasks,
    Agenda,
    Flagged,
}

/// Which keyboard map list navigation uses (ADR 0031).
#[derive(Clone, Copy, Debug, PartialEq, Eq, uniffi::Enum)]
pub enum Keymap {
    Standard,
    Vim,
}

/// Where a task lives (ADR 0017).
#[derive(Clone, Copy, Debug, PartialEq, Eq, uniffi::Enum)]
pub enum Location {
    Inbox,
    NoProject,
    Project { id: Uuid },
}

impl From<Location> for replica::Location {
    fn from(location: Location) -> replica::Location {
        match location {
            Location::Inbox => replica::Location::Inbox,
            Location::NoProject => replica::Location::NoProject,
            Location::Project { id } => replica::Location::Project(id),
        }
    }
}

/// Which tasks to list. See `marskal_replica::TaskFilter`.
#[derive(Clone, Copy, Debug, PartialEq, Eq, uniffi::Enum)]
pub enum TaskFilter {
    Open { unavailable: bool },
    Inbox,
    Project { id: Uuid },
    NoProject,
    Tag { id: Uuid },
    Flagged { unavailable: bool },
    All,
}

impl From<TaskFilter> for replica::TaskFilter {
    fn from(filter: TaskFilter) -> replica::TaskFilter {
        match filter {
            TaskFilter::Open { unavailable } => replica::TaskFilter::Open { unavailable },
            TaskFilter::Inbox => replica::TaskFilter::Inbox,
            TaskFilter::Project { id } => replica::TaskFilter::Project(id),
            TaskFilter::NoProject => replica::TaskFilter::NoProject,
            TaskFilter::Tag { id } => replica::TaskFilter::Tag(id),
            TaskFilter::Flagged { unavailable } => replica::TaskFilter::Flagged { unavailable },
            TaskFilter::All => replica::TaskFilter::All,
        }
    }
}

/// Defer, Planned, and Due (ADR 0006).
#[derive(Clone, Debug, Default, PartialEq, Eq, uniffi::Record)]
pub struct Dates {
    pub defer_until: Option<Timestamp>,
    pub deferred_indefinitely: bool,
    pub planned_at: Option<Timestamp>,
    pub due_at: Option<Timestamp>,
}

/// A tag on a task, with the names from the root down.
#[derive(Clone, Debug, PartialEq, Eq, uniffi::Record)]
pub struct TagPath {
    pub id: Uuid,
    pub path: Vec<String>,
    /// From the task's project, not on the task itself: untagging the
    /// task does not take it off.
    #[uniffi(default = false)]
    pub inherited: bool,
}

/// A task as a list shows it: its own fields, and what is derived from the
/// tasks above it, its project, and its tags.
#[derive(Clone, Debug, PartialEq, uniffi::Record)]
pub struct TaskItem {
    pub id: Uuid,
    pub title: String,
    pub notes: Option<String>,
    pub url: Option<String>,
    pub state: TaskState,
    pub inbox: bool,
    pub project_id: Option<Uuid>,
    /// The project's title, if the task is in one.
    pub project: Option<String>,
    pub parent_id: Option<Uuid>,
    /// Depth in the outline: 0 for a top-level task.
    pub depth: u32,
    /// Its own flag. `flagged` also counts the project's (ADR 0025).
    pub own_flagged: bool,
    pub flagged: bool,
    /// Its own dates, as an edit form shows them.
    pub dates: Dates,
    /// The dates it goes by, its own or inherited.
    pub effective: Dates,
    /// Own tags, then the project's.
    pub tags: Vec<TagPath>,
    pub deferred: bool,
    pub overdue: bool,
    pub available: bool,
    /// Done or Dropped, by its own state or one above it.
    pub resolved: bool,
    pub series_id: Option<Uuid>,
    pub resolved_at: Option<Timestamp>,
    pub inserted_at: Option<Timestamp>,
}

/// A task on the agenda, and the time it is there for.
#[derive(Clone, Debug, PartialEq, uniffi::Record)]
pub struct AgendaItem {
    pub task: TaskItem,
    /// Its Due when that is on the agenda, otherwise its Planned.
    pub at: Timestamp,
    /// On the agenda by its Due, not its Planned.
    pub due: bool,
}

#[derive(Clone, Debug, PartialEq, uniffi::Record)]
pub struct ProjectItem {
    pub id: Uuid,
    pub title: String,
    pub notes: Option<String>,
    pub url: Option<String>,
    pub flagged: bool,
    pub state: TaskState,
    pub folder_id: Option<Uuid>,
    /// Its place among its folder's subfolders and projects, compared byte
    /// by byte. `None` until the server gives it one (ADR 0009).
    pub rank: Option<String>,
    pub dates: Dates,
    pub series_id: Option<Uuid>,
    /// How far apart its reviews are, as ISO 8601 date parts (`P7D`,
    /// `P1M`); `None` is Never (ADR 0026). `parse_review_interval` reads it.
    #[uniffi(default = None)]
    pub review_interval: Option<String>,
    /// The day on the user's clock it is next due for review; `None`
    /// exactly when the interval is.
    #[uniffi(default = None)]
    pub next_review_on: Option<LocalDate>,
    #[uniffi(default = None)]
    pub last_reviewed_at: Option<Timestamp>,
    pub inserted_at: Option<Timestamp>,
}

/// A project due for review, as the Review view lists it (ADR 0026).
#[derive(Clone, Debug, PartialEq, uniffi::Record)]
pub struct ReviewItem {
    pub project: ProjectItem,
    /// The folder names from the top down to its folder; empty when it is
    /// in none.
    pub folder_path: Vec<String>,
    /// Its folder, or one above it, is Dropped.
    pub in_dropped_folder: bool,
    /// Deferred until later, or indefinitely.
    pub deferred: bool,
    /// To-Do, not deferred, and with no available task (ADR 0008).
    pub stalled: bool,
}

/// A new project's review interval (ADR 0026). Leaving it out takes the
/// user's default.
#[derive(Clone, Debug, PartialEq, Eq, uniffi::Enum)]
pub enum ReviewChoice {
    Never,
    /// ISO 8601 date parts, such as `P2W`, as `parse_review_interval`
    /// reads them.
    Every {
        interval: String,
    },
}

/// A review interval, read: the parts the server keeps it in. Weeks are
/// days, so a whole number of weeks is `days % 7 == 0`.
#[derive(Clone, Debug, PartialEq, Eq, uniffi::Record)]
pub struct ReviewInterval {
    /// As the server sends it: `P14D`, `P1Y2M`.
    pub text: String,
    pub years: u32,
    pub months: u32,
    pub days: u32,
}

#[derive(Clone, Debug, PartialEq, Eq, uniffi::Record)]
pub struct FolderItem {
    pub id: Uuid,
    pub name: String,
    pub parent_id: Option<Uuid>,
    /// As for a project's.
    pub rank: Option<String>,
    /// False for a dropped folder.
    pub active: bool,
}

#[derive(Clone, Debug, PartialEq, Eq, uniffi::Record)]
pub struct TagItem {
    pub id: Uuid,
    pub name: String,
    pub parent_id: Option<Uuid>,
    pub path: Vec<String>,
    pub state: TagState,
    pub rank: Option<String>,
}

#[derive(Clone, Debug, PartialEq, Eq, uniffi::Record)]
pub struct Preferences {
    pub timezone: String,
    /// The ISO day weeks start on, 1 for Monday.
    pub week_start: u8,
    /// The CLDR locale dates are formatted in, such as `en-DK` (ADR 0027).
    pub locale: String,
    pub home_view: HomeView,
    pub keymap: Keymap,
    /// The review interval new projects take; `None` is Never (ADR 0026).
    pub default_review_interval: Option<String>,
}

/// What a shell shows about sync.
#[derive(Clone, Debug, PartialEq, Eq, uniffi::Record)]
pub struct SyncStatus {
    pub user_id: Option<String>,
    pub pending: u64,
    pub unseen_rejections: u64,
    pub last_synced_at: Option<Timestamp>,
}

/// A command the server refused (ADR 0019).
#[derive(Clone, Debug, PartialEq, Eq, uniffi::Record)]
pub struct Rejection {
    pub command_id: String,
    pub entity: String,
    pub entity_id: String,
    pub op: String,
    pub reason: String,
    pub rejected_at: Option<Timestamp>,
}

/// A task to capture. Without a location or a parent it goes to the inbox.
#[derive(Clone, Debug, Default, PartialEq, uniffi::Record)]
pub struct NewTask {
    pub title: String,
    #[uniffi(default = None)]
    pub notes: Option<String>,
    #[uniffi(default = None)]
    pub url: Option<String>,
    #[uniffi(default = false)]
    pub flagged: bool,
    #[uniffi(default = None)]
    pub location: Option<Location>,
    #[uniffi(default = None)]
    pub parent_id: Option<Uuid>,
    #[uniffi(default = None)]
    pub deferred: Option<Defer>,
    #[uniffi(default = None)]
    pub planned_at: Option<Timestamp>,
    #[uniffi(default = None)]
    pub due_at: Option<Timestamp>,
}

/// Deferred until an instant, or with no end (ADR 0006).
#[derive(Clone, Copy, Debug, PartialEq, Eq, uniffi::Enum)]
pub enum Defer {
    Until { at: Timestamp },
    Indefinitely,
}

/// One field of a task to change, or clear with `None`.
#[derive(Clone, Debug, PartialEq, uniffi::Enum)]
pub enum TaskChange {
    Title {
        title: String,
    },
    Notes {
        notes: Option<String>,
    },
    /// Blank clears it too.
    Url {
        url: Option<String>,
    },
    Flagged {
        flagged: bool,
    },
    Planned {
        at: Option<Timestamp>,
    },
    Due {
        at: Option<Timestamp>,
    },
    Deferred {
        deferred: Option<Defer>,
    },
}

/// One field of a project to change, or clear with `None`.
#[derive(Clone, Debug, PartialEq, uniffi::Enum)]
pub enum ProjectChange {
    Title {
        title: String,
    },
    Notes {
        notes: Option<String>,
    },
    /// Blank clears it too.
    Url {
        url: Option<String>,
    },
    Flagged {
        flagged: bool,
    },
    Planned {
        at: Option<Timestamp>,
    },
    Due {
        at: Option<Timestamp>,
    },
    Deferred {
        deferred: Option<Defer>,
    },
    /// The folder it is filed in, or none (ADR 0009).
    Folder {
        folder_id: Option<Uuid>,
    },
}

#[derive(Clone, Debug, Default, PartialEq, uniffi::Record)]
pub struct NewProject {
    pub title: String,
    #[uniffi(default = None)]
    pub notes: Option<String>,
    #[uniffi(default = None)]
    pub url: Option<String>,
    #[uniffi(default = false)]
    pub flagged: bool,
    #[uniffi(default = None)]
    pub folder_id: Option<Uuid>,
    /// `None` takes the user's default interval (ADR 0026).
    #[uniffi(default = None)]
    pub review: Option<ReviewChoice>,
    /// The first review day; without it, today plus the interval.
    #[uniffi(default = None)]
    pub next_review_on: Option<LocalDate>,
}

/// The body for `POST /api/v1/sync/push`, and how many commands it holds.
#[derive(Clone, Debug, PartialEq, Eq, uniffi::Record)]
pub struct PushBatch {
    pub body: String,
    pub count: u64,
}

/// What one push did to the outbox.
#[derive(Clone, Copy, Debug, PartialEq, Eq, uniffi::Record)]
pub struct PushSummary {
    /// Results the server sent. Fewer than the batch means it stopped part
    /// way, and the rest go next time.
    pub answered: u64,
    pub accepted: u64,
    pub rejected: u64,
}

/// What one pull brought.
#[derive(Clone, Debug, PartialEq, Eq, uniffi::Record)]
pub struct PullSummary {
    pub cursor: i64,
    /// Pull again: the server has more after this cursor.
    pub more: bool,
}

/// The local database (ADR 0029): one SQLite file in the App Group, opened
/// by the app and by the widget. Close it before the app is suspended, so
/// it holds no lock; every call after that fails with `Closed`.
#[derive(uniffi::Object)]
pub struct Store {
    inner: Mutex<Option<replica::Store>>,
}

#[uniffi::export]
impl Store {
    /// Opens or creates the database at `path` and migrates it.
    #[uniffi::constructor]
    pub fn open(path: String) -> Result<Store> {
        Ok(Store {
            inner: Mutex::new(Some(replica::Store::open(path)?)),
        })
    }

    /// Closes the database. Calls after this fail with `Closed`.
    pub fn close(&self) {
        self.lock().take();
    }

    /// Changes when another process commits a write, such as the widget.
    pub fn data_version(&self) -> Result<i64> {
        self.with(|store| Ok(store.data_version()?))
    }

    pub fn status(&self) -> Result<SyncStatus> {
        self.with(|store| {
            let status = store.status()?;
            Ok(SyncStatus {
                user_id: status.user_id,
                pending: status.pending as u64,
                unseen_rejections: status.unseen_rejections as u64,
                last_synced_at: timestamp(&status.last_synced_at),
            })
        })
    }

    /// The user's preferences, once a pull has brought them (ADR 0023).
    pub fn preferences(&self) -> Result<Option<Preferences>> {
        self.with(|store| Ok(store.preferences()?.map(preferences)))
    }

    pub fn tasks(&self, filter: TaskFilter) -> Result<Vec<TaskItem>> {
        self.with(|store| {
            let world = store.world()?;
            Ok(world.tasks(filter.into()).into_iter().map(task).collect())
        })
    }

    /// The agenda for the day that ends at `until`, earlier days' open
    /// tasks included. See `marskal_replica::World::agenda`.
    pub fn agenda(&self, until: Timestamp) -> Result<Vec<AgendaItem>> {
        self.with(|store| {
            let world = store.world()?;
            Ok(world
                .agenda(until)
                .into_iter()
                .map(|entry| AgendaItem {
                    task: task(entry.view),
                    at: entry.at,
                    due: entry.due,
                })
                .collect())
        })
    }

    /// A live task, or `None`.
    pub fn task(&self, id: Uuid) -> Result<Option<TaskItem>> {
        self.with(|store| {
            let world = store.world()?;
            Ok(world.task(id).map(|t| task(world.view(t))))
        })
    }

    /// Every live project, resolved ones too, by title.
    pub fn projects(&self) -> Result<Vec<ProjectItem>> {
        self.with(|store| {
            let mut projects: Vec<ProjectItem> =
                store.world()?.projects.into_iter().map(project).collect();
            projects.sort_by_cached_key(|p| (p.title.to_lowercase(), p.id));
            Ok(projects)
        })
    }

    /// Every live folder, by name.
    pub fn folders(&self) -> Result<Vec<FolderItem>> {
        self.with(|store| {
            let mut folders: Vec<FolderItem> = store
                .world()?
                .folders
                .into_iter()
                .map(|f| FolderItem {
                    id: f.id,
                    name: f.name,
                    parent_id: f.parent_id,
                    rank: f.rank,
                    active: f.state == replica::FolderState::Active,
                })
                .collect();
            folders.sort_by_cached_key(|f| (f.name.to_lowercase(), f.id));
            Ok(folders)
        })
    }

    /// Every live tag, by path.
    pub fn tags(&self) -> Result<Vec<TagItem>> {
        self.with(|store| {
            let world = store.world()?;
            let mut tags: Vec<TagItem> = world.tags.iter().map(|t| tag_item(&world, t)).collect();
            tags.sort_by_cached_key(|t| {
                (
                    t.path.iter().map(|p| p.to_lowercase()).collect::<Vec<_>>(),
                    t.id,
                )
            });
            Ok(tags)
        })
    }

    /// Tags matching what the user typed, best first, as the web's tag
    /// autocomplete has them (ADR 0005). Dropped tags are not offered. The
    /// query is compared as given: normalize it to NFC first.
    pub fn search_tags(&self, query: String, limit: u32) -> Result<Vec<TagItem>> {
        self.with(|store| {
            let world = store.world()?;
            Ok(world
                .search_tags(&query, limit as usize)
                .into_iter()
                .map(|t| tag_item(&world, t))
                .collect())
        })
    }

    /// Captures a task. Returns its id.
    pub fn add_task(&self, new: NewTask) -> Result<Uuid> {
        self.with(|store| {
            Ok(store.add_task(replica::NewTask {
                title: new.title,
                notes: new.notes,
                url: new.url,
                flagged: new.flagged,
                location: new.location.map(Into::into),
                parent_id: new.parent_id,
                section_id: None,
                defer_until: match new.deferred {
                    Some(Defer::Until { at }) => Some(at),
                    _ => None,
                },
                deferred_indefinitely: new.deferred == Some(Defer::Indefinitely),
                planned_at: new.planned_at,
                due_at: new.due_at,
            })?)
        })
    }

    /// Changes fields of a task, as one command.
    pub fn edit_task(&self, id: Uuid, changes: Vec<TaskChange>) -> Result<()> {
        let mut patch = replica::TaskPatch::default();
        for change in changes {
            match change {
                TaskChange::Title { title } => patch.title = Some(title),
                TaskChange::Notes { notes } => patch.notes = Some(notes),
                TaskChange::Url { url } => patch.url = Some(url),
                TaskChange::Flagged { flagged } => patch.flagged = Some(flagged),
                TaskChange::Planned { at } => patch.planned_at = Some(at),
                TaskChange::Due { at } => patch.due_at = Some(at),
                TaskChange::Deferred { deferred } => match deferred {
                    Some(Defer::Indefinitely) => patch.defer_indefinitely = true,
                    Some(Defer::Until { at }) => patch.defer_until = Some(Some(at)),
                    None => patch.defer_until = Some(None),
                },
            }
        }
        self.with(|store| Ok(store.edit_task(id, patch)?))
    }

    /// Marks a task Done, Dropped, or To-Do again.
    pub fn set_task_state(&self, id: Uuid, state: TaskState) -> Result<()> {
        self.with(|store| Ok(store.set_task_state(id, state.into())?))
    }

    /// Moves a task, with its subtasks, out of its parent.
    pub fn move_task(&self, id: Uuid, location: Location) -> Result<()> {
        self.with(|store| Ok(store.move_task(id, location.into())?))
    }

    /// Makes a task the last subtask of `parent_id`, or top-level for `None`.
    pub fn set_parent(&self, id: Uuid, parent_id: Option<Uuid>) -> Result<()> {
        self.with(|store| Ok(store.set_parent(id, parent_id)?))
    }

    /// Makes a task the last subtask of the sibling above it.
    pub fn indent_task(&self, id: Uuid) -> Result<()> {
        self.with(|store| Ok(store.indent_task(id)?))
    }

    /// Moves a subtask out of its parent, to just after it.
    pub fn outdent_task(&self, id: Uuid) -> Result<()> {
        self.with(|store| Ok(store.outdent_task(id)?))
    }

    /// Deletes a task and its subtasks.
    pub fn delete_task(&self, id: Uuid) -> Result<()> {
        self.with(|store| Ok(store.delete_task(id)?))
    }

    /// Creates a project. Returns its id.
    pub fn add_project(&self, new: NewProject) -> Result<Uuid> {
        self.with(|store| {
            Ok(store.add_project(replica::NewProject {
                title: new.title,
                notes: new.notes,
                url: new.url,
                flagged: new.flagged,
                folder_id: new.folder_id,
                review_interval: new.review.map(|review| match review {
                    ReviewChoice::Never => None,
                    ReviewChoice::Every { interval } => Some(interval),
                }),
                next_review_on: new.next_review_on.map(civil_date).transpose()?,
            })?)
        })
    }

    pub fn set_project_state(&self, id: Uuid, state: TaskState) -> Result<()> {
        self.with(|store| Ok(store.set_project_state(id, state.into())?))
    }

    pub fn set_project_flagged(&self, id: Uuid, flagged: bool) -> Result<()> {
        self.with(|store| Ok(store.set_project_flagged(id, flagged)?))
    }

    /// Changes fields of a project, as one command.
    pub fn edit_project(&self, id: Uuid, changes: Vec<ProjectChange>) -> Result<()> {
        let mut patch = replica::ProjectPatch::default();
        for change in changes {
            match change {
                ProjectChange::Title { title } => patch.title = Some(title),
                ProjectChange::Notes { notes } => patch.notes = Some(notes),
                ProjectChange::Url { url } => patch.url = Some(url),
                ProjectChange::Flagged { flagged } => patch.flagged = Some(flagged),
                ProjectChange::Planned { at } => patch.planned_at = Some(at),
                ProjectChange::Due { at } => patch.due_at = Some(at),
                ProjectChange::Deferred { deferred } => match deferred {
                    Some(Defer::Indefinitely) => patch.defer_indefinitely = true,
                    Some(Defer::Until { at }) => patch.defer_until = Some(Some(at)),
                    None => patch.defer_until = Some(None),
                },
                ProjectChange::Folder { folder_id } => patch.folder_id = Some(folder_id),
            }
        }
        self.with(|store| Ok(store.edit_project(id, patch)?))
    }

    /// The projects due for review today on the user's clock, by next
    /// review day, then in sidebar order (ADR 0026). Deferred projects and
    /// those in Dropped folders are included.
    pub fn projects_due_for_review(&self) -> Result<Vec<ReviewItem>> {
        self.with(|store| {
            let today = store.today()?;
            Ok(store
                .world()?
                .due_for_review(today)
                .into_iter()
                .map(|view| ReviewItem {
                    project: project(view.project),
                    folder_path: view.folder_path,
                    in_dropped_folder: view.in_dropped_folder,
                    deferred: view.deferred,
                    stalled: view.stalled,
                })
                .collect())
        })
    }

    /// How many projects are due for review today, for the sidebar.
    pub fn review_count(&self) -> Result<u64> {
        self.with(|store| {
            let today = store.today()?;
            Ok(store.world()?.due_for_review_count(today) as u64)
        })
    }

    /// Today on the user's clock, the day reviews are counted from.
    pub fn today(&self) -> Result<LocalDate> {
        self.with(|store| Ok(local_date(store.today()?)))
    }

    /// Marks a project reviewed now: next due its interval after today.
    /// `Invalid` for a project set to Never.
    pub fn mark_project_reviewed(&self, id: Uuid) -> Result<()> {
        self.with(|store| Ok(store.mark_project_reviewed(id)?))
    }

    /// Sets a project's review interval, or Never for `None`. The next
    /// review day counts from the last review, or the day it was made.
    pub fn set_project_review_interval(&self, id: Uuid, interval: Option<String>) -> Result<()> {
        self.with(|store| Ok(store.set_project_review_interval(id, interval.as_deref())?))
    }

    /// Moves a project's next review day. `Invalid` under Never.
    pub fn set_project_next_review_on(&self, id: Uuid, day: LocalDate) -> Result<()> {
        let day = civil_date(day)?;
        self.with(|store| Ok(store.set_project_next_review_on(id, day)?))
    }

    /// Sets the review interval new projects take, or Never for `None`.
    pub fn set_default_review_interval(&self, interval: Option<String>) -> Result<()> {
        self.with(|store| Ok(store.set_default_review_interval(interval.as_deref())?))
    }

    /// Creates a tag under `parent_id`, or at the top. Returns its id.
    pub fn add_tag(&self, name: String, parent_id: Option<Uuid>) -> Result<Uuid> {
        self.with(|store| Ok(store.add_tag(&name, parent_id)?))
    }

    pub fn tag_task(&self, task_id: Uuid, tag_id: Uuid) -> Result<()> {
        self.with(|store| Ok(store.tag_task(task_id, tag_id)?))
    }

    pub fn untag_task(&self, task_id: Uuid, tag_id: Uuid) -> Result<()> {
        self.with(|store| Ok(store.untag_task(task_id, tag_id)?))
    }

    pub fn tag_project(&self, project_id: Uuid, tag_id: Uuid) -> Result<()> {
        self.with(|store| Ok(store.tag_project(project_id, tag_id)?))
    }

    pub fn untag_project(&self, project_id: Uuid, tag_id: Uuid) -> Result<()> {
        self.with(|store| Ok(store.untag_project(project_id, tag_id)?))
    }

    /// The oldest `limit` commands not yet accepted, as a push body, or
    /// `None` when the outbox is empty.
    pub fn push_batch(&self, limit: u64) -> Result<Option<PushBatch>> {
        self.with(|store| {
            let commands = store.pending(limit as usize)?;
            if commands.is_empty() {
                return Ok(None);
            }
            Ok(Some(PushBatch {
                count: commands.len() as u64,
                body: serde_json::json!({ "commands": commands }).to_string(),
            }))
        })
    }

    /// Takes a push response's results out of the outbox.
    pub fn record_push(&self, response: String) -> Result<PushSummary> {
        #[derive(serde::Deserialize)]
        struct Body {
            results: Vec<replica::PushResult>,
        }
        let body: Body = serde_json::from_str(&response)?;

        self.with(|store| {
            let summary = store.record_push(&body.results)?;
            Ok(PushSummary {
                answered: body.results.len() as u64,
                accepted: summary.accepted as u64,
                rejected: summary.rejected as u64,
            })
        })
    }

    /// The cursor for the next pull, or `None` to ask for a snapshot.
    pub fn pull_cursor(&self) -> Result<Option<i64>> {
        self.with(|store| Ok(store.pull_cursor()?))
    }

    /// Asks for a snapshot on the next pull, as after `410 Gone`.
    pub fn reset_cursor(&self) -> Result<()> {
        self.with(|store| Ok(store.reset_cursor()?))
    }

    /// Merges a pull response. Fails with `OtherAccount`, changing
    /// nothing, when the local data belongs to another user.
    pub fn apply_pull(&self, response: String) -> Result<PullSummary> {
        let response: replica::PullResponse = serde_json::from_str(&response)?;

        self.with(|store| {
            if let Some(local) = store.status()?.user_id
                && local != response.user.id
            {
                return Err(StoreError::OtherAccount);
            }

            store.apply_pull(&response)?;
            Ok(PullSummary {
                cursor: response.cursor,
                more: response.more,
            })
        })
    }

    /// Records a finished push and pull.
    pub fn mark_synced(&self) -> Result<()> {
        self.with(|store| Ok(store.mark_synced()?))
    }

    /// Commands the server refused, newest first.
    pub fn rejections(&self, unseen: bool) -> Result<Vec<Rejection>> {
        self.with(|store| {
            Ok(store
                .rejections(unseen)?
                .into_iter()
                .map(|r| Rejection {
                    rejected_at: timestamp(&Some(r.rejected_at)),
                    command_id: r.command_id,
                    entity: r.entity,
                    entity_id: r.entity_id,
                    op: r.op,
                    reason: r.reason,
                })
                .collect())
        })
    }

    pub fn mark_rejections_seen(&self) -> Result<()> {
        self.with(|store| Ok(store.mark_rejections_seen()?))
    }
}

impl Store {
    fn lock(&self) -> MutexGuard<'_, Option<replica::Store>> {
        // A panic inside a call leaves the store as SQLite left it, which
        // rolled back any open transaction.
        self.inner
            .lock()
            .unwrap_or_else(|poisoned| poisoned.into_inner())
    }

    fn with<T>(&self, f: impl FnOnce(&mut replica::Store) -> Result<T>) -> Result<T> {
        match self.lock().as_mut() {
            Some(store) => f(store),
            None => Err(StoreError::Closed),
        }
    }
}

/// Whether a URL may go on a task or project (ADR 0022).
#[uniffi::export]
pub fn url_is_valid(url: String) -> bool {
    rules::url::valid(&url)
}

/// What a [`SearchTarget`] is, in the order Go to ranks kinds that match
/// equally well (ADR 0033).
#[derive(Clone, Copy, Debug, PartialEq, Eq, uniffi::Enum)]
pub enum TargetKind {
    /// A place the shell names itself, such as the Inbox.
    View,
    Project,
    Folder,
    Tag,
}

/// Somewhere to go or put a task, by its path: a project's folders and
/// title, say. `hidden` when the sidebar leaves it out.
#[derive(Clone, Debug, PartialEq, Eq, uniffi::Record)]
pub struct SearchTarget {
    pub kind: TargetKind,
    pub path: Vec<String>,
    pub hidden: bool,
}

/// The targets matching what the user typed, best first, as indices into
/// `targets`, ranked as the web's Go to and location picker rank them
/// (ADR 0033). The query is compared as given: normalize it to NFC first.
#[uniffi::export]
pub fn search_targets(targets: Vec<SearchTarget>, query: String, limit: u32) -> Vec<u32> {
    let targets: Vec<rules::path_search::Target> = targets
        .into_iter()
        .map(|t| rules::path_search::Target {
            kind: match t.kind {
                TargetKind::View => rules::path_search::Kind::View,
                TargetKind::Project => rules::path_search::Kind::Project,
                TargetKind::Folder => rules::path_search::Kind::Folder,
                TargetKind::Tag => rules::path_search::Kind::Tag,
            },
            path: t.path,
            hidden: t.hidden,
        })
        .collect();
    rules::path_search::rank(&targets, &query, limit as usize)
        .into_iter()
        .map(|i| i as u32)
        .collect()
}

/// Which date a day is for, since each has its own default time.
#[derive(Clone, Copy, Debug, PartialEq, Eq, uniffi::Enum)]
pub enum DateField {
    Defer,
    Planned,
    Due,
}

impl From<DateField> for rules::dates::DateField {
    fn from(field: DateField) -> rules::dates::DateField {
        match field {
            DateField::Defer => rules::dates::DateField::Defer,
            DateField::Planned => rules::dates::DateField::Planned,
            DateField::Due => rules::dates::DateField::Due,
        }
    }
}

/// A day on a calendar, in no zone.
#[derive(Clone, Copy, Debug, PartialEq, Eq, uniffi::Record)]
pub struct LocalDate {
    pub year: i16,
    pub month: i8,
    pub day: i8,
}

/// A time on a wall clock.
#[derive(Clone, Copy, Debug, PartialEq, Eq, uniffi::Record)]
pub struct LocalTime {
    pub hour: i8,
    pub minute: i8,
}

/// The time a day gets for `field` when none is given: Defer 00:00,
/// Planned 09:00, Due 17:00.
#[uniffi::export]
pub fn default_time(field: DateField) -> LocalTime {
    let time = rules::dates::DateField::from(field).default_time();
    LocalTime {
        hour: time.hour(),
        minute: time.minute(),
    }
}

/// The instant for `date` at `time`, or the field's default time, on the
/// wall clock of the IANA zone `zone`. A time a DST change skips moves
/// forward; a repeated one takes the first.
#[uniffi::export]
pub fn local_instant(
    date: LocalDate,
    time: Option<LocalTime>,
    field: DateField,
    zone: String,
) -> Result<Timestamp> {
    let invalid = |error: jiff::Error| StoreError::Invalid {
        message: error.to_string(),
    };
    let zone = jiff::tz::TimeZone::get(&zone).map_err(invalid)?;
    let date = jiff::civil::Date::new(date.year, date.month, date.day).map_err(invalid)?;
    let time = time
        .map(|t| jiff::civil::Time::new(t.hour, t.minute, 0, 0))
        .transpose()
        .map_err(invalid)?;
    Ok(rules::dates::from_local(date, time, field.into(), &zone))
}

/// Reads a review interval as typed in Custom: ISO 8601 date parts, such
/// as `P2W3D`, letters in either case (ADR 0026). `None` for a time part,
/// a negative or zero interval, or anything else.
#[uniffi::export]
pub fn parse_review_interval(text: String) -> Option<ReviewInterval> {
    let span = rules::review::parse(&text)?;
    Some(ReviewInterval {
        text: rules::review::format(span)?,
        years: span.get_years().try_into().ok()?,
        months: span.get_months().try_into().ok()?,
        days: span.get_days().try_into().ok()?,
    })
}

/// The day `interval` after `from`: years and months first, then days,
/// clamped to a short month's end. `None` for an invalid interval.
#[uniffi::export]
pub fn next_review_on(from: LocalDate, interval: String) -> Result<Option<LocalDate>> {
    let from = civil_date(from)?;
    Ok(rules::review::parse(&interval)
        .and_then(|span| rules::review::next_review_on(from, span))
        .map(local_date))
}

fn civil_date(day: LocalDate) -> Result<jiff::civil::Date> {
    jiff::civil::Date::new(day.year, day.month, day.day).map_err(|error| StoreError::Invalid {
        message: error.to_string(),
    })
}

fn local_date(day: jiff::civil::Date) -> LocalDate {
    LocalDate {
        year: day.year(),
        month: day.month(),
        day: day.day(),
    }
}

fn timestamp(text: &Option<String>) -> Option<Timestamp> {
    text.as_deref().and_then(|t| t.parse().ok())
}

fn dates(
    defer_until: &Option<String>,
    deferred_indefinitely: bool,
    planned_at: &Option<String>,
    due_at: &Option<String>,
) -> Dates {
    Dates {
        defer_until: timestamp(defer_until),
        deferred_indefinitely,
        planned_at: timestamp(planned_at),
        due_at: timestamp(due_at),
    }
}

fn task(view: replica::TaskView) -> TaskItem {
    let t = view.task;
    TaskItem {
        dates: dates(
            &t.defer_until,
            t.deferred_indefinitely,
            &t.planned_at,
            &t.due_at,
        ),
        effective: dates(
            &view.effective.defer_until,
            view.effective.deferred_indefinitely,
            &view.effective.planned_at,
            &view.effective.due_at,
        ),
        resolved_at: timestamp(&t.resolved_at),
        inserted_at: timestamp(&t.inserted_at),
        id: t.id,
        title: t.title,
        notes: t.notes,
        url: t.url,
        state: t.state.into(),
        inbox: t.inbox,
        project_id: t.project_id,
        project: view.project,
        parent_id: t.parent_id,
        depth: view.depth as u32,
        own_flagged: t.flagged,
        flagged: view.flagged,
        tags: view
            .tags
            .into_iter()
            .map(|tag| TagPath {
                id: tag.id,
                path: tag.path,
                inherited: tag.inherited,
            })
            .collect(),
        deferred: view.deferred,
        overdue: view.overdue,
        available: view.available,
        resolved: view.resolved,
        series_id: t.series_id,
    }
}

fn project(p: replica::Project) -> ProjectItem {
    ProjectItem {
        dates: dates(
            &p.defer_until,
            p.deferred_indefinitely,
            &p.planned_at,
            &p.due_at,
        ),
        inserted_at: timestamp(&p.inserted_at),
        next_review_on: p
            .next_review_on
            .as_deref()
            .and_then(|day| day.parse().ok())
            .map(local_date),
        last_reviewed_at: timestamp(&p.last_reviewed_at),
        review_interval: p.review_interval,
        id: p.id,
        title: p.title,
        notes: p.notes,
        url: p.url,
        flagged: p.flagged,
        state: p.state.into(),
        folder_id: p.project_folder_id,
        rank: p.rank,
        series_id: p.series_id,
    }
}

fn tag_item(world: &replica::World, tag: &replica::Tag) -> TagItem {
    TagItem {
        id: tag.id,
        name: tag.name.clone(),
        parent_id: tag.parent_id,
        path: world.tag_path(tag.id),
        state: tag_state(tag.state),
        rank: tag.rank.clone(),
    }
}

fn tag_state(state: replica::TagState) -> TagState {
    match state {
        replica::TagState::Active => TagState::Active,
        replica::TagState::OnHold => TagState::OnHold,
        replica::TagState::Dropped => TagState::Dropped,
    }
}

fn preferences(p: replica::UserPreferences) -> Preferences {
    Preferences {
        timezone: p.timezone,
        week_start: p.week_start,
        locale: p.locale,
        home_view: match p.home_view {
            replica::HomeView::Inbox => HomeView::Inbox,
            replica::HomeView::OpenTasks => HomeView::OpenTasks,
            replica::HomeView::Agenda => HomeView::Agenda,
            replica::HomeView::Flagged => HomeView::Flagged,
        },
        keymap: match p.keymap {
            replica::Keymap::Standard => Keymap::Standard,
            replica::Keymap::Vim => Keymap::Vim,
        },
        default_review_interval: p.default_review_interval,
    }
}
