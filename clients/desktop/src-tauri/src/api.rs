//! HTTP to the server: one inbox insert (ADR 0019). Sign-in is
//! `marskal-shell-common`'s (ADR 0021). This app does not pull, and it
//! does not link `core/replica`.

use marskal_shell_common::json_or_error;
use serde::{Deserialize, Serialize};
use serde_json::{Value, json};
use uuid::Uuid;

pub use marskal_shell_common::{Api, ApiError};

use crate::capture::TaskFields;

/// This program's OAuth client (ADR 0021).
pub const CLIENT_ID: &str = "marskal-desktop";

/// A capture app never pulls, so it does not ask to read (ADR 0036).
pub const SCOPE: &str = "offline_access sync:write";

#[derive(Debug, Deserialize)]
struct PushResult {
    status: String,
    reason: Option<String>,
    errors: Option<Value>,
}

#[derive(Deserialize)]
struct Results {
    results: Vec<PushResult>,
}

#[derive(Serialize)]
struct Command<'a> {
    id: Uuid,
    entity: &'a str,
    entity_id: Uuid,
    op: &'a str,
    fields: Fields<'a>,
    at: String,
}

#[derive(Serialize)]
struct Fields<'a> {
    title: &'a str,
    #[serde(skip_serializing_if = "str::is_empty")]
    notes: &'a str,
    #[serde(skip_serializing_if = "Option::is_none")]
    url: Option<&'a str>,
    inbox: bool,
}

pub fn connect(server: &str) -> Api {
    Api::new(
        server,
        CLIENT_ID,
        concat!("marskal-desktop/", env!("CARGO_PKG_VERSION")),
    )
}

/// The one sync call this app makes.
pub trait Capture {
    fn add_task(
        &self,
        access_token: &str,
        fields: &TaskFields,
        ids: CommandIds,
    ) -> Result<(), ApiError>;
}

impl Capture for Api {
    /// One inbox task. The server places it. Sending the same `ids` again
    /// applies it once.
    fn add_task(
        &self,
        access_token: &str,
        fields: &TaskFields,
        ids: CommandIds,
    ) -> Result<(), ApiError> {
        let command = Command {
            id: ids.command,
            entity: "task",
            entity_id: ids.task,
            op: "insert",
            fields: Fields {
                title: &fields.title,
                notes: &fields.notes,
                url: fields.url.as_deref(),
                inbox: true,
            },
            at: jiff::Timestamp::now().to_string(),
        };

        let response = self
            .agent()
            .post(self.url("/api/v1/sync/push"))
            .header("authorization", &format!("Bearer {access_token}"))
            .send_json(json!({ "commands": [command] }));

        let results = json_or_error::<Results>(response)?.results;
        match results.first() {
            Some(result) if matches!(result.status.as_str(), "applied" | "noop" | "replayed") => {
                Ok(())
            }
            Some(result) => Err(ApiError::Http(422, rejection(result))),
            None => Err(ApiError::Http(
                502,
                "the server stopped before the task".into(),
            )),
        }
    }
}

/// The command id and the new task's id of one capture.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct CommandIds {
    pub command: Uuid,
    pub task: Uuid,
}

impl CommandIds {
    pub fn new() -> Self {
        Self {
            command: Uuid::now_v7(),
            task: Uuid::now_v7(),
        }
    }
}

fn rejection(result: &PushResult) -> String {
    let details = result
        .errors
        .as_ref()
        .and_then(|errors| errors.as_object())
        .map(|errors| {
            errors
                .iter()
                .flat_map(|(field, messages)| {
                    messages
                        .as_array()
                        .into_iter()
                        .flatten()
                        .filter_map(|message| message.as_str())
                        .map(move |message| format!("{field} {message}"))
                })
                .collect::<Vec<_>>()
                .join(", ")
        })
        .filter(|text| !text.is_empty());

    details
        .or_else(|| result.reason.clone())
        .unwrap_or_else(|| "the server refused the task".into())
}
