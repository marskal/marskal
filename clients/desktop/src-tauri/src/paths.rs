//! Where the desktop app keeps its files. The same XDG directories as the
//! terminal client (ADR 0020), macOS included. It reads `config.toml` and
//! never writes it. Its own notes go in `desktop.toml`.

use std::path::PathBuf;

fn base(variable: &str, default: &str) -> PathBuf {
    match std::env::var_os(variable).map(PathBuf::from) {
        Some(path) if path.is_absolute() => path,
        _ => std::env::home_dir()
            .unwrap_or_else(|| PathBuf::from("/"))
            .join(default),
    }
}

pub fn config_dir() -> PathBuf {
    base("XDG_CONFIG_HOME", ".config").join("marskal")
}

pub fn state_dir() -> PathBuf {
    base("XDG_STATE_HOME", ".local/state").join("marskal")
}

/// A file name for a server: its host and port, safe for any filesystem.
pub fn server_slug(server: &str) -> String {
    let host = server
        .split("://")
        .nth(1)
        .unwrap_or(server)
        .trim_end_matches('/');

    host.chars()
        .map(|c| {
            if c.is_ascii_alphanumeric() || c == '.' || c == '-' {
                c
            } else {
                '_'
            }
        })
        .collect()
}
