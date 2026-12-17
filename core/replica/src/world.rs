//! Reads over the local rows, with what the server derives at read time:
//! resolved-above (ADR 0009), effective dates (ADR 0006), and effective
//! tags and availability (ADR 0005). None of it is stored or synced.

use std::collections::{HashMap, HashSet};

use jiff::Timestamp;
use jiff::civil::Date;
use rusqlite::Connection;
use serde::Serialize;
use serde_json::{Map, Value};
use uuid::Uuid;

use crate::entity::Entity;
use crate::error::{Error, Result};
use crate::model::{
    Folder, FolderState, Link, Perspective, PerspectiveSection, Placement, Project, Section,
    Series, Tag, TagState, Task, TaskState,
};
use crate::value::from_sql;
use marskal_rules::path_search;
use marskal_rules::perspective::{self, ParseError, Rule};

/// Which tasks to list.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum TaskFilter {
    /// The open stream: to-do, out of the inbox, not resolved above, newest
    /// first. Deferred and unavailable tasks only with `unavailable`.
    Open { unavailable: bool },
    /// Open tasks in the inbox, in outline order.
    Inbox,
    /// A project's open tasks, in outline order: the backlog's, then each
    /// section's in order (ADR 0041).
    Project(Uuid),
    /// Open tasks in no project and out of the inbox, in outline order.
    NoProject,
    /// Open tasks with the tag or one below it, newest first.
    Tag(Uuid),
    /// Open tasks flagged by themselves or their project, inbox included,
    /// newest first (ADR 0025). Deferred and unavailable tasks only with
    /// `unavailable`.
    Flagged { unavailable: bool },
    /// Every live task, resolved ones too, newest first.
    All,
}

/// A task with what a list shows about it.
#[derive(Clone, Debug, PartialEq, Serialize)]
pub struct TaskView {
    #[serde(flatten)]
    pub task: Task,
    /// The project's title, if the task is in one.
    pub project: Option<String>,
    /// Depth in the outline: 0 for a top-level task.
    pub depth: usize,
    /// Own tags, then the project's (ADR 0005), each as its path.
    pub tags: Vec<TagRef>,
    /// The dates the task goes by, its own or inherited.
    pub effective: EffectiveDates,
    pub deferred: bool,
    pub overdue: bool,
    /// False when tag state makes the task unavailable.
    pub available: bool,
    /// Done or Dropped, by its own state or one above it.
    pub resolved: bool,
    /// Flagged by itself or its project (ADR 0025).
    pub flagged: bool,
}

/// A task on the agenda, and the time it is there for.
#[derive(Clone, Debug, PartialEq, Serialize)]
pub struct AgendaView {
    #[serde(flatten)]
    pub view: TaskView,
    /// Its Due when that is on the agenda, otherwise its Planned.
    pub at: Timestamp,
    /// On the agenda by its Due, not its Planned.
    pub due: bool,
}

/// A project due for review, with what the Review view shows (ADR 0026).
#[derive(Clone, Debug, PartialEq, Serialize)]
pub struct ReviewView {
    #[serde(flatten)]
    pub project: Project,
    /// The folder names from the top down to its folder; empty when it is
    /// in none.
    pub folder_path: Vec<String>,
    /// Its folder, or one above it, is Dropped.
    pub in_dropped_folder: bool,
    /// Deferred until later, or indefinitely.
    pub deferred: bool,
    /// To-Do, not deferred, and with no available task (ADR 0008): none
    /// that is open, not deferred, and available by its tags.
    pub stalled: bool,
}

#[derive(Clone, Debug, PartialEq, Eq, Serialize)]
pub struct TagRef {
    pub id: Uuid,
    pub path: Vec<String>,
    /// From the task's project, not on the task itself.
    pub inherited: bool,
}

#[derive(Clone, Debug, Default, PartialEq, Eq, Serialize)]
pub struct EffectiveDates {
    pub defer_until: Option<String>,
    pub deferred_indefinitely: bool,
    pub planned_at: Option<String>,
    pub due_at: Option<String>,
}

/// A card on a perspective's board (ADR 0044): an open task the rule
/// matches that no other card holds, and where it sits.
#[derive(Clone, Debug, PartialEq, Serialize)]
pub struct Card {
    pub view: TaskView,
    /// Its placement's section, while that is live; `None` is the backlog.
    pub section_id: Option<Uuid>,
    /// Whether it has been moved on this board. A card that has not
    /// sits in the backlog after those that have, oldest first.
    pub placed: bool,
}

/// Every live row, loaded once for a read.
pub struct World {
    pub tasks: Vec<Task>,
    pub projects: Vec<Project>,
    pub sections: Vec<Section>,
    pub perspectives: Vec<Perspective>,
    pub perspective_sections: Vec<PerspectiveSection>,
    pub placements: Vec<Placement>,
    pub folders: Vec<Folder>,
    pub tags: Vec<Tag>,
    pub series: Vec<Series>,
    pub task_tags: Vec<Link>,
    pub project_tags: Vec<Link>,
    now: Timestamp,
    // Merged tags, by the tag each went into (ADR 0005).
    merged: HashMap<Uuid, Uuid>,
    task_index: HashMap<Uuid, usize>,
    project_index: HashMap<Uuid, usize>,
    tag_index: HashMap<Uuid, usize>,
    series_index: HashMap<Uuid, usize>,
    children: HashMap<Uuid, Vec<usize>>,
}

impl World {
    pub(crate) fn load(conn: &Connection, now: Timestamp) -> Result<World> {
        let tasks: Vec<Task> = load(conn, Entity::Task)?;
        let projects: Vec<Project> = load(conn, Entity::Project)?;
        let mut sections: Vec<Section> = load(conn, Entity::Section)?;
        sections.sort_by(|a, b| a.rank.cmp(&b.rank).then(a.id.cmp(&b.id)));
        let perspectives: Vec<Perspective> = load(conn, Entity::Perspective)?;
        let mut perspective_sections: Vec<PerspectiveSection> =
            load(conn, Entity::PerspectiveSection)?;
        perspective_sections.sort_by(|a, b| a.rank.cmp(&b.rank).then(a.id.cmp(&b.id)));
        let placements: Vec<Placement> = load(conn, Entity::PerspectivePlacement)?;
        let folders: Vec<Folder> = load(conn, Entity::ProjectFolder)?;
        let tags: Vec<Tag> = load(conn, Entity::Tag)?;
        let series: Vec<Series> = load(conn, Entity::RecurrenceSeries)?;

        let task_index = index(&tasks, |t| t.id);
        let mut children: HashMap<Uuid, Vec<usize>> = HashMap::new();
        for (i, task) in tasks.iter().enumerate() {
            if let Some(parent) = task.parent_id {
                children.entry(parent).or_default().push(i);
            }
        }

        Ok(World {
            task_tags: links(conn, "task_tags", "task_id")?,
            project_tags: links(conn, "project_tags", "project_id")?,
            merged: merged_tags(conn)?,
            task_index,
            project_index: index(&projects, |p| p.id),
            tag_index: index(&tags, |t| t.id),
            series_index: index(&series, |s| s.id),
            children,
            tasks,
            projects,
            sections,
            perspectives,
            perspective_sections,
            placements,
            folders,
            tags,
            series,
            now,
        })
    }

    pub fn now(&self) -> Timestamp {
        self.now
    }

    pub fn task(&self, id: Uuid) -> Option<&Task> {
        self.task_index.get(&id).map(|&i| &self.tasks[i])
    }

    pub fn project(&self, id: Uuid) -> Option<&Project> {
        self.project_index.get(&id).map(|&i| &self.projects[i])
    }

    /// A project's live sections, in order (ADR 0041).
    pub fn sections(&self, project_id: Uuid) -> Vec<&Section> {
        self.sections
            .iter()
            .filter(|section| section.project_id == project_id)
            .collect()
    }

    pub fn section(&self, id: Uuid) -> Option<&Section> {
        self.sections.iter().find(|section| section.id == id)
    }

    /// The live section a task is filed in. A task left in a removed
    /// section, as a sync race can leave one, is in the backlog.
    pub fn section_of(&self, task: &Task) -> Option<&Section> {
        task.section_id
            .and_then(|id| self.section(id))
            .filter(|section| Some(section.project_id) == task.project_id)
    }

    /// A live perspective (ADR 0044).
    pub fn perspective(&self, id: Uuid) -> Option<&Perspective> {
        self.perspectives
            .iter()
            .find(|perspective| perspective.id == id)
    }

    /// The perspective a tag is drawn with, while both are live.
    pub fn tag_perspective(&self, tag_id: Uuid) -> Option<&Perspective> {
        self.tag(tag_id)
            .and_then(|tag| tag.perspective_id)
            .and_then(|id| self.perspective(id))
    }

    /// A perspective's live sections, in order: its board's columns after
    /// the backlog.
    pub fn perspective_sections(&self, perspective_id: Uuid) -> Vec<&PerspectiveSection> {
        self.perspective_sections
            .iter()
            .filter(|section| section.perspective_id == perspective_id)
            .collect()
    }

    /// A card's live placement on a perspective's board.
    pub fn placement(&self, perspective_id: Uuid, task_id: Uuid) -> Option<&Placement> {
        self.placements
            .iter()
            .find(|p| p.perspective_id == perspective_id && p.task_id == task_id)
    }

    /// Whether a perspective's rule matches a task, by the task's effective
    /// tags. A rule this version cannot read is an error, never a guess.
    pub fn matches(&self, perspective: &Perspective, task: &Task) -> Result<bool> {
        let rule = self.rule(perspective)?;
        Ok(self.matches_rule(&rule, task))
    }

    /// A perspective's board (ADR 0044): its open cards, the placed ones by
    /// rank, then the others oldest first. A card's subtasks are not cards;
    /// a shell shows them inside it.
    pub fn board(&self, perspective_id: Uuid) -> Result<Vec<Card>> {
        let perspective = self
            .perspective(perspective_id)
            .ok_or_else(|| Error::NotFound {
                entity: "perspective",
                id: perspective_id.to_string(),
            })?;
        let rule = self.rule(perspective)?;
        let sections: HashSet<Uuid> = self
            .perspective_sections(perspective_id)
            .iter()
            .map(|section| section.id)
            .collect();

        let open: Vec<&Task> = self
            .tasks
            .iter()
            .filter(|task| !self.resolved(task) && self.matches_rule(&rule, task))
            .collect();
        let ids: HashSet<Uuid> = open.iter().map(|task| task.id).collect();

        let mut cards: Vec<(Option<&Placement>, Card)> = open
            .into_iter()
            .filter(|task| {
                !self
                    .ancestors(task)
                    .iter()
                    .any(|above| ids.contains(&above.id))
            })
            .map(|task| {
                let placement = self.placement(perspective_id, task.id);
                let card = Card {
                    view: self.view(task),
                    section_id: placement
                        .and_then(|p| p.section_id)
                        .filter(|id| sections.contains(id)),
                    placed: placement.is_some(),
                };
                (placement, card)
            })
            .collect();

        cards.sort_by(|(a, x), (b, y)| match (a, b) {
            (Some(a), Some(b)) => a.rank.cmp(&b.rank).then(a.task_id.cmp(&b.task_id)),
            (Some(_), None) => std::cmp::Ordering::Less,
            (None, Some(_)) => std::cmp::Ordering::Greater,
            (None, None) => x
                .view
                .task
                .inserted_at
                .cmp(&y.view.task.inserted_at)
                .then(x.view.task.id.cmp(&y.view.task.id)),
        });

        Ok(cards.into_iter().map(|(_, card)| card).collect())
    }

    pub(crate) fn rule(&self, perspective: &Perspective) -> Result<Rule> {
        perspective::parse(&perspective.rule).map_err(|error| match error {
            ParseError::UnknownOperator => {
                Error::Invalid("update the app to see this perspective".into())
            }
            _ => Error::Invalid(format!("this perspective's rule is {}", error.as_str())),
        })
    }

    pub(crate) fn matches_rule(&self, rule: &Rule, task: &Task) -> bool {
        let values = perspective::Values {
            tag_ids: self.effective_tags(task).iter().map(|tag| tag.id).collect(),
        };
        perspective::matches(rule, &values, self)
    }

    /// A live recurrence series.
    pub fn series(&self, id: Uuid) -> Option<&Series> {
        self.series_index.get(&id).map(|&i| &self.series[i])
    }

    pub fn tag(&self, id: Uuid) -> Option<&Tag> {
        self.tag_index.get(&id).map(|&i| &self.tags[i])
    }

    /// A live task by id, or a unique start or end of it (see `ids::short`).
    pub fn find_task(&self, key: &str) -> Result<&Task> {
        find(&self.tasks, key, "task", |t| t.id, |_| None)
    }

    /// A live project by id, a unique start or end of it, or its exact title (ignoring case).
    pub fn find_project(&self, key: &str) -> Result<&Project> {
        find(
            &self.projects,
            key,
            "project",
            |p| p.id,
            |p| Some(p.title.as_str()),
        )
    }

    /// A live tag by id, id prefix, or its path (`Home/Errands`, or a name
    /// unique among tags), ignoring case.
    pub fn find_tag(&self, key: &str) -> Result<&Tag> {
        if let Ok(tag) = find(&self.tags, key, "tag", |t| t.id, |_| None) {
            return Ok(tag);
        }

        let wanted: Vec<String> = key
            .split(['/', '›', '>', ':', '\\'])
            .map(|segment| segment.trim().to_lowercase())
            .filter(|segment| !segment.is_empty())
            .collect();

        let matches: Vec<&Tag> = self
            .tags
            .iter()
            .filter(|tag| {
                let path: Vec<String> = self
                    .tag_path(tag.id)
                    .iter()
                    .map(|s| s.to_lowercase())
                    .collect();
                path == wanted || (wanted.len() == 1 && path.last() == wanted.last())
            })
            .collect();

        one(matches, "tag", key)
    }

    /// A live folder by id, id prefix, or its exact name (ignoring case).
    pub fn find_folder(&self, key: &str) -> Result<&Folder> {
        find(
            &self.folders,
            key,
            "folder",
            |f| f.id,
            |f| Some(f.name.as_str()),
        )
    }

    /// The names from the root to this tag.
    pub fn tag_path(&self, id: Uuid) -> Vec<String> {
        let mut path = Vec::new();
        let mut next = self.tag(id);
        let mut seen = HashSet::new();

        while let Some(tag) = next {
            if !seen.insert(tag.id) {
                break;
            }
            path.push(tag.name.clone());
            next = tag.parent_id.and_then(|parent| self.tag(parent));
        }

        path.reverse();
        path
    }

    /// Tags matching a typed query, best first, at most `limit`: an exact
    /// name, then fewer skipped ancestors, then shallower, then tree order
    /// (ADR 0005, `marskal_rules::path_search`). Dropped tags, and tags under
    /// them, are not offered.
    pub fn search_tags(&self, query: &str, limit: usize) -> Vec<&Tag> {
        let pieces = path_search::pieces(query);
        let whole = path_search::whole(query);
        if pieces.is_empty() {
            return Vec::new();
        }

        let mut ranked: Vec<_> = self
            .tags_in_order()
            .into_iter()
            .enumerate()
            .filter(|(_, tag)| self.tag_state(tag.id) != Some(TagState::Dropped))
            .filter_map(|(position, tag)| {
                let path = self.tag_path(tag.id);
                let skipped = path_search::matches(&path, &pieces)?;
                let exact = !path_search::is_exact(&tag.name, &whole);
                Some(((exact, skipped, path.len(), position), tag))
            })
            .collect();

        ranked.sort_by_key(|(key, _)| *key);
        ranked.into_iter().take(limit).map(|(_, tag)| tag).collect()
    }

    // Every tag reachable from the top, each before its children, siblings
    // by rank. A tag whose parent is gone is left out, as on the server.
    fn tags_in_order(&self) -> Vec<&Tag> {
        let mut children: HashMap<Option<Uuid>, Vec<&Tag>> = HashMap::new();
        for tag in &self.tags {
            if tag.parent_id.is_none_or(|p| self.tag(p).is_some()) {
                children.entry(tag.parent_id).or_default().push(tag);
            }
        }
        for siblings in children.values_mut() {
            // Postgres puts a missing rank last.
            siblings.sort_by(|a, b| {
                (a.rank.is_none(), &a.rank, a.id).cmp(&(b.rank.is_none(), &b.rank, b.id))
            });
        }

        let mut order = Vec::new();
        let mut stack: Vec<&Tag> = children
            .get(&None)
            .into_iter()
            .flatten()
            .rev()
            .copied()
            .collect();
        let mut seen = HashSet::new();
        while let Some(tag) = stack.pop() {
            if !seen.insert(tag.id) {
                continue;
            }
            order.push(tag);
            stack.extend(children.get(&Some(tag.id)).into_iter().flatten().rev());
        }
        order
    }

    /// The tasks a filter selects, as views.
    pub fn tasks(&self, filter: TaskFilter) -> Vec<TaskView> {
        match filter {
            TaskFilter::Open { unavailable } => self.newest_first(|view| {
                !view.task.inbox
                    && !view.resolved
                    && (unavailable || (view.available && !view.deferred))
            }),
            TaskFilter::Inbox => self.outline(|task| task.inbox && task.parent_id.is_none()),
            TaskFilter::Project(id) => self.project_outline(id),
            TaskFilter::NoProject => self.outline(|task| {
                task.project_id.is_none() && !task.inbox && task.parent_id.is_none()
            }),
            TaskFilter::Tag(id) => {
                let subtree = self.tag_subtree(id);
                self.newest_first(|view| {
                    !view.resolved && view.tags.iter().any(|tag| subtree.contains(&tag.id))
                })
            }
            TaskFilter::Flagged { unavailable } => self.newest_first(|view| {
                view.flagged
                    && !view.resolved
                    && (unavailable || (view.available && !view.deferred))
            }),
            TaskFilter::All => self.newest_first(|_| true),
        }
    }

    /// The agenda for the day that ends at `until` (ADR 0006): open tasks
    /// due or planned before then, earlier days' included, so a missed day
    /// is not lost. A task both due and planned is on it by its Due. By
    /// that time, earliest first. Deferred and unavailable tasks are left
    /// out, as on the web.
    pub fn agenda(&self, until: Timestamp) -> Vec<AgendaView> {
        let before = |at: &Option<String>| at.as_deref().and_then(parse).filter(|at| *at < until);

        let mut entries: Vec<AgendaView> = self
            .tasks
            .iter()
            .map(|task| self.view(task))
            .filter(|view| !view.resolved && view.available && !view.deferred)
            .filter_map(|view| {
                let (at, due) = match before(&view.effective.due_at) {
                    Some(at) => (at, true),
                    None => (before(&view.effective.planned_at)?, false),
                };
                Some(AgendaView { view, at, due })
            })
            .collect();

        entries.sort_by(|a, b| {
            a.at.cmp(&b.at)
                .then(a.view.task.inserted_at.cmp(&b.view.task.inserted_at))
                .then(a.view.task.id.cmp(&b.view.task.id))
        });
        entries
    }

    /// The projects due for review on `today`, a day on the user's clock
    /// (ADR 0026): To-Do, with a next review day on or before it. Deferred
    /// projects and those in a Dropped folder are listed too. By next
    /// review day, then in sidebar order.
    pub fn due_for_review(&self, today: Date) -> Vec<ReviewView> {
        let due: Vec<&Project> = self
            .projects
            .iter()
            .filter(|project| is_due_for_review(project, today))
            .collect();
        if due.is_empty() {
            return Vec::new();
        }

        let folders: HashMap<Uuid, &Folder> = self.folders.iter().map(|f| (f.id, f)).collect();
        let order = self.sidebar_order();

        // Projects with a task that is open, not deferred, and available.
        let ids: HashSet<Uuid> = due.iter().map(|p| p.id).collect();
        let active: HashSet<Uuid> = self
            .tasks
            .iter()
            .filter(|task| !task.inbox && task.project_id.is_some_and(|id| ids.contains(&id)))
            .filter(|task| {
                let view = self.view(task);
                !view.resolved && view.available && !view.deferred
            })
            .filter_map(|task| task.project_id)
            .collect();

        let mut views: Vec<ReviewView> = due
            .into_iter()
            .map(|project| {
                let (folder_path, in_dropped_folder) = folder_path(&folders, project);
                let deferred = project.deferred_indefinitely
                    || project
                        .defer_until
                        .as_deref()
                        .and_then(parse)
                        .is_some_and(|until| until > self.now);
                ReviewView {
                    stalled: !deferred && !active.contains(&project.id),
                    project: project.clone(),
                    folder_path,
                    in_dropped_folder,
                    deferred,
                }
            })
            .collect();

        views.sort_by_key(|view| {
            (
                view.project.next_review_on.clone(),
                order.get(&view.project.id).copied().unwrap_or(usize::MAX),
                view.project.id,
            )
        });
        views
    }

    /// How many projects are due for review on `today`, for the sidebar.
    pub fn due_for_review_count(&self, today: Date) -> usize {
        self.projects
            .iter()
            .filter(|project| is_due_for_review(project, today))
            .count()
    }

    // Each project's place in the sidebar outline (ADR 0009): a folder's
    // subfolders and projects are one list by rank, each folder followed by
    // what is in it. A project under a folder that is gone has none.
    fn sidebar_order(&self) -> HashMap<Uuid, usize> {
        #[derive(Clone, Copy)]
        enum Item {
            Folder(Uuid),
            Project(Uuid),
        }

        // Siblings by parent folder: rank, id, and what each is.
        type Siblings<'a> = Vec<(&'a Option<String>, Uuid, Item)>;
        let mut children: HashMap<Option<Uuid>, Siblings> = HashMap::new();
        for folder in &self.folders {
            children.entry(folder.parent_id).or_default().push((
                &folder.rank,
                folder.id,
                Item::Folder(folder.id),
            ));
        }
        for project in &self.projects {
            children
                .entry(project.project_folder_id)
                .or_default()
                .push((&project.rank, project.id, Item::Project(project.id)));
        }
        for siblings in children.values_mut() {
            // Postgres puts a missing rank last.
            siblings.sort_by(|a, b| (a.0.is_none(), a.0, a.1).cmp(&(b.0.is_none(), b.0, b.1)));
        }

        let mut order = HashMap::new();
        let mut stack: Vec<Item> = children
            .get(&None)
            .into_iter()
            .flatten()
            .rev()
            .map(|(_, _, item)| *item)
            .collect();
        let mut seen = HashSet::new();
        while let Some(item) = stack.pop() {
            match item {
                Item::Project(id) => {
                    let next = order.len();
                    order.entry(id).or_insert(next);
                }
                Item::Folder(id) => {
                    if seen.insert(id) {
                        stack.extend(
                            children
                                .get(&Some(id))
                                .into_iter()
                                .flatten()
                                .rev()
                                .map(|(_, _, item)| *item),
                        );
                    }
                }
            }
        }
        order
    }

    /// One task as a view.
    pub fn view(&self, task: &Task) -> TaskView {
        let tags = self.effective_tags(task);
        let effective = self.effective_dates(task);
        let deferred = effective.deferred_indefinitely
            || effective
                .defer_until
                .as_deref()
                .and_then(parse)
                .is_some_and(|until| until > self.now);
        let overdue = task.state == TaskState::ToDo
            && effective
                .due_at
                .as_deref()
                .and_then(parse)
                .is_some_and(|due| due <= self.now);

        TaskView {
            project: task
                .project_id
                .and_then(|id| self.project(id))
                .map(|p| p.title.clone()),
            depth: self.depth(task),
            available: self.available(&tags),
            resolved: self.resolved(task),
            flagged: task.flagged
                || task
                    .project_id
                    .and_then(|id| self.project(id))
                    .is_some_and(|p| p.flagged),
            tags,
            effective,
            deferred,
            overdue,
            task: task.clone(),
        }
    }

    fn newest_first(&self, keep: impl Fn(&TaskView) -> bool) -> Vec<TaskView> {
        let mut views: Vec<TaskView> = self
            .tasks
            .iter()
            .map(|task| self.view(task))
            .filter(|view| keep(view))
            .collect();

        views.sort_by(|a, b| {
            b.task
                .inserted_at
                .cmp(&a.task.inserted_at)
                .then(b.task.id.cmp(&a.task.id))
        });
        views
    }

    // Open tasks under the roots `root` picks, depth first by rank.
    fn outline(&self, root: impl Fn(&Task) -> bool) -> Vec<TaskView> {
        let mut roots: Vec<&Task> = self.tasks.iter().filter(|task| root(task)).collect();
        sort_by_rank(&mut roots);

        let mut views = Vec::new();
        let mut seen = HashSet::new();
        for task in roots {
            self.walk(task, &mut views, &mut seen);
        }
        views
    }

    // A project's roots go backlog first, then section by section; each
    // section is a sibling group of its own (ADR 0041).
    fn project_outline(&self, id: Uuid) -> Vec<TaskView> {
        let position: HashMap<Uuid, usize> = self
            .sections(id)
            .iter()
            .enumerate()
            .map(|(i, section)| (section.id, i + 1))
            .collect();
        let column = |task: &Task| {
            self.section_of(task)
                .and_then(|section| position.get(&section.id).copied())
                .unwrap_or(0)
        };

        let mut roots: Vec<&Task> = self
            .tasks
            .iter()
            .filter(|task| task.project_id == Some(id) && !task.inbox && task.parent_id.is_none())
            .collect();
        roots.sort_by(|a, b| {
            column(a)
                .cmp(&column(b))
                .then(a.rank.cmp(&b.rank))
                .then(a.id.cmp(&b.id))
        });

        let mut views = Vec::new();
        let mut seen = HashSet::new();
        for task in roots {
            self.walk(task, &mut views, &mut seen);
        }
        views
    }

    fn walk(&self, task: &Task, views: &mut Vec<TaskView>, seen: &mut HashSet<Uuid>) {
        if !seen.insert(task.id) || task.state.is_resolved() || self.resolved(task) {
            return;
        }

        views.push(self.view(task));

        let mut children: Vec<&Task> = self
            .children
            .get(&task.id)
            .map(|indices| indices.iter().map(|&i| &self.tasks[i]).collect())
            .unwrap_or_default();
        sort_by_rank(&mut children);

        for child in children {
            self.walk(child, views, seen);
        }
    }

    // The chain of parents, nearest first, stopping at a cycle.
    fn ancestors(&self, task: &Task) -> Vec<&Task> {
        let mut chain = Vec::new();
        let mut seen = HashSet::from([task.id]);
        let mut next = task.parent_id.and_then(|id| self.task(id));

        while let Some(parent) = next {
            if !seen.insert(parent.id) {
                break;
            }
            chain.push(parent);
            next = parent.parent_id.and_then(|id| self.task(id));
        }

        chain
    }

    fn depth(&self, task: &Task) -> usize {
        self.ancestors(task).len()
    }

    /// Done or Dropped by its own state, a task above it, or its project.
    pub fn resolved(&self, task: &Task) -> bool {
        task.state.is_resolved()
            || self.ancestors(task).iter().any(|t| t.state.is_resolved())
            || task
                .project_id
                .and_then(|id| self.project(id))
                .is_some_and(|p| p.state.is_resolved())
    }

    // Planned and Due come from the nearest task above that has one, then
    // the project. Defer is the strongest of all of them (ADR 0006).
    fn effective_dates(&self, task: &Task) -> EffectiveDates {
        let mut chain: Vec<&Task> = self.ancestors(task);
        chain.reverse();
        chain.push(task);

        let mut dates = task
            .project_id
            .and_then(|id| self.project(id))
            .map(|p| EffectiveDates {
                defer_until: p.defer_until.clone(),
                deferred_indefinitely: p.deferred_indefinitely,
                planned_at: p.planned_at.clone(),
                due_at: p.due_at.clone(),
            })
            .unwrap_or_default();

        for t in chain {
            dates.defer_until = later(dates.defer_until, t.defer_until.clone());
            dates.deferred_indefinitely |= t.deferred_indefinitely;
            dates.planned_at = t.planned_at.clone().or(dates.planned_at);
            dates.due_at = t.due_at.clone().or(dates.due_at);
        }

        dates
    }

    // Own tags, then the project's not already there, in tag order.
    fn effective_tags(&self, task: &Task) -> Vec<TagRef> {
        let own = self
            .task_tags
            .iter()
            .filter(|l| l.owner_id == task.id)
            .map(|l| (l, false));
        let inherited = self
            .project_tags
            .iter()
            .filter(|l| Some(l.owner_id) == task.project_id)
            .map(|l| (l, true));

        let mut seen = HashSet::new();
        own.chain(inherited)
            .filter(|(link, _)| self.tag(link.tag_id).is_some() && seen.insert(link.tag_id))
            .map(|(link, inherited)| TagRef {
                id: link.tag_id,
                path: self.tag_path(link.tag_id),
                inherited,
            })
            .collect()
    }

    // A tag's state, with Dropped covering its subtree (ADR 0005).
    fn tag_state(&self, id: Uuid) -> Option<TagState> {
        let tag = self.tag(id)?;
        let mut above = tag.parent_id.and_then(|p| self.tag(p));
        let mut seen = HashSet::from([id]);

        while let Some(parent) = above {
            if parent.state == TagState::Dropped {
                return Some(TagState::Dropped);
            }
            if !seen.insert(parent.id) {
                break;
            }
            above = parent.parent_id.and_then(|p| self.tag(p));
        }

        Some(tag.state)
    }

    // None on hold, and not all dropped.
    fn available(&self, tags: &[TagRef]) -> bool {
        let states: Vec<TagState> = tags.iter().filter_map(|t| self.tag_state(t.id)).collect();
        !states.contains(&TagState::OnHold)
            && (states.is_empty() || states.iter().any(|s| *s != TagState::Dropped))
    }

    fn tag_subtree(&self, id: Uuid) -> HashSet<Uuid> {
        let mut ids = HashSet::from([id]);
        loop {
            let before = ids.len();
            for tag in &self.tags {
                if tag.parent_id.is_some_and(|p| ids.contains(&p)) {
                    ids.insert(tag.id);
                }
            }
            if ids.len() == before {
                return ids;
            }
        }
    }
}

fn is_due_for_review(project: &Project, today: Date) -> bool {
    project.state == TaskState::ToDo
        && project
            .next_review_on
            .as_deref()
            .and_then(|day| day.parse::<Date>().ok())
            .is_some_and(|day| day <= today)
}

// The names from the top folder down to the project's, and whether any of
// them is Dropped.
fn folder_path(folders: &HashMap<Uuid, &Folder>, project: &Project) -> (Vec<String>, bool) {
    let mut path = Vec::new();
    let mut dropped = false;
    let mut seen = HashSet::new();
    let mut next = project.project_folder_id.and_then(|id| folders.get(&id));

    while let Some(folder) = next {
        if !seen.insert(folder.id) {
            break;
        }
        path.push(folder.name.clone());
        dropped |= folder.state == FolderState::Dropped;
        next = folder.parent_id.and_then(|id| folders.get(&id));
    }

    path.reverse();
    (path, dropped)
}

fn sort_by_rank(tasks: &mut [&Task]) {
    tasks.sort_by(|a, b| a.rank.cmp(&b.rank).then(a.id.cmp(&b.id)));
}

fn later(a: Option<String>, b: Option<String>) -> Option<String> {
    match (a, b) {
        (Some(a), Some(b)) => Some(if parse(&b) > parse(&a) { b } else { a }),
        (a, b) => a.or(b),
    }
}

pub(crate) fn parse(at: &str) -> Option<Timestamp> {
    at.parse().ok()
}

fn index<T>(rows: &[T], id: impl Fn(&T) -> Uuid) -> HashMap<Uuid, usize> {
    rows.iter()
        .enumerate()
        .map(|(i, row)| (id(row), i))
        .collect()
}

fn find<'a, T>(
    rows: &'a [T],
    key: &str,
    entity: &'static str,
    id: impl Fn(&T) -> Uuid,
    name: impl Fn(&T) -> Option<&str>,
) -> Result<&'a T> {
    let key = key.trim();
    let lower = key.to_lowercase();

    if let Ok(uuid) = Uuid::parse_str(key) {
        return rows
            .iter()
            .find(|row| id(row) == uuid)
            .ok_or_else(|| not_found(entity, key));
    }

    // A UUIDv7 starts with its timestamp, so rows made in the same minute
    // share a prefix. The short id people see is the random end
    // (`ids::short`); either end matches.
    let hex: String = lower.chars().filter(|c| *c != '-').collect();
    let by_id: Vec<&T> = if hex.len() >= 4 && hex.chars().all(|c| c.is_ascii_hexdigit()) {
        rows.iter()
            .filter(|row| {
                let simple = id(row).simple().to_string();
                simple.ends_with(&hex) || simple.starts_with(&hex)
            })
            .collect()
    } else {
        Vec::new()
    };

    if !by_id.is_empty() {
        return one(by_id, entity, key);
    }

    let by_name: Vec<&T> = rows
        .iter()
        .filter(|row| name(row).is_some_and(|n| n.to_lowercase() == lower))
        .collect();

    one(by_name, entity, key)
}

fn one<'a, T>(matches: Vec<&'a T>, entity: &'static str, key: &str) -> Result<&'a T> {
    match matches.as_slice() {
        [only] => Ok(only),
        [] => Err(not_found(entity, key)),
        _ => Err(Error::Ambiguous {
            entity,
            id: key.to_string(),
        }),
    }
}

fn not_found(entity: &'static str, key: &str) -> Error {
    Error::NotFound {
        entity,
        id: key.to_string(),
    }
}

pub(crate) fn load<T: serde::de::DeserializeOwned>(
    conn: &Connection,
    entity: Entity,
) -> Result<Vec<T>> {
    let columns = entity.columns();
    let names: Vec<&str> = columns.iter().map(|c| c.name).collect();
    let live = if entity.column("discarded_at").is_some() {
        " WHERE discarded_at IS NULL"
    } else {
        ""
    };
    let sql = format!("SELECT {} FROM {}{live}", names.join(", "), entity.table());

    let mut statement = conn.prepare(&sql)?;
    let mut rows = statement.query([])?;
    let mut out = Vec::new();

    while let Some(row) = rows.next()? {
        let mut map = Map::new();
        for (i, column) in columns.iter().enumerate() {
            map.insert(column.name.to_string(), from_sql(*column, row.get_ref(i)?));
        }
        out.push(serde_json::from_value(Value::Object(map))?);
    }

    Ok(out)
}

// Each merged tag, by the tag it went into.
fn merged_tags(conn: &Connection) -> Result<HashMap<Uuid, Uuid>> {
    let mut statement =
        conn.prepare("SELECT id, merged_into_id FROM tags WHERE merged_into_id IS NOT NULL")?;
    let rows = statement.query_map([], |row| {
        Ok((row.get::<_, String>(0)?, row.get::<_, String>(1)?))
    })?;

    let mut out = HashMap::new();
    for row in rows {
        let (id, into) = row?;
        if let (Ok(id), Ok(into)) = (Uuid::parse_str(&id), Uuid::parse_str(&into)) {
            out.insert(id, into);
        }
    }
    Ok(out)
}

fn links(conn: &Connection, table: &str, owner: &str) -> Result<Vec<Link>> {
    let sql = format!("SELECT id, {owner}, tag_id FROM {table} WHERE discarded_at IS NULL");
    let mut statement = conn.prepare(&sql)?;
    let rows = statement.query_map([], |row| {
        Ok((
            row.get::<_, String>(0)?,
            row.get::<_, String>(1)?,
            row.get::<_, String>(2)?,
        ))
    })?;

    let mut out = Vec::new();
    for row in rows {
        let (id, owner_id, tag_id) = row?;
        if let (Ok(id), Ok(owner_id), Ok(tag_id)) = (
            Uuid::parse_str(&id),
            Uuid::parse_str(&owner_id),
            Uuid::parse_str(&tag_id),
        ) {
            out.push(Link {
                id,
                owner_id,
                tag_id,
            });
        }
    }
    Ok(out)
}

// Tags as a perspective's rule reads them: live ones, and merged ones by
// the live tag they went into.
impl perspective::Tags for World {
    fn resolve(&self, id: Uuid) -> Option<Uuid> {
        let mut at = id;
        let mut seen = HashSet::new();
        while self.tag(at).is_none() {
            if !seen.insert(at) {
                return None;
            }
            at = *self.merged.get(&at)?;
        }
        Some(at)
    }

    fn within(&self, id: Uuid, ancestor: Uuid) -> bool {
        let mut at = Some(id);
        let mut seen = HashSet::new();
        while let Some(tag) = at {
            if tag == ancestor {
                return true;
            }
            if !seen.insert(tag) {
                return false;
            }
            at = self.tag(tag).and_then(|t| t.parent_id);
        }
        false
    }
}
