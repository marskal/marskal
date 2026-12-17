//! Perspectives and tag boards (ADR 0044).

use std::collections::BTreeMap;

use marskal_replica::{CardPlace, Entity, Op, PullResponse, PullUser, Store};
use marskal_rules::perspective::placement_id;
use serde_json::{Map, Value, json};
use uuid::Uuid;

const PERSON: &str = "0193a0a0-0000-7000-8000-000000000001";
const WIFE: &str = "0193a0a0-0000-7000-8000-000000000002";
const MERGED: &str = "0193a0a0-0000-7000-8000-000000000003";
const BOARD: &str = "0193a0a0-0000-7000-8000-0000000000b0";
const DOING: &str = "0193a0a0-0000-7000-8000-0000000000d0";
const ELSEWHERE: &str = "0193a0a0-0000-7000-8000-0000000000e0";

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

fn id(text: &str) -> Uuid {
    Uuid::parse_str(text).unwrap()
}

// A task tagged `tag`, made the `n`th minute of the day.
fn task(
    n: u32,
    title: &str,
    tag: Option<&str>,
    parent: Option<&str>,
) -> Vec<(&'static str, Value)> {
    let task_id = format!("0193a0a0-0000-7000-8000-0000000001{n:02}");
    let mut rows = vec![(
        "task",
        json!({
            "id": task_id,
            "title": title,
            "state": "to_do",
            "inbox": false,
            "parent_id": parent,
            "rank": format!("V{n:02}"),
            "inserted_at": format!("2026-12-17T10:{n:02}:00Z"),
        }),
    )];
    if let Some(tag) = tag {
        rows.push((
            "task_tag",
            json!({ "id": Uuid::now_v7().to_string(), "task_id": task_id, "tag_id": tag }),
        ));
    }
    rows
}

fn task_id(n: u32) -> Uuid {
    id(&format!("0193a0a0-0000-7000-8000-0000000001{n:02}"))
}

// Person, with Wife below it, drawn as a board with one section; a tag
// merged into Person; and a section of another perspective.
fn board(tasks: Vec<Vec<(&'static str, Value)>>) -> Store {
    let mut rows = vec![
        (
            "perspective",
            json!({ "id": BOARD, "rule": { "tag": PERSON }, "layout": "board", "rank": "V" }),
        ),
        (
            "perspective",
            json!({ "id": "0193a0a0-0000-7000-8000-0000000000b1", "rule": { "tag": WIFE }, "layout": "board", "rank": "W" }),
        ),
        (
            "perspective_section",
            json!({ "id": DOING, "perspective_id": BOARD, "name": "Doing", "rank": "V" }),
        ),
        (
            "perspective_section",
            json!({ "id": ELSEWHERE, "perspective_id": "0193a0a0-0000-7000-8000-0000000000b1", "name": "Elsewhere", "rank": "V" }),
        ),
        (
            "tag",
            json!({ "id": PERSON, "name": "Person", "state": "active", "rank": "V", "perspective_id": BOARD }),
        ),
        (
            "tag",
            json!({ "id": WIFE, "name": "Wife", "parent_id": PERSON, "state": "active", "rank": "V" }),
        ),
        (
            "tag",
            json!({ "id": MERGED, "name": "Persons", "state": "active", "rank": "W", "merged_into_id": PERSON, "discarded_at": "2026-12-17T09:00:00Z" }),
        ),
    ];
    rows.extend(tasks.into_iter().flatten());

    let mut store = Store::open_in_memory().unwrap();
    store.apply_pull(&pull(rows)).unwrap();
    store
}

fn titles(store: &Store) -> Vec<(String, Option<Uuid>)> {
    store
        .world()
        .unwrap()
        .board(id(BOARD))
        .unwrap()
        .into_iter()
        .map(|card| (card.view.task.title, card.section_id))
        .collect()
}

fn backlog(store: &Store) -> Vec<String> {
    titles(store)
        .into_iter()
        .filter(|(_, section)| section.is_none())
        .map(|(title, _)| title)
        .collect()
}

#[test]
fn a_tag_board_holds_its_subtree_and_a_card_holds_its_subtasks() {
    let store = board(vec![
        task(1, "Call", Some(PERSON), None),
        task(2, "Flowers", Some(WIFE), None),
        task(
            3,
            "Inside",
            Some(WIFE),
            Some("0193a0a0-0000-7000-8000-000000000101"),
        ),
        task(4, "Errand", None, None),
    ]);

    let world = store.world().unwrap();
    assert_eq!(world.tag_perspective(id(PERSON)).unwrap().id, id(BOARD));
    assert_eq!(world.perspective_sections(id(BOARD)).len(), 1);
    assert_eq!(
        titles(&store),
        [("Call".to_string(), None), ("Flowers".to_string(), None)]
    );
}

#[test]
fn a_rule_naming_a_merged_tag_reads_the_tag_it_went_into() {
    let mut store = board(vec![task(1, "Call", Some(WIFE), None)]);
    store
        .apply_pull(&pull(vec![(
            "perspective",
            json!({ "id": BOARD, "rule": { "tag": MERGED }, "layout": "board", "rank": "V" }),
        )]))
        .unwrap();

    assert_eq!(backlog(&store), ["Call"]);
}

#[test]
fn a_rule_this_version_cannot_read_is_not_guessed_at() {
    let mut store = board(vec![task(1, "Call", Some(PERSON), None)]);
    store
        .apply_pull(&pull(vec![(
            "perspective",
            json!({ "id": BOARD, "rule": { "due_before": "+7d" }, "layout": "board", "rank": "V" }),
        )]))
        .unwrap();

    let error = store.world().unwrap().board(id(BOARD)).unwrap_err();
    assert_eq!(error.to_string(), "update the app to see this perspective");
}

#[test]
fn a_move_writes_the_placement_under_the_pairs_id() {
    let mut store = board(vec![
        task(1, "A", Some(PERSON), None),
        task(2, "B", Some(PERSON), None),
    ]);

    store
        .move_card(id(BOARD), task_id(2), Some(id(DOING)), CardPlace::First)
        .unwrap();
    assert_eq!(
        titles(&store),
        [("B".to_string(), Some(id(DOING))), ("A".to_string(), None)]
    );

    let pending = store.pending(10).unwrap();
    let command = pending.last().unwrap();
    assert_eq!(command.entity, Entity::PerspectivePlacement);
    assert_eq!(command.op, Op::Insert);
    assert_eq!(command.entity_id, placement_id(id(BOARD), task_id(2)));

    // Back to the backlog: a patch of the same row.
    store
        .move_card(id(BOARD), task_id(2), None, CardPlace::First)
        .unwrap();
    let pending = store.pending(10).unwrap();
    let command = pending.last().unwrap();
    assert_eq!(command.op, Op::Patch);
    let mut fields: Vec<&String> = command.fields.keys().collect();
    fields.sort();
    assert_eq!(fields, ["rank", "section_id"]);
    assert_eq!(backlog(&store), ["B", "A"]);
}

#[test]
fn put_among_the_unplaced_a_card_files_those_ahead_of_it() {
    let mut store = board(vec![
        task(1, "A", Some(PERSON), None),
        task(2, "B", Some(PERSON), None),
        task(3, "C", Some(PERSON), None),
        task(4, "D", Some(PERSON), None),
    ]);

    // D goes between A and B: A is filed, then D.
    store
        .move_card(id(BOARD), task_id(4), None, CardPlace::After(task_id(1)))
        .unwrap();
    assert_eq!(backlog(&store), ["A", "D", "B", "C"]);
    assert_eq!(store.pending(10).unwrap().len(), 2);

    // Before C files B.
    store
        .move_card(id(BOARD), task_id(4), None, CardPlace::Before(task_id(3)))
        .unwrap();
    assert_eq!(backlog(&store), ["A", "B", "D", "C"]);

    // Last files the rest.
    store
        .move_card(id(BOARD), task_id(1), None, CardPlace::Last)
        .unwrap();
    assert_eq!(backlog(&store), ["B", "D", "C", "A"]);
}

#[test]
fn a_card_moves_only_on_its_own_board() {
    let mut store = board(vec![
        task(1, "A", Some(PERSON), None),
        task(2, "B", Some(PERSON), None),
    ]);

    assert!(
        store
            .move_card(id(BOARD), task_id(1), Some(id(ELSEWHERE)), CardPlace::First)
            .is_err()
    );

    // Next to a card in another column.
    store
        .move_card(id(BOARD), task_id(1), Some(id(DOING)), CardPlace::First)
        .unwrap();
    assert!(
        store
            .move_card(
                id(BOARD),
                task_id(2),
                Some(id(DOING)),
                CardPlace::After(task_id(2))
            )
            .is_err()
    );
    assert!(store.pending(10).unwrap().len() == 1);
}

#[test]
fn a_database_from_before_perspectives_asks_for_a_snapshot() {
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
         PRAGMA user_version = {version};",
        version = version - 1
    ))
    .unwrap();
    drop(conn);

    let store = Store::open(&path).unwrap();
    assert_eq!(store.pull_cursor().unwrap(), None);

    std::fs::remove_dir_all(dir).unwrap();
}
