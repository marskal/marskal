//! Sections and project layout (ADR 0041).

use std::collections::BTreeMap;

use marskal_replica::{
    Entity, Layout, Location, NewProject, NewTask, Op, PullResponse, PullUser, Store, TaskFilter,
    TaskState,
};
use serde_json::{Map, Value, json};
use uuid::Uuid;

struct Fixture {
    store: Store,
    project: Uuid,
}

impl Fixture {
    fn new() -> Fixture {
        let mut store = Store::open_in_memory().unwrap();
        let project = store
            .add_project(NewProject {
                title: "Website".into(),
                ..NewProject::default()
            })
            .unwrap();
        Fixture { store, project }
    }

    fn add(&mut self, title: &str, section_id: Option<Uuid>) -> Uuid {
        self.store
            .add_task(NewTask {
                title: title.into(),
                location: Some(Location::Project(self.project)),
                section_id,
                ..NewTask::default()
            })
            .unwrap()
    }

    fn titles(&self) -> Vec<String> {
        self.store
            .world()
            .unwrap()
            .tasks(TaskFilter::Project(self.project))
            .into_iter()
            .map(|view| view.task.title)
            .collect()
    }

    fn section_of(&self, task: Uuid) -> Option<Uuid> {
        self.store.world().unwrap().task(task).unwrap().section_id
    }

    fn last_fields(&self) -> Vec<String> {
        let command = self.store.pending(1000).unwrap().pop().unwrap();
        command.fields.keys().cloned().collect()
    }
}

fn pull(rows: Vec<(&str, Value)>) -> PullResponse {
    let mut by_type: BTreeMap<String, Vec<Map<String, Value>>> = BTreeMap::new();
    for (entity, row) in rows {
        by_type
            .entry(entity.to_string())
            .or_default()
            .push(row.as_object().unwrap().clone());
    }
    PullResponse {
        cursor: 1,
        snapshot: false,
        more: false,
        user: PullUser {
            id: "u1".into(),
            timezone: "Europe/Copenhagen".into(),
        },
        rows: by_type,
        gone: vec![],
    }
}

#[test]
fn a_project_lists_its_backlog_then_each_section() {
    let mut f = Fixture::new();
    let design = f.store.add_section(f.project, "Design").unwrap();
    let build = f.store.add_section(f.project, "  Build ").unwrap();

    f.add("Pick a host", None);
    f.add("Write the pages", Some(build));
    f.add("Sketch", Some(design));
    f.add("Buy a domain", None);
    f.add("Choose colours", Some(design));

    assert_eq!(
        f.titles(),
        [
            "Pick a host",
            "Buy a domain",
            "Sketch",
            "Choose colours",
            "Write the pages"
        ]
    );

    let world = f.store.world().unwrap();
    let names: Vec<&str> = world
        .sections(f.project)
        .iter()
        .map(|s| s.name.as_str())
        .collect();
    assert_eq!(names, ["Design", "Build"]);

    // Build goes first; one patch of its rank.
    f.store.move_section(build, None).unwrap();
    assert_eq!(f.last_fields(), ["rank"]);
    assert_eq!(
        f.titles(),
        [
            "Pick a host",
            "Buy a domain",
            "Write the pages",
            "Sketch",
            "Choose colours"
        ]
    );

    // And back after Design.
    f.store.move_section(build, Some(design)).unwrap();
    let world = f.store.world().unwrap();
    let order: Vec<Uuid> = world.sections(f.project).iter().map(|s| s.id).collect();
    assert_eq!(order, [design, build]);

    // A section moves only among its own project's sections.
    assert!(f.store.move_section(build, Some(Uuid::now_v7())).is_err());
}

#[test]
fn a_new_task_in_a_section_is_last_there_and_sent_with_it() {
    let mut f = Fixture::new();
    let design = f.store.add_section(f.project, "Design").unwrap();
    let sketch = f.add("Sketch", Some(design));

    let command = f.store.pending(1000).unwrap().pop().unwrap();
    assert_eq!(command.entity, Entity::Task);
    assert_eq!(command.op, Op::Insert);
    assert_eq!(command.fields["section_id"], json!(design.to_string()));
    assert_eq!(f.section_of(sketch), Some(design));

    // Only a top-level task of a project goes in a section.
    let inbox = f.store.add_task(NewTask {
        title: "Loose".into(),
        section_id: Some(design),
        ..NewTask::default()
    });
    assert!(inbox.is_err());
    let subtask = f.store.add_task(NewTask {
        title: "Wireframes".into(),
        parent_id: Some(sketch),
        section_id: Some(design),
        ..NewTask::default()
    });
    assert!(subtask.is_err());

    // Nor in another project's section.
    let other = f
        .store
        .add_project(NewProject {
            title: "Garden".into(),
            ..NewProject::default()
        })
        .unwrap();
    let elsewhere = f.store.add_task(NewTask {
        title: "Dig".into(),
        location: Some(Location::Project(other)),
        section_id: Some(design),
        ..NewTask::default()
    });
    assert!(elsewhere.is_err());
}

#[test]
fn filing_a_task_is_one_patch_of_its_section_and_rank() {
    let mut f = Fixture::new();
    let design = f.store.add_section(f.project, "Design").unwrap();
    f.add("Sketch", Some(design));
    let host = f.add("Pick a host", None);

    f.store.file_task(host, Some(design)).unwrap();
    assert_eq!(f.last_fields(), ["rank", "section_id"]);
    assert_eq!(f.section_of(host), Some(design));
    assert_eq!(f.titles(), ["Sketch", "Pick a host"]);

    // Back to the backlog.
    f.store.file_task(host, None).unwrap();
    assert_eq!(f.section_of(host), None);
    assert_eq!(f.titles(), ["Pick a host", "Sketch"]);

    // A subtask is not filed.
    let sub = f
        .store
        .add_task(NewTask {
            title: "Compare prices".into(),
            parent_id: Some(host),
            ..NewTask::default()
        })
        .unwrap();
    assert!(f.store.file_task(sub, Some(design)).is_err());
}

#[test]
fn indent_and_moves_clear_the_section_and_outdent_takes_the_parents() {
    let mut f = Fixture::new();
    let design = f.store.add_section(f.project, "Design").unwrap();
    let sketch = f.add("Sketch", Some(design));
    let colours = f.add("Choose colours", Some(design));

    // Indent goes under the task above in the same section.
    f.store.indent_task(colours).unwrap();
    let world = f.store.world().unwrap();
    assert_eq!(world.task(colours).unwrap().parent_id, Some(sketch));
    assert_eq!(world.task(colours).unwrap().section_id, None);

    // Outdent comes back after the parent, in its section, and says so.
    f.store.outdent_task(colours).unwrap();
    assert_eq!(f.section_of(colours), Some(design));
    assert_eq!(f.last_fields(), ["parent_id", "rank", "section_id"]);
    assert_eq!(f.titles(), ["Sketch", "Choose colours"]);

    // A move to another location leaves the section.
    f.store.move_task(colours, Location::NoProject).unwrap();
    assert_eq!(f.section_of(colours), None);

    // As does a move to another project.
    let other = f
        .store
        .add_project(NewProject {
            title: "Garden".into(),
            ..NewProject::default()
        })
        .unwrap();
    f.store.move_task(sketch, Location::Project(other)).unwrap();
    assert_eq!(f.section_of(sketch), None);
}

#[test]
fn the_first_task_of_a_section_has_nothing_above_it_to_go_under() {
    let mut f = Fixture::new();
    let design = f.store.add_section(f.project, "Design").unwrap();
    f.add("Pick a host", None);
    let sketch = f.add("Sketch", Some(design));

    // The backlog's last task is in another sibling group.
    assert!(f.store.indent_task(sketch).is_err());
}

#[test]
fn removing_a_section_sends_its_to_do_tasks_to_the_end_of_the_backlog() {
    let mut f = Fixture::new();
    let design = f.store.add_section(f.project, "Design").unwrap();
    f.add("Pick a host", None);
    let sketch = f.add("Sketch", Some(design));
    let approved = f.add("Get approval", Some(design));
    let colours = f.add("Choose colours", Some(design));
    f.store.set_task_state(approved, TaskState::Done).unwrap();

    f.store.delete_section(design).unwrap();
    let command = f.store.pending(1000).unwrap().pop().unwrap();
    assert_eq!(command.entity, Entity::Section);
    assert_eq!(command.fields.keys().collect::<Vec<_>>(), ["discarded_at"]);

    let world = f.store.world().unwrap();
    assert!(world.sections(f.project).is_empty());
    for task in [sketch, approved, colours] {
        assert_eq!(world.task(task).unwrap().section_id, None);
    }
    assert_eq!(f.titles(), ["Pick a host", "Sketch", "Choose colours"]);
}

#[test]
fn a_section_needs_a_name_and_a_project() {
    let mut f = Fixture::new();
    assert!(f.store.add_section(f.project, "   ").is_err());
    assert!(f.store.add_section(f.project, &"x".repeat(201)).is_err());
    assert!(f.store.add_section(Uuid::now_v7(), "Design").is_err());

    let design = f.store.add_section(f.project, "Design").unwrap();
    f.store.rename_section(design, "Plan").unwrap();
    assert!(f.store.rename_section(design, "").is_err());
    assert_eq!(
        f.store.world().unwrap().section(design).unwrap().name,
        "Plan"
    );

    // Two sections may share a name.
    f.store.add_section(f.project, "Plan").unwrap();
    assert_eq!(f.store.world().unwrap().sections(f.project).len(), 2);
}

#[test]
fn a_project_holds_at_most_fifty_sections() {
    let mut f = Fixture::new();
    for n in 0..50 {
        f.store.add_section(f.project, &format!("S{n}")).unwrap();
    }
    assert!(f.store.add_section(f.project, "One more").is_err());
}

#[test]
fn the_layout_is_a_project_field() {
    let mut f = Fixture::new();
    assert_eq!(
        f.store.world().unwrap().project(f.project).unwrap().layout,
        Layout::List
    );

    f.store
        .set_project_layout(f.project, Layout::Board)
        .unwrap();
    assert_eq!(f.last_fields(), ["layout"]);
    assert_eq!(
        f.store.world().unwrap().project(f.project).unwrap().layout,
        Layout::Board
    );
}

#[test]
fn pulled_sections_layout_and_filing_read_back() {
    let mut store = Store::open_in_memory().unwrap();
    let project = Uuid::now_v7();
    let doing = Uuid::now_v7();
    let gone = Uuid::now_v7();
    let card = Uuid::now_v7();
    let stray = Uuid::now_v7();

    let section = |id: Uuid, name: &str, rank: &str, discarded_at: Value| {
        json!({
            "id": id.to_string(),
            "project_id": project.to_string(),
            "name": name,
            "rank": rank,
            "discarded_at": discarded_at,
            "inserted_at": "2026-12-01T08:00:00Z",
            "updated_at": "2026-12-01T08:00:00Z"
        })
    };
    let task = |id: Uuid, title: &str, section_id: Uuid| {
        json!({
            "id": id.to_string(),
            "title": title,
            "state": "to_do",
            "inbox": false,
            "project_id": project.to_string(),
            "parent_id": null,
            "section_id": section_id.to_string(),
            "rank": "V",
            "flagged": false,
            "deferred_indefinitely": false,
            "inserted_at": "2026-12-01T08:00:00Z",
            "updated_at": "2026-12-01T08:00:00Z"
        })
    };

    store
        .apply_pull(&pull(vec![
            (
                "project",
                json!({
                    "id": project.to_string(),
                    "title": "Website",
                    "state": "to_do",
                    "layout": "board",
                    "flagged": false,
                    "deferred_indefinitely": false,
                    "inserted_at": "2026-12-01T08:00:00Z",
                    "updated_at": "2026-12-01T08:00:00Z"
                }),
            ),
            ("section", section(doing, "Doing", "V", Value::Null)),
            (
                "section",
                section(gone, "Old", "W", json!("2026-12-02T08:00:00Z")),
            ),
            ("task", task(card, "Card", doing)),
            ("task", task(stray, "Stray", gone)),
        ]))
        .unwrap();

    let world = store.world().unwrap();
    assert_eq!(world.project(project).unwrap().layout, Layout::Board);
    let names: Vec<&str> = world
        .sections(project)
        .iter()
        .map(|s| s.name.as_str())
        .collect();
    assert_eq!(names, ["Doing"]);
    assert_eq!(
        world.section_of(world.task(card).unwrap()).map(|s| s.id),
        Some(doing)
    );

    // A task left in a removed section reads as the backlog.
    assert!(world.section_of(world.task(stray).unwrap()).is_none());
    let titles: Vec<String> = world
        .tasks(TaskFilter::Project(project))
        .into_iter()
        .map(|view| view.task.title)
        .collect();
    assert_eq!(titles, ["Stray", "Card"]);
}

#[test]
fn a_database_from_before_sections_asks_for_a_snapshot() {
    let dir = std::env::temp_dir().join(format!("marskal-replica-{}", Uuid::now_v7()));
    std::fs::create_dir_all(&dir).unwrap();
    let path = dir.join("marskal.db");

    let mut store = Store::open(&path).unwrap();
    store
        .apply_pull(&PullResponse {
            snapshot: true,
            ..pull(vec![])
        })
        .unwrap();
    assert_eq!(store.pull_cursor().unwrap(), Some(1));
    drop(store);

    let conn = rusqlite::Connection::open(&path).unwrap();
    let version: i64 = conn
        .query_row("PRAGMA user_version", [], |row| row.get(0))
        .unwrap();
    conn.execute_batch(&format!(
        "DROP TABLE perspectives;
         DROP TABLE perspective_sections;
         DROP TABLE perspective_placements;
         ALTER TABLE tags DROP COLUMN perspective_id;
         DROP TABLE sections;
         ALTER TABLE tasks DROP COLUMN section_id;
         ALTER TABLE projects DROP COLUMN layout;
         PRAGMA user_version = {version};",
        version = version - 2
    ))
    .unwrap();
    drop(conn);

    let store = Store::open(&path).unwrap();
    assert_eq!(store.pull_cursor().unwrap(), None);

    std::fs::remove_dir_all(dir).unwrap();
}
