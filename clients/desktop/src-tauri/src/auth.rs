//! This app's grant (ADR 0021). The token store is `marskal-shell-common`'s.
//! Its tokens are kept apart from the terminal client's, so signing in here
//! does not replace that grant.

use marskal_shell_common::{Namespace, TokenStore};

use crate::api;

/// The names the desktop app's tokens shipped under.
const NAMESPACE: Namespace = Namespace {
    keychain_service: "marskal-desktop",
    token_dir: "desktop-tokens",
    lock_prefix: "desktop-",
};

pub fn store(server: &str) -> TokenStore {
    TokenStore::new(server, NAMESPACE)
}

pub fn signed_in(server: &str) -> bool {
    store(server).signed_in()
}

pub fn sign_out(server: &str) {
    let _ = store(server).sign_out(&api::connect(server));
}
