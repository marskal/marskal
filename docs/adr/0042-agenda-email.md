# 0042. Daily agenda email

## Status

Proposed

## Context

Marskal shows what is due and planned only when the user opens it. A
nudge that comes to them is missing. The smallest useful one is a daily
email of the day's agenda, as the Agenda view shows it (ADR 0006). Email
needs nothing new on the client side, and the app already sends account
email through Swoosh. Not everyone wants email, and an email that says
"nothing today" every day teaches people to ignore it.

## Decision

- The email is **opt-in**. Two preferences on `user_preferences`
  (ADR 0023): `agenda_email` (boolean, default off) and `agenda_email_at`
  (a time of day on a quarter hour, default 07:00, on the user's clock in
  their `timezone`). Both sync and are client-writable like the other
  preferences; the replica need not store them until a client shows them.
- It lists today's **Agenda**: tasks due today or earlier, and tasks
  planned today or earlier, that are still To-Do and available, with the
  dates they go by, own or inherited. A task both due and planned is
  listed once, under due. Deferred and unavailable tasks are left out, as
  in the view.
- **A day with nothing on it sends nothing.**
- Only confirmed accounts get it.
- **Delivery:** an Oban cron job runs each quarter hour and queues one
  job per user whose clock has passed their send time. That job is unique
  per user and local date, so each day sends at most once, and a later
  send time, a time zone change, or a server that was down catches up
  within the day without sending twice. Turning the email on after the
  send time sends today's agenda at the next run.
- The text is translated (ADR 0028) and its dates formatted in the user's
  locale (ADR 0027), so the email is written in the web layer
  (`MarskalWeb.AgendaEmail`); `Marskal.AgendaEmail` chooses who gets it
  and what it holds.
- It carries the header `X-Marskal-Email: agenda`, for mail filters.
- It is plain text, with links to the Agenda and to Settings, where it is
  turned off.

## Consequences

- Sending email is now a daily, per-user cost; production needs a mail
  adapter that copes with it (`MAILER_ADAPTER`).
- Later nudges (a due-soon reminder, a push notification to the iOS app,
  the weekly review) can reuse the schedule-then-unique-job pattern.
- There is no one-click unsubscribe (`List-Unsubscribe`) yet; the link
  goes to Settings, behind sign-in.
