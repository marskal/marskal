//! What a user does, as commands: the shared logic of every shell. Each
//! operation applies its patch here and queues it for the server in one
//! transaction (ADR 0014).

use jiff::Timestamp;
use jiff::civil::Date;
use jiff::tz::TimeZone;
use rusqlite::{Connection, OptionalExtension, params};
use serde_json::{Map, Value, json};
use uuid::Uuid;

use crate::clock::stamp;
use crate::entity::Entity;
use crate::error::{Error, Result};
use crate::local;
use crate::model::{Layout, Perspective, Placement, Task, TaskState, UserPreferences};
use crate::push::{Command, Op, enqueue};
use crate::store::{Store, meta};
use crate::world::{World, load};
use marskal_rules::ids::{LinkKind, link_id};
use marskal_rules::perspective::placement_id;
use marskal_rules::{rank, review, url};

/// Where a task lives: the inbox, no project, or a project (ADR 0017).
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Location {
    Inbox,
    NoProject,
    Project(Uuid),
}

impl Location {
    fn fields(self) -> Map<String, Value> {
        let (inbox, project_id) = match self {
            Location::Inbox => (true, None),
            Location::NoProject => (false, None),
            Location::Project(id) => (false, Some(id.to_string())),
        };
        object(json!({ "inbox": inbox, "project_id": project_id }))
    }
}

/// A task to capture. Without a location or a parent it goes to the inbox.
#[derive(Clone, Debug, Default, PartialEq)]
pub struct NewTask {
    pub title: String,
    pub notes: Option<String>,
    /// Absolute, as [`crate::url::valid`] checks it. Blank means none.
    pub url: Option<String>,
    /// ADR 0025.
    pub flagged: bool,
    pub location: Option<Location>,
    /// A subtask lives where its parent does, whatever `location` says.
    pub parent_id: Option<Uuid>,
    /// A section of the project in `location`, for a top-level task; `None`
    /// is the backlog (ADR 0041).
    pub section_id: Option<Uuid>,
    pub defer_until: Option<Timestamp>,
    pub deferred_indefinitely: bool,
    pub planned_at: Option<Timestamp>,
    pub due_at: Option<Timestamp>,
}

/// Fields to change on a task. `None` leaves a field alone; `Some(None)`
/// clears it.
#[derive(Clone, Debug, Default, PartialEq)]
pub struct TaskPatch {
    pub title: Option<String>,
    pub notes: Option<Option<String>>,
    /// `Some("")` or `Some(None)` clears it.
    pub url: Option<Option<String>>,
    pub flagged: Option<bool>,
    pub planned_at: Option<Option<Timestamp>>,
    pub due_at: Option<Option<Timestamp>>,
    /// Defer until an instant, or `Some(None)` to stop deferring.
    pub defer_until: Option<Option<Timestamp>>,
    /// Defer with no end. Takes the place of an until instant.
    pub defer_indefinitely: bool,
}

/// Fields to change on a project, as [`TaskPatch`] has them for a task,
/// and the folder it is filed in.
#[derive(Clone, Debug, Default, PartialEq)]
pub struct ProjectPatch {
    pub title: Option<String>,
    pub notes: Option<Option<String>>,
    /// `Some("")` or `Some(None)` clears it.
    pub url: Option<Option<String>>,
    pub flagged: Option<bool>,
    pub planned_at: Option<Option<Timestamp>>,
    pub due_at: Option<Option<Timestamp>>,
    pub defer_until: Option<Option<Timestamp>>,
    pub defer_indefinitely: bool,
    /// A folder, or `Some(None)` for none (ADR 0009). The server gives it
    /// its rank there.
    pub folder_id: Option<Option<Uuid>>,
}

/// A project to create.
#[derive(Clone, Debug, Default, PartialEq)]
pub struct NewProject {
    pub title: String,
    pub notes: Option<String>,
    pub url: Option<String>,
    pub flagged: bool,
    pub folder_id: Option<Uuid>,
    /// ADR 0026. `None` takes the user's `default_review_interval`;
    /// `Some(None)` is Never. Text as [`marskal_rules::review::parse`]
    /// reads it.
    pub review_interval: Option<Option<String>>,
    /// The first review day. Without it, today on the user's clock plus
    /// the interval.
    pub next_review_on: Option<Date>,
}

/// Where a card goes in a column of a perspective's board (ADR 0044).
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum CardPlace {
    First,
    Last,
    /// Right after this task's card.
    After(Uuid),
    /// Right before this task's card.
    Before(Uuid),
}

/// The interval a project takes when the preferences have not been pulled
/// yet: the server's default, `P1W`.
const DEFAULT_REVIEW_INTERVAL: &str = "P7D";

/// The most live sections one project may have, as on the server.
const MAX_SECTIONS: i64 = 50;

impl Store {
    /// Applies a command here and queues it for the server.
    pub fn submit(&mut self, command: Command) -> Result<()> {
        self.write(|tx, now| {
            local::apply(tx, &command, now)?;
            enqueue(tx, &command, &stamp(now))
        })
    }

    /// Captures a task. Returns its id.
    pub fn add_task(&mut self, new: NewTask) -> Result<Uuid> {
        let title = title(&new.title)?;
        let url = new.url.as_deref().map(clean_url).transpose()?.flatten();
        let id = new_id();

        self.write(|tx, now| {
            let mut fields = object(json!({ "title": title }));

            let (inbox, project_id) = match new.parent_id {
                Some(parent) => local::location_of(tx, &parent.to_string())?,
                None => {
                    let location = new.location.unwrap_or(Location::Inbox);
                    let fields = location.fields();
                    (
                        fields["inbox"].as_bool().unwrap_or(true),
                        fields["project_id"].as_str().map(str::to_string),
                    )
                }
            };

            fields.insert("inbox".into(), inbox.into());
            fields.insert("project_id".into(), project_id.clone().into());

            if let Some(parent) = new.parent_id {
                fields.insert("parent_id".into(), parent.to_string().into());
            }

            let section = match new.section_id {
                Some(section) if new.parent_id.is_none() && project_id.is_some() => {
                    let section = section.to_string();
                    fields.insert("section_id".into(), section.clone().into());
                    Some(section)
                }
                Some(_) => return Err(not_a_root()),
                None => None,
            };

            let parent = new.parent_id.map(|p| p.to_string());
            let rank = local::default_rank(
                tx,
                parent.as_deref(),
                inbox,
                project_id.as_deref(),
                section.as_deref(),
                None,
            )?;
            fields.insert("rank".into(), rank.into());

            if let Some(notes) = &new.notes {
                fields.insert("notes".into(), notes.clone().into());
            }
            if let Some(url) = &url {
                fields.insert("url".into(), url.clone().into());
            }
            if new.flagged {
                fields.insert("flagged".into(), true.into());
            }
            put_time(&mut fields, "planned_at", new.planned_at);
            put_time(&mut fields, "due_at", new.due_at);
            if new.deferred_indefinitely {
                put_defer(&mut fields, None, true);
            } else if new.defer_until.is_some() {
                put_defer(&mut fields, new.defer_until, false);
            }

            run(tx, now, Entity::Task, id, Op::Insert, fields)
        })?;

        Ok(id)
    }

    /// Changes a task's title, notes, URL, flag, or dates.
    pub fn edit_task(&mut self, id: Uuid, patch: TaskPatch) -> Result<()> {
        let fields = item_fields(&patch)?;
        if fields.is_empty() {
            return Ok(());
        }

        self.write(|tx, now| run(tx, now, Entity::Task, id, Op::Patch, fields))
    }

    /// Marks a task Done, Dropped, or To-Do again.
    pub fn set_task_state(&mut self, id: Uuid, state: TaskState) -> Result<()> {
        self.write(|tx, now| {
            let fields = object(json!({ "state": state.as_str() }));
            run(tx, now, Entity::Task, id, Op::Patch, fields)
        })
    }

    /// Moves a task to the inbox, no project, or a project. It leaves its
    /// parent, and its subtasks come along.
    pub fn move_task(&mut self, id: Uuid, location: Location) -> Result<()> {
        self.write(|tx, now| run(tx, now, Entity::Task, id, Op::Patch, location.fields()))
    }

    /// Makes a task the last subtask of `parent_id`, or a top-level task in
    /// its location for `None`.
    pub fn set_parent(&mut self, id: Uuid, parent_id: Option<Uuid>) -> Result<()> {
        self.write(|tx, now| {
            let place = local::outline_place(tx, &id.to_string())?;
            let (inbox, project_id) = match parent_id {
                Some(parent) => local::location_of(tx, &parent.to_string())?,
                None => (place.inbox, place.project_id),
            };
            // A top-level task keeps its section; a subtask has none.
            let section = match parent_id {
                Some(_) => None,
                None => place.section_id,
            };
            let parent = parent_id.map(|p| p.to_string());
            let rank = local::default_rank(
                tx,
                parent.as_deref(),
                inbox,
                project_id.as_deref(),
                section.as_deref(),
                Some(&id.to_string()),
            )?;
            let fields = object(json!({ "parent_id": parent, "rank": rank }));
            run(tx, now, Entity::Task, id, Op::Patch, fields)
        })
    }

    /// Makes a task the last subtask of the sibling above it, as the web
    /// app's indent does. Its subtasks come along.
    pub fn indent_task(&mut self, id: Uuid) -> Result<()> {
        self.write(|tx, now| {
            let place = local::outline_place(tx, &id.to_string())?;
            let above = local::previous_sibling(tx, &place)?
                .ok_or_else(|| Error::Invalid("no task above it to go under".into()))?;
            let rank = local::default_rank(
                tx,
                Some(&above),
                place.inbox,
                place.project_id.as_deref(),
                None,
                Some(&id.to_string()),
            )?;
            let fields = object(json!({ "parent_id": above, "rank": rank }));
            run(tx, now, Entity::Task, id, Op::Patch, fields)
        })
    }

    /// Moves a subtask out of its parent, to just after it, as the web
    /// app's outdent does. At the top of a project it takes the parent's
    /// section (ADR 0041). Its subtasks come along.
    pub fn outdent_task(&mut self, id: Uuid) -> Result<()> {
        self.write(|tx, now| {
            let place = local::outline_place(tx, &id.to_string())?;
            let parent = place
                .parent_id
                .ok_or_else(|| Error::Invalid("the task is not a subtask".into()))?;
            let parent = local::outline_place(tx, &parent)?;
            let rank = local::rank_after(tx, &parent)?;
            let mut fields = object(json!({ "parent_id": parent.parent_id, "rank": rank }));
            if let Some(section) = parent.section_id {
                fields.insert("section_id".into(), section.into());
            }
            run(tx, now, Entity::Task, id, Op::Patch, fields)
        })
    }

    /// Files a top-level task of a project in one of its sections, or in
    /// the backlog for `None`, last there. On a board this moves the card
    /// to another column; it is one patch of the section and the rank
    /// (ADR 0041).
    pub fn file_task(&mut self, id: Uuid, section_id: Option<Uuid>) -> Result<()> {
        self.write(|tx, now| {
            let place = local::outline_place(tx, &id.to_string())?;
            if place.parent_id.is_some() || place.project_id.is_none() {
                return Err(not_a_root());
            }
            let section = section_id.map(|s| s.to_string());
            let rank = local::default_rank(
                tx,
                None,
                place.inbox,
                place.project_id.as_deref(),
                section.as_deref(),
                Some(&id.to_string()),
            )?;
            let fields = object(json!({ "section_id": section, "rank": rank }));
            run(tx, now, Entity::Task, id, Op::Patch, fields)
        })
    }

    /// Adds a section to a project, last. Returns its id. Two sections may
    /// share a name (ADR 0041).
    pub fn add_section(&mut self, project_id: Uuid, name: &str) -> Result<Uuid> {
        let name = section_name(name)?;
        let id = new_id();

        self.write(|tx, now| {
            project_exists(tx, project_id)?;
            let count: i64 = tx.query_row(
                "SELECT count(*) FROM sections WHERE project_id = ?1 AND discarded_at IS NULL",
                [project_id.to_string()],
                |row| row.get(0),
            )?;
            if count >= MAX_SECTIONS {
                return Err(Error::Invalid(
                    "this project already has as many sections as it can".into(),
                ));
            }
            let fields = object(json!({
                "project_id": project_id.to_string(),
                "name": name,
            }));
            run(tx, now, Entity::Section, id, Op::Insert, fields)
        })?;

        Ok(id)
    }

    pub fn rename_section(&mut self, id: Uuid, name: &str) -> Result<()> {
        let name = section_name(name)?;
        self.write(|tx, now| {
            let fields = object(json!({ "name": name }));
            run(tx, now, Entity::Section, id, Op::Patch, fields)
        })
    }

    /// Moves a section right after `after_id`, another section of its
    /// project, or first for `None`.
    pub fn move_section(&mut self, id: Uuid, after_id: Option<Uuid>) -> Result<()> {
        self.write(|tx, now| {
            let rank = section_rank_after(tx, id, after_id)?;
            let fields = object(json!({ "rank": rank }));
            run(tx, now, Entity::Section, id, Op::Patch, fields)
        })
    }

    /// Removes a section. Its To-Do tasks go to the end of the backlog, in
    /// their order, and its Done and Dropped tasks leave it too. No task is
    /// deleted (ADR 0041).
    pub fn delete_section(&mut self, id: Uuid) -> Result<()> {
        self.write(|tx, now| {
            let fields = object(json!({ "discarded_at": stamp(now) }));
            run(tx, now, Entity::Section, id, Op::Patch, fields)
        })
    }

    /// Draws a project as a list or as a board (ADR 0041).
    pub fn set_project_layout(&mut self, id: Uuid, layout: Layout) -> Result<()> {
        self.write(|tx, now| {
            let fields = object(json!({ "layout": layout.as_str() }));
            run(tx, now, Entity::Project, id, Op::Patch, fields)
        })
    }

    /// Moves a card on a perspective's board to `place` in `section_id`,
    /// one of the perspective's sections, or the backlog for `None`
    /// (ADR 0044). The card's placement is written: inserted the first
    /// time, under the pair's id, and patched after that.
    ///
    /// In the backlog, cards never moved come after the placed ones,
    /// oldest first, and have no rank to go between. A card put among
    /// them, or last, first files the To-Do ones ahead of where it goes, in
    /// that order, as the server does: it lands where it was put.
    pub fn move_card(
        &mut self,
        perspective_id: Uuid,
        task_id: Uuid,
        section_id: Option<Uuid>,
        place: CardPlace,
    ) -> Result<()> {
        self.write(|tx, now| {
            let world = World::load(tx, now)?;
            let perspective = world
                .perspective(perspective_id)
                .ok_or_else(|| Error::NotFound {
                    entity: "perspective",
                    id: perspective_id.to_string(),
                })?;
            if world.task(task_id).is_none() {
                return Err(Error::NotFound {
                    entity: "task",
                    id: task_id.to_string(),
                });
            }
            if let Some(id) = section_id
                && !world
                    .perspective_sections(perspective_id)
                    .iter()
                    .any(|s| s.id == id)
            {
                return Err(Error::Invalid(
                    "a card moves only to a section of its own board".into(),
                ));
            }

            // The column's placed cards, the moving one left out.
            let mut column: Vec<&Placement> = world
                .placements
                .iter()
                .filter(|p| {
                    p.perspective_id == perspective_id
                        && p.section_id == section_id
                        && p.task_id != task_id
                })
                .collect();
            column.sort_by(|a, b| a.rank.cmp(&b.rank).then(a.task_id.cmp(&b.task_id)));
            let at = |id: Uuid| column.iter().position(|p| p.task_id == id);
            let rank_of = |i: usize| column.get(i).and_then(|p| p.rank.clone());
            let between = |before: Option<String>, after: Option<String>| {
                rank::between(before.as_deref(), after.as_deref())
                    .ok_or_else(|| Error::Invalid("card ranks are out of order".into()))
            };

            let rank = match (place, section_id) {
                (CardPlace::First, _) => between(None, rank_of(0))?,
                (CardPlace::Last, Some(_)) => {
                    between(column.last().and_then(|p| p.rank.clone()), None)?
                }
                (CardPlace::After(id), _) if at(id).is_some() => {
                    let i = at(id).unwrap_or_default();
                    between(rank_of(i), rank_of(i + 1))?
                }
                (CardPlace::Before(id), _) if at(id).is_some() => {
                    let i = at(id).unwrap_or_default();
                    between(i.checked_sub(1).and_then(rank_of), rank_of(i))?
                }
                (_, Some(_)) => {
                    return Err(Error::Invalid(
                        "a card goes next to a card in the same column".into(),
                    ));
                }
                (place, None) => {
                    let last = file_unplaced(tx, now, &world, perspective, task_id, place)?;
                    between(last, None)?
                }
            };

            let id = placement_id(perspective_id, task_id);
            let section = section_id.map(|s| s.to_string());
            if world.placements.iter().any(|p| p.id == id) {
                let fields = object(json!({ "section_id": section, "rank": rank }));
                run(tx, now, Entity::PerspectivePlacement, id, Op::Patch, fields)
            } else {
                let fields = object(json!({
                    "perspective_id": perspective_id.to_string(),
                    "task_id": task_id.to_string(),
                    "section_id": section,
                    "rank": rank,
                }));
                run(
                    tx,
                    now,
                    Entity::PerspectivePlacement,
                    id,
                    Op::Insert,
                    fields,
                )
            }
        })
    }

    /// Deletes a task and its subtasks. Done and Dropped are how work
    /// normally ends; this is for mistakes (ADR 0014).
    pub fn delete_task(&mut self, id: Uuid) -> Result<()> {
        self.write(|tx, now| {
            let fields = object(json!({ "discarded_at": stamp(now) }));
            run(tx, now, Entity::Task, id, Op::Patch, fields)
        })
    }

    /// Creates a project. Returns its id.
    pub fn add_project(&mut self, new: NewProject) -> Result<Uuid> {
        let title = title(&new.title)?;
        let url = new.url.as_deref().map(clean_url).transpose()?.flatten();
        let id = new_id();

        let interval = match &new.review_interval {
            Some(interval) => Some(interval.as_deref().map(review_interval).transpose()?),
            None => None,
        };

        self.write(|tx, now| {
            // A new project copies the default, as a series copies
            // week_start, and is first due that interval after today.
            let interval = match interval {
                Some(interval) => interval,
                None => match preferences(tx)? {
                    Some(preferences) => preferences.default_review_interval,
                    None => Some(DEFAULT_REVIEW_INTERVAL.to_string()),
                },
            };
            let next = match (&interval, new.next_review_on) {
                (None, None) => None,
                (None, Some(_)) => return Err(never()),
                (Some(_), Some(day)) => Some(day),
                (Some(interval), None) => Some(next_review_on(today(tx, now)?, interval)?),
            };

            let fields = object(json!({
                "title": title,
                "notes": new.notes,
                "url": url,
                "flagged": new.flagged,
                "project_folder_id": new.folder_id.map(|f| f.to_string()),
                "review_interval": interval,
                "next_review_on": next.map(|day| day.to_string()),
            }));
            run(tx, now, Entity::Project, id, Op::Insert, fields)
        })?;

        Ok(id)
    }

    /// Marks a project reviewed now: it is next due its interval after
    /// today on the user's clock (ADR 0026). A project set to Never is not
    /// reviewed.
    pub fn mark_project_reviewed(&mut self, id: Uuid) -> Result<()> {
        self.write(|tx, now| {
            let review = project_review(tx, id)?;
            let interval = review.interval.ok_or_else(never)?;
            let fields = object(json!({
                "last_reviewed_at": stamp(now),
                "next_review_on": next_review_on(today(tx, now)?, &interval)?.to_string(),
            }));
            run(tx, now, Entity::Project, id, Op::Patch, fields)
        })
    }

    /// Sets how far apart a project's reviews are, or `None` for Never.
    /// The next review day moves to the last review, or the day the project
    /// was made, plus the new interval; a day that has passed leaves it due
    /// now. Never clears it (ADR 0026).
    pub fn set_project_review_interval(&mut self, id: Uuid, interval: Option<&str>) -> Result<()> {
        let interval = interval.map(review_interval).transpose()?;

        self.write(|tx, now| {
            let review = project_review(tx, id)?;
            let next = match &interval {
                None => None,
                Some(interval) => {
                    let since = review
                        .last_reviewed_at
                        .or(review.inserted_at)
                        .unwrap_or(now);
                    let day = since.to_zoned_datetime(user_zone(tx)?).date();
                    Some(next_review_on(day, interval)?.to_string())
                }
            };
            let fields = object(json!({
                "review_interval": interval,
                "next_review_on": next,
            }));
            run(tx, now, Entity::Project, id, Op::Patch, fields)
        })
    }

    /// Brings a project's next review forward or pushes it back, without
    /// marking it reviewed. A project set to Never has no review day.
    pub fn set_project_next_review_on(&mut self, id: Uuid, day: Date) -> Result<()> {
        self.write(|tx, now| {
            if project_review(tx, id)?.interval.is_none() {
                return Err(never());
            }
            let fields = object(json!({ "next_review_on": day.to_string() }));
            run(tx, now, Entity::Project, id, Op::Patch, fields)
        })
    }

    /// Sets the review interval new projects take, or `None` for Never
    /// (ADR 0026). Projects that exist keep theirs. Needs the preferences
    /// from a pull.
    pub fn set_default_review_interval(&mut self, interval: Option<&str>) -> Result<()> {
        let interval = interval.map(review_interval).transpose()?;

        self.write(|tx, now| {
            let preferences = preferences(tx)?.ok_or_else(|| Error::NotFound {
                entity: Entity::UserPreferences.as_str(),
                id: "the user's".into(),
            })?;
            let fields = object(json!({ "default_review_interval": interval }));
            run(
                tx,
                now,
                Entity::UserPreferences,
                preferences.id,
                Op::Patch,
                fields,
            )
        })
    }

    /// Today on the user's clock: the zone in their preferences, or the
    /// one the last pull named, or this device's.
    pub fn today(&self) -> Result<Date> {
        today(&self.conn, self.now())
    }

    /// Marks a project Done, Dropped, or To-Do again.
    pub fn set_project_state(&mut self, id: Uuid, state: TaskState) -> Result<()> {
        self.write(|tx, now| {
            let fields = object(json!({ "state": state.as_str() }));
            run(tx, now, Entity::Project, id, Op::Patch, fields)
        })
    }

    /// Flags a project, which flags its tasks, or clears its flag (ADR 0025).
    pub fn set_project_flagged(&mut self, id: Uuid, flagged: bool) -> Result<()> {
        self.write(|tx, now| {
            let fields = object(json!({ "flagged": flagged }));
            run(tx, now, Entity::Project, id, Op::Patch, fields)
        })
    }

    /// Changes a project's title, notes, URL, flag, dates, or folder, as
    /// one command.
    pub fn edit_project(&mut self, id: Uuid, patch: ProjectPatch) -> Result<()> {
        let mut fields = item_fields(&TaskPatch {
            title: patch.title,
            notes: patch.notes,
            url: patch.url,
            flagged: patch.flagged,
            planned_at: patch.planned_at,
            due_at: patch.due_at,
            defer_until: patch.defer_until,
            defer_indefinitely: patch.defer_indefinitely,
        })?;
        if let Some(folder) = patch.folder_id {
            fields.insert(
                "project_folder_id".into(),
                folder.map(|f| f.to_string()).into(),
            );
        }

        if fields.is_empty() {
            return Ok(());
        }

        self.write(|tx, now| run(tx, now, Entity::Project, id, Op::Patch, fields))
    }

    /// Creates a tag under `parent_id`, or at the top. Returns its id.
    pub fn add_tag(&mut self, name: &str, parent_id: Option<Uuid>) -> Result<Uuid> {
        let name = name.trim();
        if name.is_empty() {
            return Err(Error::Invalid("a tag needs a name".into()));
        }

        let id = new_id();
        self.write(|tx, now| {
            let fields = object(json!({
                "name": name,
                "parent_id": parent_id.map(|p| p.to_string()),
            }));
            run(tx, now, Entity::Tag, id, Op::Insert, fields)
        })?;

        Ok(id)
    }

    /// Tags a task. Tagging again after an untag revives the same link row.
    pub fn tag_task(&mut self, task_id: Uuid, tag_id: Uuid) -> Result<()> {
        self.link(Entity::TaskTag, LinkKind::Task, task_id, tag_id, true)
    }

    pub fn untag_task(&mut self, task_id: Uuid, tag_id: Uuid) -> Result<()> {
        self.link(Entity::TaskTag, LinkKind::Task, task_id, tag_id, false)
    }

    pub fn tag_project(&mut self, project_id: Uuid, tag_id: Uuid) -> Result<()> {
        self.link(
            Entity::ProjectTag,
            LinkKind::Project,
            project_id,
            tag_id,
            true,
        )
    }

    pub fn untag_project(&mut self, project_id: Uuid, tag_id: Uuid) -> Result<()> {
        self.link(
            Entity::ProjectTag,
            LinkKind::Project,
            project_id,
            tag_id,
            false,
        )
    }

    fn link(
        &mut self,
        entity: Entity,
        kind: LinkKind,
        owner: Uuid,
        tag: Uuid,
        on: bool,
    ) -> Result<()> {
        let id = link_id(kind, owner, tag);

        self.write(|tx, now| {
            let discarded: Option<Option<String>> = tx
                .query_row(
                    &format!("SELECT discarded_at FROM {} WHERE id = ?1", entity.table()),
                    [id.to_string()],
                    |row| row.get(0),
                )
                .optional()?;

            match (discarded, on) {
                (None, true) => {
                    let owner_field = if kind == LinkKind::Task {
                        "task_id"
                    } else {
                        "project_id"
                    };
                    let fields = object(
                        json!({ owner_field: owner.to_string(), "tag_id": tag.to_string() }),
                    );
                    run(tx, now, entity, id, Op::Insert, fields)
                }
                (Some(Some(_)), true) => run(
                    tx,
                    now,
                    entity,
                    id,
                    Op::Patch,
                    object(json!({ "discarded_at": null })),
                ),
                (Some(None), false) => run(
                    tx,
                    now,
                    entity,
                    id,
                    Op::Patch,
                    object(json!({ "discarded_at": stamp(now) })),
                ),
                // Already as asked.
                _ => Ok(()),
            }
        })
    }
}

fn run(
    conn: &Connection,
    now: Timestamp,
    entity: Entity,
    entity_id: Uuid,
    op: Op,
    fields: Map<String, Value>,
) -> Result<()> {
    let command = Command {
        id: new_id(),
        entity,
        entity_id,
        op,
        fields,
        at: Some(now.to_string()),
    };

    local::apply(conn, &command, now)?;
    enqueue(conn, &command, &stamp(now))
}

// Files the backlog's unplaced To-Do cards, oldest first, ahead of where
// `place` puts a card, after its placed ones. Answers the last rank written,
// or the backlog's last when there is none to file.
fn file_unplaced(
    conn: &Connection,
    now: Timestamp,
    world: &World,
    perspective: &Perspective,
    task_id: Uuid,
    place: CardPlace,
) -> Result<Option<String>> {
    let rule = world.rule(perspective)?;
    let mut unplaced: Vec<&Task> = world
        .tasks
        .iter()
        .filter(|task| {
            task.id != task_id
                && task.state == TaskState::ToDo
                && world.placement(perspective.id, task.id).is_none()
                && world.matches_rule(&rule, task)
        })
        .collect();
    unplaced.sort_by(|a, b| a.inserted_at.cmp(&b.inserted_at).then(a.id.cmp(&b.id)));

    let position = |id: Uuid| {
        unplaced
            .iter()
            .position(|task| task.id == id)
            .ok_or_else(|| Error::Invalid("a card goes next to a card in the same column".into()))
    };
    let ahead = match place {
        CardPlace::After(id) => position(id)? + 1,
        CardPlace::Before(id) => position(id)?,
        CardPlace::Last => unplaced.len(),
        CardPlace::First => 0,
    };

    let mut last = world
        .placements
        .iter()
        .filter(|p| p.perspective_id == perspective.id && p.section_id.is_none())
        .filter_map(|p| p.rank.clone())
        .max();

    for task in &unplaced[..ahead] {
        let rank = rank::between(last.as_deref(), None)
            .ok_or_else(|| Error::Invalid("card ranks are out of order".into()))?;
        let fields = object(json!({
            "perspective_id": perspective.id.to_string(),
            "task_id": task.id.to_string(),
            "section_id": null,
            "rank": rank,
        }));
        let id = placement_id(perspective.id, task.id);
        run(
            conn,
            now,
            Entity::PerspectivePlacement,
            id,
            Op::Insert,
            fields,
        )?;
        last = Some(rank);
    }

    Ok(last)
}

fn title(title: &str) -> Result<String> {
    let title = title.trim();
    if title.is_empty() {
        Err(Error::Invalid("a title cannot be blank".into()))
    } else {
        Ok(title.to_string())
    }
}

// Defer has one shape: an instant, or indefinite. A change patches both
// fields, so two offline edits merge into one shape (ADR 0006).
/// The fields a patch of a task's or a project's own values changes.
fn item_fields(patch: &TaskPatch) -> Result<Map<String, Value>> {
    let mut fields = Map::new();

    if let Some(new_title) = &patch.title {
        fields.insert("title".into(), title(new_title)?.into());
    }
    if let Some(notes) = &patch.notes {
        fields.insert("notes".into(), notes.clone().into());
    }
    if let Some(new_url) = &patch.url {
        let new_url = new_url.as_deref().map(clean_url).transpose()?.flatten();
        fields.insert("url".into(), new_url.into());
    }
    if let Some(flagged) = patch.flagged {
        fields.insert("flagged".into(), flagged.into());
    }
    if let Some(planned) = patch.planned_at {
        fields.insert("planned_at".into(), planned.map(stamp).into());
    }
    if let Some(due) = patch.due_at {
        fields.insert("due_at".into(), due.map(stamp).into());
    }
    if patch.defer_indefinitely {
        put_defer(&mut fields, None, true);
    } else if let Some(until) = patch.defer_until {
        put_defer(&mut fields, until, false);
    }
    Ok(fields)
}

fn put_defer(fields: &mut Map<String, Value>, until: Option<Timestamp>, indefinite: bool) {
    fields.insert("defer_until".into(), until.map(stamp).into());
    fields.insert("deferred_indefinitely".into(), indefinite.into());
}

fn put_time(fields: &mut Map<String, Value>, name: &str, at: Option<Timestamp>) {
    if let Some(at) = at {
        fields.insert(name.into(), stamp(at).into());
    }
}

fn object(value: Value) -> Map<String, Value> {
    match value {
        Value::Object(map) => map,
        _ => Map::new(),
    }
}

/// A review interval as the server keeps it, or why it is not one.
fn review_interval(text: &str) -> Result<String> {
    review::normalize_text(text).ok_or_else(|| {
        Error::Invalid(
            "a review interval must be whole days, weeks, months, or years, such as P1W or P1M"
                .into(),
        )
    })
}

fn never() -> Error {
    Error::Invalid("a project set to Never has no review".into())
}

fn not_a_root() -> Error {
    Error::Invalid("only a top-level task of a project goes in a section".into())
}

/// A section's name, trimmed: 1 to 200 characters (ADR 0041).
fn section_name(name: &str) -> Result<String> {
    let name = name.trim();
    match name.chars().count() {
        0 => Err(Error::Invalid("a section needs a name".into())),
        1..=200 => Ok(name.to_string()),
        _ => Err(Error::Invalid(
            "a section's name can be at most 200 characters".into(),
        )),
    }
}

fn project_exists(conn: &Connection, id: Uuid) -> Result<()> {
    conn.query_row(
        "SELECT 1 FROM projects WHERE id = ?1 AND discarded_at IS NULL",
        [id.to_string()],
        |_| Ok(()),
    )
    .optional()?
    .ok_or_else(|| Error::NotFound {
        entity: "project",
        id: id.to_string(),
    })
}

// A rank right after `after_id` among the section's project's live
// sections, or before the first for `None`.
fn section_rank_after(conn: &Connection, id: Uuid, after_id: Option<Uuid>) -> Result<String> {
    let id = id.to_string();
    let project_id: String = conn
        .query_row(
            "SELECT project_id FROM sections WHERE id = ?1 AND discarded_at IS NULL",
            [&id],
            |row| row.get(0),
        )
        .optional()?
        .ok_or_else(|| Error::NotFound {
            entity: "section",
            id: id.clone(),
        })?;

    let (before, after) = match after_id {
        None => {
            let first: Option<String> = conn.query_row(
                "SELECT min(rank) FROM sections
                 WHERE project_id = ?1 AND id != ?2 AND discarded_at IS NULL",
                params![project_id, id],
                |row| row.get(0),
            )?;
            (None, first)
        }
        Some(after_id) => {
            let rank: Option<String> = conn
                .query_row(
                    "SELECT rank FROM sections
                     WHERE id = ?1 AND project_id = ?2 AND id != ?3 AND discarded_at IS NULL",
                    params![after_id.to_string(), project_id, id],
                    |row| row.get(0),
                )
                .optional()?
                .ok_or_else(|| {
                    Error::Invalid("a section moves only among its project's sections".into())
                })?;
            let next: Option<String> = conn.query_row(
                "SELECT min(rank) FROM sections
                 WHERE project_id = ?1 AND id != ?2 AND discarded_at IS NULL AND rank > ?3",
                params![project_id, id, rank],
                |row| row.get(0),
            )?;
            (rank, next)
        }
    };

    rank::between(before.as_deref(), after.as_deref())
        .ok_or_else(|| Error::Invalid("section ranks are out of order".into()))
}

fn next_review_on(from: Date, interval: &str) -> Result<Date> {
    review::parse(interval)
        .and_then(|interval| review::next_review_on(from, interval))
        .ok_or_else(|| Error::Invalid(format!("cannot add the review interval {interval}")))
}

// What a project's review fields count from.
struct ProjectReview {
    interval: Option<String>,
    last_reviewed_at: Option<Timestamp>,
    inserted_at: Option<Timestamp>,
}

fn project_review(conn: &Connection, id: Uuid) -> Result<ProjectReview> {
    conn.query_row(
        "SELECT review_interval, last_reviewed_at, inserted_at FROM projects
         WHERE id = ?1 AND discarded_at IS NULL",
        [id.to_string()],
        |row| {
            let at = |i| {
                row.get::<_, Option<String>>(i)
                    .map(|at| at.and_then(|at| at.parse().ok()))
            };
            Ok(ProjectReview {
                interval: row.get(0)?,
                last_reviewed_at: at(1)?,
                inserted_at: at(2)?,
            })
        },
    )
    .optional()?
    .ok_or_else(|| Error::NotFound {
        entity: "project",
        id: id.to_string(),
    })
}

fn preferences(conn: &Connection) -> Result<Option<UserPreferences>> {
    Ok(load(conn, Entity::UserPreferences)?.into_iter().next())
}

// The user's zone, from their preferences or the last pull, or this
// device's before any pull.
fn user_zone(conn: &Connection) -> Result<TimeZone> {
    let name = match preferences(conn)? {
        Some(preferences) => Some(preferences.timezone),
        None => meta(conn, "timezone")?,
    };
    Ok(name
        .and_then(|name| TimeZone::get(&name).ok())
        .unwrap_or_else(TimeZone::system))
}

fn today(conn: &Connection, now: Timestamp) -> Result<Date> {
    Ok(now.to_zoned_datetime(user_zone(conn)?).date())
}

/// A new domain key: UUIDv7, minted before insert (ADR 0011).
fn new_id() -> Uuid {
    Uuid::now_v7()
}

/// Trims a URL; blank clears it (ADR 0022).
fn clean_url(text: &str) -> Result<Option<String>> {
    match text.trim() {
        "" => Ok(None),
        text if url::valid(text) => Ok(Some(text.to_string())),
        _ => Err(Error::Invalid(
            "a URL must be absolute, such as https://marskal.example, and not a script".into(),
        )),
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn clean_url_trims_and_clears() {
        assert_eq!(
            clean_url("  https://a.example ").unwrap().as_deref(),
            Some("https://a.example")
        );
        assert_eq!(clean_url("   ").unwrap(), None);
        assert!(clean_url("javascript:x").is_err());
    }
}
