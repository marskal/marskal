//! The device grant for this app (ADR 0021). Tokens live in the OS
//! keychain under `marskal-desktop`, so they do not replace the terminal
//! client's grant. Where there is no keychain, a file only the user can
//! read, under `$XDG_STATE_HOME`.

use std::fs::File;
use std::io::Write;
use std::path::PathBuf;

use jiff::Timestamp;
use serde::{Deserialize, Serialize};

use crate::api::{Api, ApiError, TokenResponse};
use crate::paths;

const KEYCHAIN_SERVICE: &str = "marskal-desktop";

#[derive(Clone, Debug, Serialize, Deserialize)]
pub struct Tokens {
    pub access_token: String,
    pub access_expires_at: i64,
    pub refresh_token: String,
    pub scope: String,
}

impl Tokens {
    pub fn from_response(response: TokenResponse) -> Tokens {
        Tokens {
            access_expires_at: Timestamp::now().as_second() + response.expires_in,
            access_token: response.access_token,
            refresh_token: response.refresh_token,
            scope: response.scope,
        }
    }

    fn fresh(&self) -> bool {
        self.access_expires_at - 60 > Timestamp::now().as_second()
    }
}

pub struct TokenStore {
    server: String,
}

impl TokenStore {
    pub fn new(server: &str) -> TokenStore {
        TokenStore {
            server: server.to_string(),
        }
    }

    fn keychain(&self) -> Option<keyring::Entry> {
        if std::env::var_os("MARSKAL_NO_KEYCHAIN").is_some_and(|v| v != "0" && !v.is_empty()) {
            return None;
        }
        keyring::Entry::store_status().as_ref().ok()?;
        keyring::Entry::new(KEYCHAIN_SERVICE, &self.server).ok()
    }

    fn file(&self) -> PathBuf {
        paths::state_dir()
            .join("desktop-tokens")
            .join(format!("{}.json", paths::server_slug(&self.server)))
    }

    pub fn load(&self) -> Result<Option<Tokens>, String> {
        let text = match self.keychain() {
            Some(entry) => match entry.get_password() {
                Ok(text) => Some(text),
                Err(keyring::Error::NoEntry) => None,
                Err(e) => return Err(e.to_string()),
            },
            None => match std::fs::read_to_string(self.file()) {
                Ok(text) => Some(text),
                Err(e) if e.kind() == std::io::ErrorKind::NotFound => None,
                Err(e) => return Err(e.to_string()),
            },
        };
        Ok(text.and_then(|text| serde_json::from_str(&text).ok()))
    }

    pub fn save(&self, tokens: &Tokens) -> Result<(), String> {
        let text = serde_json::to_string(tokens).expect("tokens serialize");
        match self.keychain() {
            Some(entry) => entry.set_password(&text).map_err(|e| e.to_string()),
            None => write_private(&self.file(), &text),
        }
    }

    pub fn delete(&self) -> Result<(), String> {
        match self.keychain() {
            Some(entry) => match entry.delete_credential() {
                Ok(()) | Err(keyring::Error::NoEntry) => Ok(()),
                Err(e) => Err(e.to_string()),
            },
            None => match std::fs::remove_file(self.file()) {
                Ok(()) => Ok(()),
                Err(e) if e.kind() == std::io::ErrorKind::NotFound => Ok(()),
                Err(e) => Err(e.to_string()),
            },
        }
    }

    /// A live access token, refreshing if the one on hand is due or was just refused.
    pub fn access_token(&self, api: &Api, rejected: Option<&str>) -> Result<String, String> {
        let usable =
            |tokens: &Tokens| tokens.fresh() && Some(tokens.access_token.as_str()) != rejected;

        let tokens = self.load()?.ok_or_else(|| "Sign in first.".to_string())?;
        if usable(&tokens) {
            return Ok(tokens.access_token);
        }

        let _lock = self.lock()?;
        let tokens = self.load()?.ok_or_else(|| "Sign in first.".to_string())?;
        if usable(&tokens) {
            return Ok(tokens.access_token);
        }

        match api.refresh(&tokens.refresh_token) {
            Ok(response) => {
                let tokens = Tokens::from_response(response);
                self.save(&tokens)?;
                Ok(tokens.access_token)
            }
            Err(ApiError::OAuth(code)) if code == "invalid_grant" => {
                self.delete()?;
                Err("This device was signed out. Sign in again.".to_string())
            }
            Err(e) => Err(format!("Could not refresh the sign-in: {e}")),
        }
    }

    fn lock(&self) -> Result<File, String> {
        let path =
            paths::state_dir().join(format!("desktop-{}.lock", paths::server_slug(&self.server)));
        std::fs::create_dir_all(paths::state_dir()).map_err(|e| e.to_string())?;
        let file = File::options()
            .create(true)
            .truncate(false)
            .write(true)
            .open(path)
            .map_err(|e| e.to_string())?;
        file.lock().map_err(|e| e.to_string())?;
        Ok(file)
    }
}

pub fn signed_in(server: &str) -> bool {
    TokenStore::new(server).load().ok().flatten().is_some()
}

pub fn sign_out(server: &str) {
    let store = TokenStore::new(server);
    if let Ok(Some(tokens)) = store.load() {
        let _ = Api::new(server).revoke(&tokens.refresh_token);
    }
    let _ = store.delete();
}

fn write_private(path: &PathBuf, text: &str) -> Result<(), String> {
    if let Some(parent) = path.parent() {
        std::fs::create_dir_all(parent).map_err(|e| e.to_string())?;
    }
    let mut options = std::fs::OpenOptions::new();
    options.write(true).create(true).truncate(true);
    #[cfg(unix)]
    {
        use std::os::unix::fs::OpenOptionsExt;
        options.mode(0o600);
    }
    let mut file = options.open(path).map_err(|e| e.to_string())?;
    // `mode` applies only when the file is created; tighten an older one.
    #[cfg(unix)]
    {
        use std::os::unix::fs::PermissionsExt;
        file.set_permissions(std::fs::Permissions::from_mode(0o600))
            .map_err(|e| e.to_string())?;
    }
    file.write_all(text.as_bytes()).map_err(|e| e.to_string())
}
