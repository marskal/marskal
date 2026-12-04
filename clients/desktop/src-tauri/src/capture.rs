//! The inbox task a snapshot becomes (ADR 0036). Pure: no window, no
//! network. The server remains the authority on the field limits.

use serde::Serialize;

pub const TITLE_MAX: usize = 500;
pub const NOTES_MAX: usize = 32_768;
pub const URL_MAX: usize = 2048;

/// What the platform could read before the panel was shown.
#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct Snapshot {
    pub app_name: Option<String>,
    pub window_title: Option<String>,
    /// Text selected in the frontmost app.
    pub selected_text: Option<String>,
    /// The clipboard, a separate signal from the selection.
    pub clipboard: Option<String>,
}

/// What the panel shows. `notes` is the body only; the source line is added
/// when the task is saved.
#[derive(Clone, Debug, PartialEq, Eq, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct Draft {
    pub title: String,
    pub notes: String,
    pub url: String,
    pub source: String,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct TaskFields {
    pub title: String,
    pub notes: String,
    pub url: Option<String>,
}

pub fn draft(snapshot: &Snapshot) -> Draft {
    let source = source_line(snapshot);
    let text = nonempty(&snapshot.selected_text)
        .or_else(|| nonempty(&snapshot.clipboard))
        .unwrap_or_default();

    if let Some(url) = whole_url(&text) {
        return Draft {
            title: String::new(),
            notes: String::new(),
            url,
            source,
        };
    }

    if one_line(&text) && text.chars().count() <= TITLE_MAX {
        Draft {
            title: collapse(&text),
            notes: String::new(),
            url: String::new(),
            source,
        }
    } else {
        Draft {
            title: String::new(),
            notes: clip(text.trim(), NOTES_MAX),
            url: String::new(),
            source,
        }
    }
}

/// The fields to push, from what the panel submitted.
pub fn task_fields(
    title: &str,
    notes: &str,
    url: &str,
    source: &str,
) -> Result<TaskFields, String> {
    let title = collapse(title);
    if title.is_empty() {
        return Err("Give the task a title.".to_string());
    }
    if title.chars().count() > TITLE_MAX {
        return Err(format!("The title can be at most {TITLE_MAX} characters."));
    }

    let url = match url.trim() {
        "" => None,
        url => Some(check_url(url)?),
    };

    Ok(TaskFields {
        title,
        notes: saved_notes(notes, source),
        url,
    })
}

fn saved_notes(notes: &str, source: &str) -> String {
    let notes = notes.trim();
    let source = source.trim();
    match (notes, source) {
        ("", "") => String::new(),
        (notes, "") => clip(notes, NOTES_MAX),
        ("", source) => clip(source, NOTES_MAX),
        (notes, source) => {
            let suffix = format!("\n\n{source}");
            let room = NOTES_MAX.saturating_sub(suffix.chars().count());
            format!("{}{suffix}", clip(notes, room))
        }
    }
}

fn source_line(snapshot: &Snapshot) -> String {
    match (
        nonempty(&snapshot.app_name),
        nonempty(&snapshot.window_title),
    ) {
        (Some(app), Some(window)) if app != window => format!("{app} — {window}"),
        (Some(app), _) => app,
        (_, Some(window)) => window,
        _ => String::new(),
    }
}

/// A selection that is only an address. `check_url` accepts any scheme, so
/// this also wants `//` after it, or a scheme that never has one, so that
/// `TODO:refactor` or `localhost:8080` stays a title.
fn whole_url(text: &str) -> Option<String> {
    let text = text.trim();
    if text.is_empty() || !one_line(text) {
        return None;
    }
    let (scheme, rest) = text.split_once(':')?;
    let addressed =
        rest.starts_with("//") || matches!(scheme.to_ascii_lowercase().as_str(), "mailto" | "tel");
    if !addressed {
        return None;
    }
    check_url(text).ok()
}

fn check_url(url: &str) -> Result<String, String> {
    if url.chars().count() > URL_MAX {
        return Err("The URL is too long.".to_string());
    }
    let Some((scheme, rest)) = url.split_once(':') else {
        return Err("The URL must be a full address, like https://marskal.example.".to_string());
    };
    let mut scheme_chars = scheme.chars();
    let Some(first) = scheme_chars.next() else {
        return Err("The URL must be a full address, like https://marskal.example.".to_string());
    };
    let scheme_ok = first.is_ascii_alphabetic()
        && scheme_chars.all(|c| c.is_ascii_alphanumeric() || matches!(c, '+' | '.' | '-'));
    let rest_ok = !rest.is_empty() && rest.chars().all(|c| !c.is_whitespace());
    if !scheme_ok || !rest_ok {
        return Err("The URL must be a full address, like https://marskal.example.".to_string());
    }
    if matches!(
        scheme.to_ascii_lowercase().as_str(),
        "javascript" | "data" | "vbscript"
    ) {
        return Err("That URL scheme is not allowed.".to_string());
    }
    Ok(url.to_string())
}

fn nonempty(value: &Option<String>) -> Option<String> {
    value
        .as_deref()
        .map(str::trim)
        .filter(|text| !text.is_empty())
        .map(str::to_string)
}

fn one_line(text: &str) -> bool {
    !text.contains(['\n', '\r'])
}

fn collapse(text: &str) -> String {
    text.split_whitespace().collect::<Vec<_>>().join(" ")
}

fn clip(text: &str, max: usize) -> String {
    if text.chars().count() <= max {
        text.to_string()
    } else {
        text.chars().take(max).collect()
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn snap(selected: &str) -> Snapshot {
        Snapshot {
            app_name: Some("TextEdit".into()),
            window_title: Some("Notes".into()),
            selected_text: Some(selected.into()),
            clipboard: Some("from the clipboard".into()),
        }
    }

    #[test]
    fn a_short_line_becomes_the_title() {
        let draft = draft(&snap("Buy milk"));
        assert_eq!(draft.title, "Buy milk");
        assert_eq!(draft.notes, "");
        assert_eq!(draft.url, "");
        assert_eq!(draft.source, "TextEdit — Notes");
    }

    #[test]
    fn the_selection_wins_over_the_clipboard() {
        let draft = draft(&snap("the selection"));
        assert_eq!(draft.title, "the selection");
    }

    #[test]
    fn the_clipboard_fills_in_when_nothing_is_selected() {
        let draft = draft(&Snapshot {
            clipboard: Some("  copied text  ".into()),
            ..Snapshot::default()
        });
        assert_eq!(draft.title, "copied text");
        assert_eq!(draft.source, "");
    }

    #[test]
    fn several_lines_go_to_the_notes() {
        let draft = draft(&snap("First line\nSecond line"));
        assert_eq!(draft.title, "");
        assert_eq!(draft.notes, "First line\nSecond line");
    }

    #[test]
    fn a_line_past_the_title_limit_goes_to_the_notes() {
        let long = "a".repeat(TITLE_MAX + 1);
        let draft = draft(&snap(&long));
        assert_eq!(draft.title, "");
        assert_eq!(draft.notes.chars().count(), TITLE_MAX + 1);
    }

    #[test]
    fn a_word_and_a_colon_is_a_title_not_a_url() {
        for text in ["TODO:refactor", "Re:budget", "localhost:8080"] {
            let draft = draft(&snap(text));
            assert_eq!(draft.url, "", "{text}");
            assert_eq!(draft.title, text);
        }
        assert_eq!(
            draft(&snap("mailto:kvp@marskal.example")).url,
            "mailto:kvp@marskal.example"
        );
    }

    #[test]
    fn a_url_on_its_own_fills_the_url() {
        let draft = draft(&snap("https://marskal.example/inbox"));
        assert_eq!(draft.url, "https://marskal.example/inbox");
        assert_eq!(draft.title, "");
    }

    #[test]
    fn a_refused_scheme_stays_text() {
        let draft = draft(&snap("javascript:alert(1)"));
        assert_eq!(draft.title, "javascript:alert(1)");
        assert_eq!(draft.url, "");
    }

    #[test]
    fn saving_appends_the_source_and_checks_the_url() {
        let fields = task_fields("Milk", "oat", "https://shop.example", "Safari — Shop").unwrap();
        assert_eq!(fields.title, "Milk");
        assert_eq!(fields.notes, "oat\n\nSafari — Shop");
        assert_eq!(fields.url.as_deref(), Some("https://shop.example"));
    }

    #[test]
    fn a_blank_title_is_refused() {
        assert!(task_fields("   ", "", "", "").is_err());
    }

    #[test]
    fn a_bad_url_is_refused() {
        assert!(task_fields("Milk", "", "not a url", "").is_err());
        assert!(task_fields("Milk", "", "data:text/plain,hi", "").is_err());
    }
}
