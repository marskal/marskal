//! HTTP to the server: the device grant (ADR 0021) and one inbox insert
//! (ADR 0019). This app does not pull, and it does not link `core/replica`.

use std::sync::OnceLock;
use std::time::Duration;

use serde::{Deserialize, Serialize};
use serde_json::{Value, json};
use ureq::Agent;
use uuid::Uuid;

use crate::capture::TaskFields;

/// This program's OAuth client (ADR 0021).
pub const CLIENT_ID: &str = "marskal-desktop";

/// A capture app never pulls, so it does not ask to read (ADR 0036).
pub const SCOPE: &str = "offline_access sync:write";

pub struct Api {
    server: String,
    agent: Agent,
    endpoints: OnceLock<Endpoints>,
}

#[derive(Clone, Debug, Deserialize)]
struct Endpoints {
    device_authorization_endpoint: String,
    token_endpoint: String,
    revocation_endpoint: String,
}

#[derive(Debug)]
pub enum ApiError {
    Unauthorized,
    Forbidden,
    OAuth(String),
    Http(u16, String),
    Network(String),
}

impl std::fmt::Display for ApiError {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        match self {
            ApiError::Unauthorized => f.write_str("the server did not accept the sign-in"),
            ApiError::Forbidden => f.write_str("this device is not allowed to add tasks"),
            ApiError::OAuth(code) => write!(f, "the server said {code}"),
            ApiError::Http(status, body) => write!(f, "the server answered {status}: {body}"),
            ApiError::Network(message) => f.write_str(message),
        }
    }
}

#[derive(Debug, Deserialize)]
pub struct DeviceCode {
    pub device_code: String,
    pub user_code: String,
    pub verification_uri: String,
    pub verification_uri_complete: Option<String>,
    pub expires_in: u64,
    pub interval: u64,
}

#[derive(Debug, Deserialize)]
pub struct TokenResponse {
    pub access_token: String,
    pub refresh_token: String,
    pub expires_in: i64,
    pub scope: String,
}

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

impl Api {
    pub fn new(server: &str) -> Api {
        let agent: Agent = Agent::config_builder()
            .timeout_global(Some(Duration::from_secs(30)))
            .http_status_as_error(false)
            .user_agent(concat!("marskal-desktop/", env!("CARGO_PKG_VERSION")))
            .build()
            .into();

        Api {
            server: server.to_string(),
            agent,
            endpoints: OnceLock::new(),
        }
    }

    fn endpoints(&self) -> Result<&Endpoints, ApiError> {
        if let Some(endpoints) = self.endpoints.get() {
            return Ok(endpoints);
        }
        let response = self
            .agent
            .get(self.url("/.well-known/oauth-authorization-server"))
            .call();
        let endpoints: Endpoints = json_or_error(response)?;
        Ok(self.endpoints.get_or_init(|| endpoints))
    }

    fn url(&self, path: &str) -> String {
        format!("{}{path}", self.server)
    }

    pub fn device_code(&self) -> Result<DeviceCode, ApiError> {
        let response = self
            .agent
            .post(&self.endpoints()?.device_authorization_endpoint)
            .send_form([("client_id", CLIENT_ID), ("scope", SCOPE)]);
        json_or_error(response)
    }

    pub fn poll_token(&self, device_code: &str) -> Result<TokenResponse, ApiError> {
        let response = self
            .agent
            .post(&self.endpoints()?.token_endpoint)
            .send_form([
                ("grant_type", "urn:ietf:params:oauth:grant-type:device_code"),
                ("client_id", CLIENT_ID),
                ("device_code", device_code),
            ]);
        json_or_error(response)
    }

    pub fn refresh(&self, refresh_token: &str) -> Result<TokenResponse, ApiError> {
        let response = self
            .agent
            .post(&self.endpoints()?.token_endpoint)
            .send_form([
                ("grant_type", "refresh_token"),
                ("client_id", CLIENT_ID),
                ("refresh_token", refresh_token),
            ]);
        json_or_error(response)
    }

    pub fn revoke(&self, token: &str) -> Result<(), ApiError> {
        let response = self
            .agent
            .post(&self.endpoints()?.revocation_endpoint)
            .send_form([("client_id", CLIENT_ID), ("token", token)])
            .map_err(|e| ApiError::Network(e.to_string()))?;

        match response.status().as_u16() {
            200..=299 => Ok(()),
            status => Err(ApiError::Http(status, String::new())),
        }
    }

    /// One inbox task. The server places it. Sending the same `ids` again
    /// applies it once.
    pub fn add_task(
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
            .agent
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

fn json_or_error<T: serde::de::DeserializeOwned>(
    response: Result<ureq::http::Response<ureq::Body>, ureq::Error>,
) -> Result<T, ApiError> {
    let mut response = response.map_err(|e| ApiError::Network(e.to_string()))?;
    let status = response.status().as_u16();

    if (200..300).contains(&status) {
        return response
            .body_mut()
            .read_json()
            .map_err(|e| ApiError::Network(format!("unreadable answer from the server: {e}")));
    }

    let body = response.body_mut().read_to_string().unwrap_or_default();

    match status {
        401 if !body.contains("invalid_client") => Err(ApiError::Unauthorized),
        403 => Err(ApiError::Forbidden),
        _ => match serde_json::from_str::<Value>(&body)
            .ok()
            .and_then(|v| v["error"].as_str().map(str::to_string))
        {
            Some(code) => Err(ApiError::OAuth(code)),
            None => Err(ApiError::Http(status, body)),
        },
    }
}
