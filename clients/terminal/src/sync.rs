//! Push the outbox, then pull until the server has nothing more (ADR 0019).
//! With something to push, pull first: the pull refuses another account's
//! data, which must not be pushed to this one.

use marskal_replica::Store;
use serde::Serialize;

use crate::api::{Api, ApiError, SyncApi};
use crate::error::{CliError, Result};
use marskal_shell_common::TokenStore;

const PUSH_BATCH: usize = 1000;

#[derive(Clone, Copy, Debug, Default, Serialize)]
pub struct SyncReport {
    pub pushed: usize,
    pub rejected: usize,
    pub pulls: usize,
    pub cursor: i64,
}

pub fn sync(store: &mut Store, api: &Api, tokens: &TokenStore) -> Result<SyncReport> {
    let mut access = tokens.access_token(api, None)?;
    let mut report = SyncReport::default();

    if store.pending_count()? > 0 {
        pull(store, api, tokens, &mut access, &mut report)?;
    }

    loop {
        let batch = store.pending(PUSH_BATCH)?;
        if batch.is_empty() {
            break;
        }

        let results = with_auth(api, tokens, &mut access, |token| api.push(token, &batch))?;
        let summary = store.record_push(&results)?;
        report.pushed += summary.accepted;
        report.rejected += summary.rejected;

        // The server stopped part way; the rest go next time.
        if results.len() < batch.len() {
            break;
        }
    }

    pull(store, api, tokens, &mut access, &mut report)?;
    store.mark_synced()?;
    Ok(report)
}

// Pulls until the server has nothing more. Refuses, changing nothing, when
// the local data is another account's.
fn pull(
    store: &mut Store,
    api: &Api,
    tokens: &TokenStore,
    access: &mut String,
    report: &mut SyncReport,
) -> Result<()> {
    loop {
        let cursor = store.pull_cursor()?;
        let response = match with_auth(api, tokens, access, |token| api.pull(token, cursor)) {
            Err(CliError { code: "gone", .. }) => {
                store.reset_cursor()?;
                continue;
            }
            other => other?,
        };

        if let Some(local) = store.status()?.user_id
            && local != response.user.id
        {
            return Err(CliError::new(
                "other_account",
                1,
                "This device's local data belongs to another account. Run `marskal logout --forget` first.",
            ));
        }

        store.apply_pull(&response)?;
        report.pulls += 1;
        report.cursor = response.cursor;

        if !response.more {
            return Ok(());
        }
    }
}

// One retry with a refreshed token after a 401.
fn with_auth<T>(
    api: &Api,
    tokens: &TokenStore,
    access: &mut String,
    call: impl Fn(&str) -> std::result::Result<T, ApiError>,
) -> Result<T> {
    match call(access) {
        Err(ApiError::Unauthorized) => {
            *access = tokens.access_token(api, Some(access))?;
            call(access).map_err(api_error)
        }
        other => other.map_err(api_error),
    }
}

fn api_error(error: ApiError) -> CliError {
    match error {
        ApiError::Unauthorized => CliError::not_signed_in(),
        ApiError::Forbidden => CliError::new("forbidden", 4, error.to_string()),
        ApiError::Gone => CliError::new("gone", 1, error.to_string()),
        ApiError::ClientOutdated { minimum } => CliError::client_outdated(&minimum),
        other => CliError::network(other.to_string()),
    }
}
