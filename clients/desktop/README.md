# Marskal for the desktop

A resident capture panel (ADR 0036). It stays running, and a global hotkey
shows the window it created at startup. Each capture is one inbox task.
The app does not link `core/replica` and does not pull.

```sh
devenv shell
cargo tauri dev
```

Run that from `clients/desktop`. The shell sets `MARSKAL_SERVER` to the
local web app, http://marskal.localhost:8275 (`devenv up` in `web/`). The
OAuth client is `marskal-desktop`. A `devenv up` started before that client
existed needs its Hydra process restarted so the client is registered.

The hotkey is **⌘⇧M** on macOS and **Ctrl+Shift+M** elsewhere. Press it
again to dismiss the panel. The menu-bar icon opens it when the shortcut
is taken by another app.

Sign in from the panel. The grant is separate from the terminal client's.
On macOS, selected text and the window title need Accessibility
(Privacy & Security → Accessibility), granted to the bundled app. The
frontmost app's name needs no extra permission. The clipboard prefills
the panel only when nothing is selected.

Windows UI Automation, Linux AT-SPI, and the Wayland shortcut portal are
not built yet. On those platforms the panel still opens, and the clipboard
can prefill it.
