# Interface text

How the words in Marskal should sound: labels, hints, messages, emails.
ADR 0028 covers the mechanics (Gettext, whole sentences, placeholders);
this covers the voice.

Marskal is for anyone who wants to keep track of their tasks, not only
people who live in a terminal. Write so a reader who has never seen the
code, or another task manager, understands the sentence on first read.

## Voice

- **Friendly and complete.** Write full sentences that a person would
  say out loud. Keep the articles, the verbs and the subject.
  Brevity is good, but not when it costs clarity.
- **Say what the thing is.** Name the setting, the item or the action
  instead of pointing at it with "this", "it" or "here". A hint is often
  read before, or without, the label beside it.
- **Use everyday software words.** "Default", "customize", "settings",
  "pane", "button" are words people know. Don't paraphrase them away
  into something vaguer ("take this", "is there").
- **Name the place in the interface.** "in the inspector pane", "in
  Settings", "in the sidebar", so people know where to look.
- **Explain why, when it helps.** If something can't be done, say what
  stands in the way and, if there is one, what to do instead.
- **Answer what the reader wonders, not every edge case.** A hint is
  for the question someone has at that moment ("will this change my
  existing tasks?"). Rules that apply only in rare combinations belong in
  documentation, not in the hint.
- **No blame, no drama.** Not "Invalid input!"; say what is expected.
- **Product words stay consistent.** Use the UI vocabulary from
  AGENTS.md (Inbox, Defer, Planned, Due, Repeat, Done, Dropped). Don't
  invent synonyms, and don't swap in the code's words (occurrence,
  series) where the UI says Repeat.

A label may be a noun phrase ("Default review interval"). A hint, a
message or an email is sentences.

## Examples

| Instead of | Write |
|---|---|
| Projects you make from now on take this. Each project can have its own in its inspector. | Default review interval for new projects. You can change it for each project in the inspector pane. |
| Repeats every few weeks keep the day they were made with. | Changing this doesn't affect repeats you've already set up. |
| A tag with that name is already there. | There is already a tag with that name in that place, so this tag can't be moved there. |

## Before you write

Read the string back as someone new to the app. If you have to know
how Marskal works inside to understand it, rewrite it.
