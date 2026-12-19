//! Showing the panel that was created at startup. The hotkey never creates
//! a webview. On macOS the window is an `NSPanel` that can take the keyboard
//! without activating the app, and the snapshot is taken before it is shown.

use std::sync::Mutex;

use tauri::{AppHandle, Emitter, Manager, PhysicalPosition, WebviewWindow};

use crate::capture::{self, Draft};
use crate::context;

static LATEST: Mutex<Option<Draft>> = Mutex::new(None);

/// The draft from the last time the panel was opened, if the page missed the event.
pub fn latest() -> Option<Draft> {
    LATEST.lock().expect("draft").clone()
}

pub fn open(app: &AppHandle) {
    on_main(app, false);
}

pub fn toggle(app: &AppHandle) {
    on_main(app, true);
}

pub fn hide(app: &AppHandle) {
    let app = app.clone();
    let _ = app.clone().run_on_main_thread(move || {
        if let Some(window) = app.get_webview_window("panel") {
            conceal(&window);
        }
    });
}

fn on_main(app: &AppHandle, toggle_if_visible: bool) {
    let app = app.clone();
    let _ = app.clone().run_on_main_thread(move || {
        let Some(window) = app.get_webview_window("panel") else {
            return;
        };
        if toggle_if_visible && window.is_visible().unwrap_or(false) {
            conceal(&window);
            return;
        }
        // Read the other app before this window is ordered front.
        let draft = capture::draft(&context::snapshot());
        *LATEST.lock().expect("draft") = Some(draft.clone());
        place(&window);
        reveal(&window);
        let _ = window.emit("draft", &draft);
    });
}

fn place(window: &WebviewWindow) {
    let Ok(cursor) = window.cursor_position() else {
        return;
    };
    let Ok(monitors) = window.available_monitors() else {
        return;
    };
    let Some(monitor) = monitors.into_iter().find(|monitor| {
        let origin = monitor.position();
        let size = monitor.size();
        cursor.x >= origin.x as f64
            && cursor.x < origin.x as f64 + size.width as f64
            && cursor.y >= origin.y as f64
            && cursor.y < origin.y as f64 + size.height as f64
    }) else {
        return;
    };

    let Ok(outer) = window.outer_size() else {
        return;
    };
    let origin = monitor.position();
    let size = monitor.size();
    let x = origin.x + (size.width as i32 - outer.width as i32) / 2;
    let y = origin.y + (size.height as i32 - outer.height as i32) / 3;
    let _ = window.set_position(PhysicalPosition::new(x, y));
}

fn reveal(window: &WebviewWindow) {
    let _ = window.show();
    let _ = window.set_focus();
    #[cfg(target_os = "macos")]
    macos::order_front(window);
}

fn conceal(window: &WebviewWindow) {
    #[cfg(target_os = "macos")]
    macos::order_out(window);
    let _ = window.hide();
}

/// Turn the panel into a non-activating `NSPanel`. Once, at startup.
pub fn install(window: &WebviewWindow) {
    #[cfg(target_os = "macos")]
    macos::install(window);
    #[cfg(not(target_os = "macos"))]
    let _ = window;
}

#[cfg(target_os = "macos")]
mod macos {
    // The `objc` 0.2 macros probe a cfg this crate does not declare, and
    // `cocoa` 0.26 is deprecated in favor of `objc2`. Both are the bridge
    // this window uses.
    #![allow(unexpected_cfgs, deprecated)]

    use cocoa::appkit::{NSWindow, NSWindowCollectionBehavior, NSWindowStyleMask};
    use cocoa::base::{BOOL, NO, YES, id, nil};
    use objc::declare::ClassDecl;
    use objc::runtime::{Class, Object, Sel};
    use objc::{class, msg_send, sel, sel_impl};
    use tauri::WebviewWindow;

    unsafe extern "C" {
        fn object_setClass(obj: id, cls: *const Class) -> *const Class;
    }

    const CLASS_NAME: &str = "MarskalCapturePanel";

    pub fn install(window: &WebviewWindow) {
        let Some(ns_window) = ns_window(window) else {
            return;
        };
        unsafe {
            object_setClass(ns_window, panel_class());

            // Borderless is 0. NonactivatingPanel is 1 << 7, and the cocoa
            // crate still uses the pre-10.12 names, which omit it. The flag
            // only means something once the window's class is an NSPanel.
            ns_window.setStyleMask_(NSWindowStyleMask::from_bits_truncate(1 << 7));
            ns_window.setCollectionBehavior_(
                NSWindowCollectionBehavior::NSWindowCollectionBehaviorCanJoinAllSpaces
                    | NSWindowCollectionBehavior::NSWindowCollectionBehaviorFullScreenAuxiliary,
            );

            // NSFloatingWindowLevel. Above normal windows, under the menu bar's own UI.
            let _: () = msg_send![ns_window, setLevel: 3_i64];
            let _: () = msg_send![ns_window, setFloatingPanel: YES];
            let _: () = msg_send![ns_window, setHidesOnDeactivate: NO];
            let _: () = msg_send![ns_window, setBecomesKeyOnlyIfNeeded: NO];
            let _: () = msg_send![ns_window, setWorksWhenModal: YES];
            // An NSPanel releases itself on close. This window belongs to Tauri.
            let _: () = msg_send![ns_window, setReleasedWhenClosed: NO];
            let _: () = msg_send![ns_window, setOpaque: NO];
            let _: () = msg_send![ns_window, setHasShadow: YES];
        }
    }

    pub fn order_front(window: &WebviewWindow) {
        let Some(ns_window) = ns_window(window) else {
            return;
        };
        unsafe {
            let _: () = msg_send![ns_window, orderFrontRegardless];
            let _: () = msg_send![ns_window, makeKeyWindow];
        }
    }

    pub fn order_out(window: &WebviewWindow) {
        let Some(ns_window) = ns_window(window) else {
            return;
        };
        unsafe {
            let _: () = msg_send![ns_window, orderOut: nil];
        }
    }

    fn ns_window(window: &WebviewWindow) -> Option<id> {
        window.ns_window().ok().map(|ptr| ptr as id)
    }

    fn panel_class() -> *const Class {
        unsafe {
            if let Some(class) = Class::get(CLASS_NAME) {
                return class;
            }
            let mut decl = ClassDecl::new(CLASS_NAME, class!(NSPanel))
                .expect("MarskalCapturePanel can be registered");
            decl.add_method(
                sel!(canBecomeKeyWindow),
                can_become_key_window as extern "C" fn(&Object, Sel) -> BOOL,
            );
            decl.register()
        }
    }

    /// A borderless panel cannot become key unless it says so. It has to,
    /// or the title field never receives typing. The non-activating style
    /// keeps the app from becoming the frontmost one.
    extern "C" fn can_become_key_window(_: &Object, _: Sel) -> BOOL {
        YES
    }
}
