# 0036. Desktop capture widget

## Status

Accepted

`clients/desktop` is the capture widget. The panel, the hotkey, sign-in,
and the inbox push are in place. Reading another app is implemented on
macOS: the frontmost app's name, and, with Accessibility, its window title
and the selection. Windows UI Automation, Linux AT-SPI, and the Wayland
GlobalShortcuts portal are not built yet. Those platforms still open the
panel, and the clipboard can prefill it.

## Context

Capture on the desktop today is the browser extension
([ADR 0035](0035-browser-extension.md)) and the Thunderbird extension
([ADR 0024](0024-thunderbird-extension.md)). Both read the thing the user is
looking at because they run inside that app. A page or a message that is not
open in one of those stays a copy-and-paste into the inbox.

A system capture widget is the other shape: a resident process, a global
hotkey, a small panel, and whatever the operating system will say about the
app that was frontmost. The webview cannot see that other app. The process
that owns the hotkey can, through the APIs the OS still allows.

The same OS walls apply to every toolkit. Wayland does not hand one client
another client's selection. An elevated Windows process is invisible to UI
Automation from a normal-integrity process. Secure input and password fields
expose no text. Screen Recording on macOS is a separate, heavier permission
than reading the focused control.

ADR 0018 already names `clients/desktop` as a later shell and says a Rust
shell links `core/replica` in-process. It does not choose a toolkit, and it
does not describe capture from other apps.

## Decision

### Shell

A Tauri 2 app in **`clients/desktop`**, with its own `devenv.nix`. No root
Cargo workspace (ADR 0015).

The Rust side owns the hotkey, the context snapshot, and the window
behavior. The webview draws the panel. Context is read in the hotkey
handler, before the panel is shown or focused.

It starts **capture-only**, as the Thunderbird and browser extensions do. It
does not link `core/replica`. It signs in as ADR 0021 describes, with its own
public Hydra client **`marskal-desktop`**, the device and refresh grants, and
scopes **`offline_access sync:write`**. Each capture is one inbox task
(`inbox = true`, ADR 0017), pushed through ADR 0019.

The same program is the desktop shell of ADR 0018 once it shows or edits
tasks. It then links `core/replica` in-process and adds `sync:read`. There is
no second desktop stack.

### What a capture carries

The panel's title is editable. One task:

| Field | From |
|-------|------|
| `title` | The selected text when it is short enough to be a title, otherwise a blank field the user fills. At most 500 characters |
| `notes` | The selected text when it is longer, then the frontmost app's name and window title when the OS returned them |
| `url` | Only a URL the snapshot actually produced, checked as in [ADR 0022](0022-task-and-project-url.md). A page's address stays the browser extension's job |

An empty context is an empty field. The capture still works.

The clipboard may prefill the panel. It is a separate signal from the
selection: the user may have copied something else earlier.

### Hotkey

- **macOS and Windows:** register one combo. Registration that loses to
  another app fails visibly, and the panel can still be opened from the tray.
- **X11:** the same registration.
- **Wayland:** the XDG GlobalShortcuts portal. The app declares the action;
  the desktop, or the user, binds the key. Do not read `/dev/input`.

A registered combo is the whole keyboard integration. No global key monitor.

### Context, by platform

| Signal | macOS | Windows | Linux |
|--------|-------|---------|-------|
| Frontmost app | `NSWorkspace` | `GetForegroundWindow` | X11 `_NET_ACTIVE_WINDOW`. Wayland only when AT-SPI or the compositor exposes it |
| Window title | Accessibility | UI Automation | AT-SPI, when the toolkit exposes it |
| Selected text | Accessibility (`AXSelectedText`) | UI Automation | AT-SPI |

On macOS the build is a **notarized `.app` outside the App Sandbox**, so
the Accessibility grant is attached to a bundle the Privacy pane can name.
The Mac App Store build is out of scope. A grant made for a dev binary does
not apply to the release bundle.

Two macOS shortcuts are refused:

- **Screen Recording**, including `CGWindowListCopyWindowInfo`, to learn a
  window title. Accessibility is the title's API.
- **A synthetic copy** (Cmd-C or Ctrl-C posted into the other app) to steal
  a selection. It needs the other app to stay focused and it replaces the
  clipboard.

Do not drive a browser with Apple Events to scrape its address bar.

### The panel

The panel appears without activating the app, because activation drops the
other app's selection before it can be read.

- **macOS:** an `NSPanel` with the non-activating style, floating, shown
  across Spaces. An accessory activation policy, so there is no Dock icon,
  and a tray item. Tauri does not provide this window; the Rust side does,
  on the main thread.
- **Windows:** a tool window that does not activate until the user types.
- **Wayland:** an ordinary toplevel. A layer-shell overlay is out of scope.
  `always_on_top` is a hint the compositor may ignore.

### Beside the shell

A macOS Share extension, Quick Action, or Services item is a Swift app
extension inside the same `.app`, added when that entry point is wanted.
It does not replace the Tauri shell.

### Alternatives considered

- **Electron.** The same OS walls, a larger resident process, and a second
  language next to the Rust library.
- **AppKit, WinUI, or both, with no shared shell.** The same OS walls, and
  a separate UI per platform. The Rust engine would still need a home when
  the widget starts listing tasks.
- **A helper that listens to every keystroke.** Rejected. A registered
  hotkey covers the launch.

## Consequences

- The app lives in `clients/desktop`.
- ADR 0018's desktop toolkit is this one. `clients/desktop` stays the
  directory name.
- A later desktop client that shows or edits tasks is this program linking
  `core/replica`, not a new toolkit.
- The browser extension keeps page title, page URL, and the selection inside
  the page (ADR 0035). This widget does not reimplement that.
- Linux context, and the exact hotkey on Wayland, are best-effort. The panel
  still opens, and the user types the title.
- Strings the panel shows are chosen when the work starts. ADR 0028 covers
  the web app.
