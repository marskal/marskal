fn main() {
    // `allow-<command>` exists only for names listed here. A capability cannot
    // grant a command this build has not been told about.
    let attributes =
        tauri_build::Attributes::new().app_manifest(tauri_build::AppManifest::new().commands(&[
            "session",
            "current_draft",
            "begin_sign_in",
            "sign_out",
            "add_task",
            "hide",
            "prompt_selection",
        ]));
    if let Err(error) = tauri_build::try_build(attributes) {
        panic!("failed to run tauri-build: {error:#}");
    }
}
