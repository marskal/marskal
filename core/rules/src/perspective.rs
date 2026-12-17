//! Perspectives (ADR 0044): the rule that decides which tasks one shows,
//! and the id of a card's placement on its board.
//!
//! A rule is a small JSON expression over a task's read values. v1 has
//! one operator, `{"tag": id}`: the task's effective tags include that tag
//! or one below it. The server's `Marskal.Perspectives.Rule` reads the same
//! grammar; both run `core/fixtures/perspective_rules.json`.

use serde_json::Value;
use uuid::Uuid;

/// The namespace of placement ids, fixed by ADR 0044.
pub const PLACEMENT_NAMESPACE: Uuid = uuid::uuid!("a5c0ffee-0044-5000-8000-000000000044");

/// The largest rule, as JSON text, a perspective may hold.
pub const MAX_RULE_BYTES: usize = 4096;

/// The id of a card's placement on a perspective's board: v5 of the pair,
/// so two devices that move the same card offline write the same row.
pub fn placement_id(perspective_id: Uuid, task_id: Uuid) -> Uuid {
    let name = format!("{perspective_id}|{task_id}");
    Uuid::new_v5(&PLACEMENT_NAMESPACE, name.as_bytes())
}

/// A rule this version can read.
#[derive(Clone, Debug, PartialEq, Eq)]
pub enum Rule {
    /// The task's effective tags include this tag or one below it.
    Tag(Uuid),
}

/// Why a rule cannot be read.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum ParseError {
    /// An operator a later version knows. A client shows the perspective's
    /// name and asks for an update; it never guesses at the rule.
    UnknownOperator,
    /// Not a rule at all.
    InvalidRule,
    /// Past the size cap.
    TooLarge,
}

impl ParseError {
    /// The name the server gives the same error.
    pub fn as_str(self) -> &'static str {
        match self {
            ParseError::UnknownOperator => "unknown_operator",
            ParseError::InvalidRule => "invalid_rule",
            ParseError::TooLarge => "rule_too_large",
        }
    }
}

/// Reads a rule. One operator per object.
pub fn parse(rule: &Value) -> Result<Rule, ParseError> {
    if rule.to_string().len() > MAX_RULE_BYTES {
        return Err(ParseError::TooLarge);
    }

    let Value::Object(object) = rule else {
        return Err(ParseError::InvalidRule);
    };
    let mut entries = object.iter();
    let (Some((operator, argument)), None) = (entries.next(), entries.next()) else {
        return Err(ParseError::InvalidRule);
    };

    match operator.as_str() {
        "tag" => argument
            .as_str()
            .and_then(|id| Uuid::parse_str(id).ok())
            .map(Rule::Tag)
            .ok_or(ParseError::InvalidRule),
        _ => Err(ParseError::UnknownOperator),
    }
}

/// The user's tags, as a rule needs them.
pub trait Tags {
    /// The live tag `id` stands for: itself, or the one it was merged
    /// into. `None` for a tag that is gone.
    fn resolve(&self, id: Uuid) -> Option<Uuid>;

    /// Whether the live tag `id` is `ancestor` or below it.
    fn within(&self, id: Uuid, ancestor: Uuid) -> bool;
}

/// What a rule reads of a task.
#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct Values {
    /// Its own tags and its project's (ADR 0005), live ones.
    pub tag_ids: Vec<Uuid>,
}

/// Whether a task matches. A tag that is gone matches nothing.
pub fn matches(rule: &Rule, task: &Values, tags: &impl Tags) -> bool {
    match rule {
        Rule::Tag(id) => match tags.resolve(*id) {
            Some(id) => task.tag_ids.iter().any(|tag| tags.within(*tag, id)),
            None => false,
        },
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use serde_json::json;

    #[test]
    fn upper_case_ids_read_as_the_same_tag() {
        let id = "0193A0A0-0000-7000-8000-000000000001";
        assert_eq!(
            parse(&json!({ "tag": id })),
            Ok(Rule::Tag(Uuid::parse_str(id).unwrap()))
        );
    }

    #[test]
    fn a_rule_past_4_kib_is_too_large() {
        let big = "x".repeat(MAX_RULE_BYTES);
        assert_eq!(parse(&json!({ "tag": big })), Err(ParseError::TooLarge));
    }
}
