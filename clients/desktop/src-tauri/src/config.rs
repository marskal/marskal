//! Which server to talk to. `MARSKAL_SERVER` wins, then the server this app
//! last signed in to, then the shared `config.toml` (the terminal client's
//! file; this app does not write it). Sign-in, capture, and sign-out all go
//! through `default_server`, so tokens are always looked up where they were
//! saved.

use serde::{Deserialize, Serialize};

use marskal_shell_common::paths;

#[derive(Clone, Debug, Default, Deserialize)]
struct SharedConfig {
    server: Option<String>,
}

#[derive(Clone, Debug, Default, Serialize, Deserialize)]
struct DesktopState {
    server: Option<String>,
}

/// A server URL without a trailing slash. `http` stays `http`, so the local
/// web app at <http://marskal.localhost:8275> works.
pub fn normalize_server(server: &str) -> Result<String, String> {
    let server = server.trim().trim_end_matches('/');
    if server.starts_with("https://") || server.starts_with("http://") {
        Ok(server.to_string())
    } else {
        Err(format!("{server} is not a URL. Start it with https://"))
    }
}

pub fn env_server() -> Option<String> {
    std::env::var("MARSKAL_SERVER")
        .ok()
        .and_then(|s| normalize_server(&s).ok())
}

pub fn default_server() -> Option<String> {
    if let Some(server) = env_server().or_else(remembered_server) {
        return Some(server);
    }

    let shared = paths::config_dir().join("config.toml");
    if let Ok(text) = std::fs::read_to_string(shared)
        && let Ok(config) = toml::from_str::<SharedConfig>(&text)
        && let Some(server) = config
            .server
            .as_deref()
            .and_then(|s| normalize_server(s).ok())
    {
        return Some(server);
    }

    None
}

pub fn remembered_server() -> Option<String> {
    let path = paths::state_dir().join("desktop.toml");
    let text = std::fs::read_to_string(path).ok()?;
    let state: DesktopState = toml::from_str(&text).ok()?;
    state.server.and_then(|s| normalize_server(&s).ok())
}

pub fn remember_server(server: &str) {
    let path = paths::state_dir().join("desktop.toml");
    let Some(parent) = path.parent() else {
        return;
    };
    if std::fs::create_dir_all(parent).is_err() {
        return;
    }
    let state = DesktopState {
        server: Some(server.to_string()),
    };
    if let Ok(text) = toml::to_string(&state) {
        let _ = std::fs::write(path, text);
    }
}
