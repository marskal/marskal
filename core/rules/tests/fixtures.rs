//! The shared vectors in `core/fixtures`, which the server runs too
//! (ADR 0039).

use jiff::Timestamp;
use jiff::civil::{Date, Time};
use jiff::tz::TimeZone;
use marskal_rules::dates::{self, DateField};
use marskal_rules::ids::{LinkKind, link_id};
use marskal_rules::path_search::{Kind, Target};
use marskal_rules::{path_search, perspective, rank};
use serde_json::Value;
use uuid::Uuid;

fn read(name: &str) -> Value {
    let path = std::path::Path::new(env!("CARGO_MANIFEST_DIR"))
        .join("../fixtures")
        .join(name);
    serde_json::from_str(&std::fs::read_to_string(path).unwrap()).unwrap()
}

#[test]
fn rank_json() {
    let vectors = read("rank.json");

    for case in vectors["between"].as_array().unwrap() {
        let before = case["before"].as_str();
        let later = case["later"].as_str();
        assert_eq!(
            rank::between(before, later).as_deref(),
            case["rank"].as_str(),
            "between({before:?}, {later:?})"
        );
    }

    for case in vectors["valid"].as_array().unwrap() {
        let rank_text = case["rank"].as_str().unwrap();
        assert_eq!(
            rank::is_valid(rank_text),
            case["valid"].as_bool().unwrap(),
            "{rank_text:?}"
        );
    }

    for case in vectors["spread"].as_array().unwrap() {
        let expected: Vec<&str> = case["ranks"]
            .as_array()
            .unwrap()
            .iter()
            .map(|r| r.as_str().unwrap())
            .collect();
        assert_eq!(rank::spread(case["count"].as_u64().unwrap()), expected);
    }
}

#[test]
fn link_ids_json() {
    for case in read("link_ids.json")["links"].as_array().unwrap() {
        let kind = if case["kind"] == "task" {
            LinkKind::Task
        } else {
            LinkKind::Project
        };
        let owner = Uuid::parse_str(case["owner_id"].as_str().unwrap()).unwrap();
        let tag = Uuid::parse_str(case["tag_id"].as_str().unwrap()).unwrap();
        assert_eq!(
            link_id(kind, owner, tag).to_string(),
            case["id"].as_str().unwrap()
        );
    }
}

#[test]
fn dates_json() {
    for case in read("dates.json")["from_local"].as_array().unwrap() {
        let zone = TimeZone::get(case["zone"].as_str().unwrap()).unwrap();
        let date: Date = case["date"].as_str().unwrap().parse().unwrap();
        let time: Option<Time> = case["time"].as_str().map(|t| t.parse().unwrap());
        let field = match case["field"].as_str().unwrap() {
            "defer" => DateField::Defer,
            "planned" => DateField::Planned,
            _ => DateField::Due,
        };
        let expected: Timestamp = case["at"].as_str().unwrap().parse().unwrap();

        assert_eq!(
            dates::from_local(date, time, field, &zone),
            expected,
            "{} {} {:?}: {}",
            case["zone"],
            case["date"],
            case["time"],
            case["why"]
        );
    }
}

#[test]
fn path_search_json() {
    let vectors = read("path_search.json");

    for case in vectors["match"].as_array().unwrap() {
        let path: Vec<String> = serde_json::from_value(case["path"].clone()).unwrap();
        let query = case["query"].as_str().unwrap();
        assert_eq!(
            path_search::matches(&path, &path_search::pieces(query)),
            case["skipped"].as_u64().map(|n| n as usize),
            "{query:?} on {path:?}: {}",
            case["why"]
        );
    }

    for case in vectors["exact"].as_array().unwrap() {
        let name = case["name"].as_str().unwrap();
        let query = case["query"].as_str().unwrap();
        assert_eq!(
            path_search::is_exact(name, &path_search::whole(query)),
            case["exact"].as_bool().unwrap(),
            "{name:?} and {query:?}"
        );
    }
}

#[test]
fn path_search_json_go_to() {
    let go_to = &read("path_search.json")["go_to"];
    let targets: Vec<Target> = go_to["targets"]
        .as_array()
        .unwrap()
        .iter()
        .map(|t| Target {
            kind: match t["kind"].as_str().unwrap() {
                "view" => Kind::View,
                "project" => Kind::Project,
                "folder" => Kind::Folder,
                _ => Kind::Tag,
            },
            path: serde_json::from_value(t["path"].clone()).unwrap(),
            hidden: t["hidden"].as_bool().unwrap(),
        })
        .collect();
    let limit = go_to["limit"].as_u64().unwrap() as usize;

    for case in go_to["search"].as_array().unwrap() {
        let query = case["query"].as_str().unwrap();
        let expected: Vec<usize> = serde_json::from_value(case["results"].clone()).unwrap();
        assert_eq!(
            path_search::rank(&targets, query, limit),
            expected,
            "{query:?}"
        );
    }
}

// The fixture's tags: a tree of live ones, and merged ones by the tag
// they went into.
struct FixtureTags {
    parents: std::collections::HashMap<Uuid, Option<Uuid>>,
    merged: std::collections::HashMap<Uuid, Uuid>,
}

impl perspective::Tags for FixtureTags {
    fn resolve(&self, id: Uuid) -> Option<Uuid> {
        if self.parents.contains_key(&id) {
            Some(id)
        } else {
            self.merged.get(&id).copied()
        }
    }

    fn within(&self, id: Uuid, ancestor: Uuid) -> bool {
        let mut at = Some(id);
        while let Some(tag) = at {
            if tag == ancestor {
                return true;
            }
            at = self.parents.get(&tag).copied().flatten();
        }
        false
    }
}

fn uuid(value: &Value) -> Uuid {
    Uuid::parse_str(value.as_str().unwrap()).unwrap()
}

#[test]
fn perspective_rules_json() {
    let vectors = read("perspective_rules.json");

    for case in vectors["placement_ids"].as_array().unwrap() {
        assert_eq!(
            perspective::placement_id(uuid(&case["perspective_id"]), uuid(&case["task_id"]))
                .to_string(),
            case["id"].as_str().unwrap()
        );
    }

    for case in vectors["parse"].as_array().unwrap() {
        let outcome = match perspective::parse(&case["rule"]) {
            Ok(_) => "ok",
            Err(error) => error.as_str(),
        };
        assert_eq!(outcome, case["result"].as_str().unwrap(), "{}", case["why"]);
    }

    let rules = &vectors["rules"];
    let tags = FixtureTags {
        parents: rules["tags"]
            .as_array()
            .unwrap()
            .iter()
            .map(|tag| {
                (
                    uuid(&tag["id"]),
                    tag["parent_id"].as_str().map(|_| uuid(&tag["parent_id"])),
                )
            })
            .collect(),
        merged: rules["merged"]
            .as_object()
            .unwrap()
            .iter()
            .map(|(from, into)| (Uuid::parse_str(from).unwrap(), uuid(into)))
            .collect(),
    };

    for case in rules["cases"].as_array().unwrap() {
        let rule = perspective::parse(&case["rule"]).unwrap();
        let task = perspective::Values {
            tag_ids: case["tag_ids"]
                .as_array()
                .unwrap()
                .iter()
                .map(uuid)
                .collect(),
        };
        assert_eq!(
            perspective::matches(&rule, &task, &tags),
            case["match"].as_bool().unwrap(),
            "{}",
            case["why"]
        );
    }
}
