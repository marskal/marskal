//! Marskal's desktop capture widget (ADR 0036). The process stays running.
//! A global hotkey shows the panel that was created at startup.

mod api;
mod auth;
mod capture;
mod config;
mod context;
mod panel;
mod paths;

use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::{Arc, Mutex};

use tauri::menu::{Menu, MenuItem};
use tauri::tray::TrayIconBuilder;
use tauri::{AppHandle, Emitter, Manager, WindowEvent};
use tauri_plugin_global_shortcut::{GlobalShortcutExt, ShortcutState};
use tauri_plugin_opener::OpenerExt;

use crate::api::{Api, CommandIds};
use crate::auth::TokenStore;
use crate::capture::TaskFields;

const SHORTCUT: &str = "CommandOrControl+Shift+M";

struct AppState {
    shortcut_error: Mutex<Option<String>>,
    /// Set when a sign-in poll should stop.
    sign_in_cancel: Mutex<Option<Arc<AtomicBool>>>,
    /// The ids of a capture that has not been confirmed. Sending the same
    /// fields again reuses them, so the server applies the task once even
    /// when an earlier answer was lost.
    pending: Mutex<Option<(TaskFields, CommandIds)>>,
}

#[derive(serde::Serialize)]
#[serde(rename_all = "camelCase")]
struct Session {
    signed_in: bool,
    server: String,
    shortcut: String,
    shortcut_error: Option<String>,
    /// Set on macOS when Accessibility has not been granted.
    selection_hint: Option<String>,
}

#[derive(serde::Serialize)]
#[serde(rename_all = "camelCase")]
struct SignInStarted {
    user_code: String,
    verification_uri: String,
}

pub fn run() {
    tauri::Builder::default()
        .plugin(tauri_plugin_single_instance::init(|app, _args, _cwd| {
            panel::open(app);
        }))
        .plugin(tauri_plugin_opener::init())
        .plugin(
            tauri_plugin_global_shortcut::Builder::new()
                .with_handler(|app, _shortcut, event| {
                    if event.state == ShortcutState::Pressed {
                        panel::toggle(app);
                    }
                })
                .build(),
        )
        .manage(AppState {
            shortcut_error: Mutex::new(None),
            sign_in_cancel: Mutex::new(None),
            pending: Mutex::new(None),
        })
        .setup(|app| {
            #[cfg(target_os = "macos")]
            app.set_activation_policy(tauri::ActivationPolicy::Accessory);

            if let Some(window) = app.get_webview_window("panel") {
                panel::install(&window);
                let handle = app.handle().clone();
                window.on_window_event(move |event| {
                    if let WindowEvent::CloseRequested { api, .. } = event {
                        api.prevent_close();
                        panel::hide(&handle);
                    }
                });
            }

            let shortcut: tauri_plugin_global_shortcut::Shortcut =
                SHORTCUT.parse().expect("the capture shortcut is valid");
            let shortcut_error = match app.global_shortcut().register(shortcut) {
                Ok(()) => None,
                Err(error) => {
                    let message = format!(
                        "{} is already used by another app. Open Marskal from the menu bar.",
                        shortcut_label()
                    );
                    eprintln!("marskal-desktop: {message} ({error})");
                    Some(message)
                }
            };
            *app.state::<AppState>().shortcut_error.lock().expect("lock") = shortcut_error;

            build_tray(app.handle())?;
            Ok(())
        })
        .invoke_handler(tauri::generate_handler![
            session,
            current_draft,
            begin_sign_in,
            sign_out,
            add_task,
            hide,
            prompt_selection
        ])
        .run(tauri::generate_context!())
        .expect("marskal-desktop");
}

fn shortcut_label() -> &'static str {
    if cfg!(target_os = "macos") {
        "⌘⇧M"
    } else {
        "Ctrl+Shift+M"
    }
}

fn build_tray(app: &AppHandle) -> tauri::Result<()> {
    let open = MenuItem::with_id(
        app,
        "open",
        format!("Open  {}", shortcut_label()),
        true,
        None::<&str>,
    )?;
    let selection = MenuItem::with_id(
        app,
        "selection",
        "Allow reading the selection",
        true,
        None::<&str>,
    )?;
    let sign_out = MenuItem::with_id(app, "sign-out", "Sign out", true, None::<&str>)?;
    let quit = MenuItem::with_id(app, "quit", "Quit Marskal", true, None::<&str>)?;
    let menu = Menu::with_items(app, &[&open, &selection, &sign_out, &quit])?;

    let mut tray = TrayIconBuilder::new()
        .menu(&menu)
        .tooltip("Marskal")
        .on_menu_event(|app, event| match event.id.as_ref() {
            "open" => panel::open(app),
            "selection" => context::prompt_selection(),
            "sign-out" => {
                let app = app.clone();
                std::thread::spawn(move || sign_out_current(&app));
            }
            "quit" => app.exit(0),
            _ => {}
        });

    #[cfg(target_os = "macos")]
    {
        // Black template of the mark. macOS tints it to match the menu bar.
        let icon = tauri::image::Image::from_bytes(include_bytes!("../icons/tray-template.png"))?;
        tray = tray.icon(icon).icon_as_template(true);
    }
    #[cfg(not(target_os = "macos"))]
    if let Some(icon) = app.default_window_icon() {
        tray = tray.icon(icon.clone());
    }

    tray.build(app)?;
    Ok(())
}

/// Runs `work` off the main thread. Tauri runs a synchronous command on the
/// main thread, and these block on the network or the keychain.
async fn blocking<T: Send + 'static>(work: impl FnOnce() -> T + Send + 'static) -> T {
    tauri::async_runtime::spawn_blocking(work)
        .await
        .expect("a blocking command panicked")
}

/// Stops a sign-in still waiting for approval, then signs out. Blocks.
fn sign_out_current(app: &AppHandle) {
    if let Some(cancel) = app
        .state::<AppState>()
        .sign_in_cancel
        .lock()
        .expect("lock")
        .take()
    {
        cancel.store(true, Ordering::Relaxed);
    }
    if let Some(server) = config::default_server() {
        auth::sign_out(&server);
    }
    let _ = app.emit("signed-out", ());
}

#[tauri::command]
async fn session(app: AppHandle) -> Session {
    blocking(move || {
        let server = config::default_server().unwrap_or_default();
        let signed_in = !server.is_empty() && auth::signed_in(&server);
        Session {
            signed_in,
            server,
            shortcut: shortcut_label().to_string(),
            shortcut_error: app
                .state::<AppState>()
                .shortcut_error
                .lock()
                .expect("lock")
                .clone(),
            selection_hint: selection_hint(),
        }
    })
    .await
}

fn selection_hint() -> Option<String> {
    if context::selection_allowed() {
        None
    } else {
        Some(
            "Marskal can include the selected text once it is allowed under Privacy & Security → Accessibility."
                .to_string(),
        )
    }
}

#[tauri::command]
fn current_draft() -> Option<capture::Draft> {
    panel::latest()
}

#[tauri::command]
async fn begin_sign_in(app: AppHandle, server: String) -> Result<SignInStarted, String> {
    blocking(move || start_sign_in(app, server)).await
}

fn start_sign_in(app: AppHandle, server: String) -> Result<SignInStarted, String> {
    let server = config::normalize_server(&server)?;
    if let Some(fixed) = config::env_server()
        && fixed != server
    {
        return Err(format!(
            "MARSKAL_SERVER is set to {fixed}, so Marskal signs in there."
        ));
    }
    let api = Api::new(&server);
    let device = api
        .device_code()
        .map_err(|e| format!("Could not start signing in: {e}"))?;

    let link = device
        .verification_uri_complete
        .clone()
        .unwrap_or_else(|| device.verification_uri.clone());
    let _ = app.opener().open_url(link, None::<&str>);

    let cancel = Arc::new(AtomicBool::new(false));
    if let Some(previous) = app
        .state::<AppState>()
        .sign_in_cancel
        .lock()
        .expect("lock")
        .replace(cancel.clone())
    {
        previous.store(true, Ordering::Relaxed);
    }

    let device_code = device.device_code.clone();
    let interval = device.interval.max(1);
    let expires_in = device.expires_in;
    std::thread::spawn(move || {
        poll_sign_in(app, api, server, device_code, interval, expires_in, cancel)
    });

    Ok(SignInStarted {
        user_code: device.user_code,
        verification_uri: device.verification_uri,
    })
}

fn poll_sign_in(
    app: AppHandle,
    api: Api,
    server: String,
    device_code: String,
    mut interval: u64,
    expires_in: u64,
    cancel: Arc<AtomicBool>,
) {
    let deadline = jiff::Timestamp::now().as_second() + expires_in as i64;
    loop {
        std::thread::sleep(std::time::Duration::from_secs(interval));
        if cancel.load(Ordering::Relaxed) {
            return;
        }
        match api.poll_token(&device_code) {
            Ok(response) => {
                let tokens = auth::Tokens::from_response(response);
                if let Err(error) = TokenStore::new(&server).save(&tokens) {
                    let _ = app.emit("sign-in-failed", error);
                    return;
                }
                config::remember_server(&server);
                let _ = app.emit("signed-in", ());
                return;
            }
            Err(api::ApiError::OAuth(code)) => match code.as_str() {
                "authorization_pending" => {}
                "slow_down" => interval += 5,
                "access_denied" => {
                    let _ = app.emit("sign-in-failed", "Sign-in was denied.".to_string());
                    return;
                }
                "expired_token" => {
                    let _ = app.emit("sign-in-failed", "The code expired. Try again.".to_string());
                    return;
                }
                other => {
                    let _ = app.emit("sign-in-failed", format!("Sign-in failed: {other}"));
                    return;
                }
            },
            Err(error) => {
                let _ = app.emit("sign-in-failed", format!("Sign-in failed: {error}"));
                return;
            }
        }
        if jiff::Timestamp::now().as_second() > deadline {
            let _ = app.emit("sign-in-failed", "The code expired. Try again.".to_string());
            return;
        }
    }
}

#[tauri::command]
async fn sign_out(app: AppHandle) {
    blocking(move || sign_out_current(&app)).await
}

#[tauri::command]
async fn add_task(
    app: AppHandle,
    title: String,
    notes: String,
    url: String,
    source: String,
) -> Result<(), String> {
    blocking(move || {
        let fields = capture::task_fields(&title, &notes, &url, &source)?;
        let state = app.state::<AppState>();
        let ids = {
            let mut pending = state.pending.lock().expect("lock");
            match pending.as_ref() {
                Some((sent, ids)) if *sent == fields => *ids,
                _ => {
                    let ids = CommandIds::new();
                    *pending = Some((fields.clone(), ids));
                    ids
                }
            }
        };
        push_task(&fields, ids)?;
        let mut pending = state.pending.lock().expect("lock");
        if pending.as_ref().is_some_and(|(_, sent)| *sent == ids) {
            *pending = None;
        }
        Ok(())
    })
    .await
}

fn push_task(fields: &TaskFields, ids: CommandIds) -> Result<(), String> {
    let server = config::default_server().ok_or_else(|| "Sign in first.".to_string())?;
    let api = Api::new(&server);
    let store = TokenStore::new(&server);
    let mut token = store.access_token(&api, None)?;
    match api.add_task(&token, fields, ids) {
        Ok(()) => Ok(()),
        Err(api::ApiError::Unauthorized) => {
            token = store.access_token(&api, Some(&token))?;
            api.add_task(&token, fields, ids).map_err(|e| e.to_string())
        }
        Err(error) => Err(error.to_string()),
    }
}

#[tauri::command]
fn hide(app: AppHandle) {
    panel::hide(&app);
}

#[tauri::command]
fn prompt_selection() {
    context::prompt_selection();
}
