//! A snapshot of the frontmost app, taken before the panel is shown
//! (ADR 0036). The clipboard is read on every platform. The frontmost app,
//! its window title, and the selection are read on macOS. Windows UI
//! Automation and Linux AT-SPI are not built yet.

use crate::capture::Snapshot;

pub fn snapshot() -> Snapshot {
    let mut snapshot = platform();
    if snapshot.clipboard.is_none() {
        snapshot.clipboard = clipboard_text();
    }
    snapshot
}

/// Whether the selection can be read. Only macOS asks for a grant.
pub fn selection_allowed() -> bool {
    #[cfg(target_os = "macos")]
    return macos::trusted();
    #[cfg(not(target_os = "macos"))]
    true
}

/// Ask the system to let the user grant Accessibility. macOS only; elsewhere
/// there is nothing to ask.
pub fn prompt_selection() {
    #[cfg(target_os = "macos")]
    macos::prompt();
}

fn clipboard_text() -> Option<String> {
    let mut clipboard = arboard::Clipboard::new().ok()?;
    let text = clipboard.get_text().ok()?;
    let text = text.trim();
    if text.is_empty() {
        None
    } else {
        Some(text.to_string())
    }
}

#[cfg(target_os = "macos")]
fn platform() -> Snapshot {
    macos::snapshot()
}

#[cfg(not(target_os = "macos"))]
fn platform() -> Snapshot {
    Snapshot::default()
}

#[cfg(target_os = "macos")]
mod macos {
    // The `objc` 0.2 macros probe a cfg this crate does not declare, and
    // `cocoa` 0.26 is deprecated in favor of `objc2`. Both are the bridge
    // this snapshot uses.
    #![allow(unexpected_cfgs, deprecated)]

    use std::ffi::CStr;

    use cocoa::base::id;
    use core_foundation::base::{CFType, CFTypeRef, TCFType};
    use core_foundation::boolean::CFBoolean;
    use core_foundation::dictionary::{CFDictionary, CFDictionaryRef};
    use core_foundation::string::{CFString, CFStringRef};
    use objc::{class, msg_send, sel, sel_impl};

    use crate::capture::Snapshot;

    #[link(name = "ApplicationServices", kind = "framework")]
    unsafe extern "C" {
        fn AXIsProcessTrusted() -> u8;
        fn AXIsProcessTrustedWithOptions(options: CFDictionaryRef) -> u8;
        fn AXUIElementCreateSystemWide() -> CFTypeRef;
        fn AXUIElementCopyAttributeValue(
            element: CFTypeRef,
            attribute: CFStringRef,
            value: *mut CFTypeRef,
        ) -> i32;
        static kAXTrustedCheckOptionPrompt: CFStringRef;
    }

    /// The attribute names are `CFSTR` macros in the headers, not exported
    /// symbols, so they are built here. The values are the ones in
    /// `AXAttributeConstants.h`.
    fn attribute(name: &'static str) -> CFString {
        CFString::from_static_string(name)
    }

    pub fn snapshot() -> Snapshot {
        let mut snapshot = frontmost_app();
        if unsafe { AXIsProcessTrusted() } == 0 {
            return snapshot;
        }

        let system = unsafe { AXUIElementCreateSystemWide() };
        if system.is_null() {
            return snapshot;
        }
        let system = unsafe { CFType::wrap_under_create_rule(system) };
        let focused_app = attribute("AXFocusedApplication");
        let Some(app) = copy_value(system.as_CFTypeRef(), focused_app.as_concrete_TypeRef()) else {
            return snapshot;
        };

        let focused_window = attribute("AXFocusedWindow");
        let title = attribute("AXTitle");
        snapshot.window_title =
            copy_value(app.as_CFTypeRef(), focused_window.as_concrete_TypeRef())
                .and_then(|window| ax_string(window.as_CFTypeRef(), title.as_concrete_TypeRef()));

        let focused_element = attribute("AXFocusedUIElement");
        let selected = attribute("AXSelectedText");
        snapshot.selected_text =
            copy_value(app.as_CFTypeRef(), focused_element.as_concrete_TypeRef()).and_then(
                |element| ax_string(element.as_CFTypeRef(), selected.as_concrete_TypeRef()),
            );
        snapshot
    }

    pub fn trusted() -> bool {
        unsafe { AXIsProcessTrusted() != 0 }
    }

    pub fn prompt() {
        let key = unsafe { CFString::wrap_under_get_rule(kAXTrustedCheckOptionPrompt) };
        let value = CFBoolean::true_value();
        let pairs = [(key.as_CFType(), value.as_CFType())];
        let dict = CFDictionary::from_CFType_pairs(&pairs);
        unsafe { AXIsProcessTrustedWithOptions(dict.as_concrete_TypeRef()) };
    }

    /// The frontmost app's name, from `NSWorkspace`, which needs no extra
    /// permission. Skipped when that app is this process.
    fn frontmost_app() -> Snapshot {
        unsafe {
            let workspace: id = msg_send![class!(NSWorkspace), sharedWorkspace];
            let app: id = msg_send![workspace, frontmostApplication];
            if app.is_null() {
                return Snapshot::default();
            }
            let pid: i32 = msg_send![app, processIdentifier];
            if pid as u32 == std::process::id() {
                return Snapshot::default();
            }
            Snapshot {
                app_name: ns_string(msg_send![app, localizedName]),
                ..Snapshot::default()
            }
        }
    }

    fn ns_string(value: id) -> Option<String> {
        if value.is_null() {
            return None;
        }
        let utf8: *const i8 = unsafe { msg_send![value, UTF8String] };
        if utf8.is_null() {
            return None;
        }
        let text = unsafe { CStr::from_ptr(utf8) }
            .to_string_lossy()
            .trim()
            .to_string();
        if text.is_empty() { None } else { Some(text) }
    }

    fn copy_value(element: CFTypeRef, attribute: CFStringRef) -> Option<CFType> {
        let mut value: CFTypeRef = std::ptr::null();
        let err = unsafe { AXUIElementCopyAttributeValue(element, attribute, &mut value) };
        if err != 0 || value.is_null() {
            None
        } else {
            Some(unsafe { CFType::wrap_under_create_rule(value) })
        }
    }

    fn ax_string(element: CFTypeRef, attribute: CFStringRef) -> Option<String> {
        let value = copy_value(element, attribute)?;
        let text = value.downcast::<CFString>()?.to_string();
        let text = text.trim();
        if text.is_empty() {
            None
        } else {
            Some(text.to_string())
        }
    }
}
