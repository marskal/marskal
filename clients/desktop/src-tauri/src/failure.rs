//! What the panel says when a capture does not reach the server. One
//! sentence the user can act on; the whole error goes to stderr. The panel
//! keeps what was typed, so every message can end in "try again".

use marskal_shell_common::{ApiError, AuthError};

/// A capture that failed: the sentence to show, and whether the user has to
/// sign in again first.
#[derive(Debug, PartialEq, Eq)]
pub struct Failure {
    pub message: String,
    pub signed_out: bool,
}

impl Failure {
    fn say(message: impl Into<String>) -> Self {
        Self {
            message: message.into(),
            signed_out: false,
        }
    }

    fn sign_in(message: impl Into<String>) -> Self {
        Self {
            message: message.into(),
            signed_out: true,
        }
    }
}

const TRY_AGAIN: &str = "The task was not added. Try again in a moment.";

pub fn from_api(error: &ApiError) -> Failure {
    match error {
        ApiError::Network(_) => {
            Failure::say("Could not reach the server. Check the connection and try again.")
        }
        ApiError::Unauthorized => {
            Failure::sign_in("The server no longer accepts this sign-in. Sign in again.")
        }
        ApiError::Forbidden => Failure::sign_in("This sign-in may not add tasks. Sign in again."),
        ApiError::ClientOutdated { minimum } => Failure::say(format!(
            "The server needs version {minimum} or later of this app. Update it, then try again."
        )),
        ApiError::Http(422, reason) => {
            Failure::say(format!("The server did not take the task: {reason}."))
        }
        ApiError::Http(status, _) if *status >= 500 => Failure::say(format!(
            "The server ran into a problem ({status}). {TRY_AGAIN}"
        )),
        ApiError::Http(status, _) => {
            Failure::say(format!("The server answered {status}. {TRY_AGAIN}"))
        }
        ApiError::Gone | ApiError::OAuth(_) => Failure::say(TRY_AGAIN),
    }
}

pub fn from_auth(error: &AuthError) -> Failure {
    match error {
        AuthError::NotSignedIn => Failure::sign_in("Sign in first."),
        AuthError::SignedOut => Failure::sign_in("This device was signed out. Sign in again."),
        AuthError::Network(_) => Failure::say(format!(
            "Could not renew the sign-in with the server. {TRY_AGAIN}"
        )),
        AuthError::Keychain(_) | AuthError::Io(_) => Failure::say(
            "Could not read the sign-in on this computer. Sign out, then sign in again.",
        ),
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_server_error_says_neither_its_body_nor_more_than_one_line() {
        let page = "<!DOCTYPE html><html>CompileError</html>".to_string();
        let failure = from_api(&ApiError::Http(500, page));
        assert_eq!(
            failure.message,
            "The server ran into a problem (500). The task was not added. Try again in a moment."
        );
        assert!(!failure.signed_out);
    }

    #[test]
    fn a_failed_refresh_leaves_the_user_signed_in() {
        let failure = from_auth(&AuthError::Network("the server answered 500".into()));
        assert!(!failure.signed_out);
        assert!(!failure.message.contains("500"));
    }

    #[test]
    fn a_refused_refresh_asks_for_a_new_sign_in() {
        assert!(from_auth(&AuthError::SignedOut).signed_out);
        assert!(from_api(&ApiError::Unauthorized).signed_out);
    }

    #[test]
    fn an_outdated_app_names_the_version() {
        let failure = from_api(&ApiError::ClientOutdated {
            minimum: "0.6.0".into(),
        });
        assert!(failure.message.contains("0.6.0"));
    }

    #[test]
    fn a_refused_task_says_why() {
        let failure = from_api(&ApiError::Http(422, "title can't be blank".into()));
        assert_eq!(
            failure.message,
            "The server did not take the task: title can't be blank."
        );
    }
}
