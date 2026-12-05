// The repeat dialog's words, one literal t() call each, so ClientText finds
// them (ADR 0028). The English is MarskalWeb.RepeatPanel's.
import { nt, t } from "../../../lib/text"
import type { Anchor, DayKind, RepeatValue, Unit } from "./types"

export const repeatValues: RepeatValue[] = ["daily", "weekly", "monthly", "yearly", "hourly", "minutely", "after"]
export const units: Unit[] = ["minutes", "hours", "days", "weeks", "months", "years"]
export const dayKinds: DayKind[] = [
  "day",
  "monday",
  "tuesday",
  "wednesday",
  "thursday",
  "friday",
  "saturday",
  "sunday",
  "work_day",
  "weekend_day",
]

/** The frequency each kind of repeat is; after completion takes a unit. */
export const frequencyOf: Record<Exclude<RepeatValue, "after">, Unit> = {
  daily: "days",
  weekly: "weeks",
  monthly: "months",
  yearly: "years",
  hourly: "hours",
  minutely: "minutes",
}

export function repeatLabel(repeat: RepeatValue): string {
  switch (repeat) {
    case "daily":
      return t("daily")
    case "weekly":
      return t("weekly")
    case "monthly":
      return t("monthly")
    case "yearly":
      return t("yearly")
    case "hourly":
      return t("hourly")
    case "minutely":
      return t("by the minute")
    case "after":
      return t("after completion")
  }
}

/** "week" for one, "weeks" otherwise, as the interval in the field reads. */
export function unitWord(unit: Unit, interval: number | string | null): string {
  const one = interval === 1 || interval === "1"
  switch (unit) {
    case "minutes":
      return one ? t("minute") : t("minutes")
    case "hours":
      return one ? t("hour") : t("hours")
    case "days":
      return one ? t("day") : t("days")
    case "weeks":
      return one ? t("week") : t("weeks")
    case "months":
      return one ? t("month") : t("months")
    case "years":
      return one ? t("year") : t("years")
  }
}

export function weekdayName(day: number): string {
  return [t("Monday"), t("Tuesday"), t("Wednesday"), t("Thursday"), t("Friday"), t("Saturday"), t("Sunday")][day - 1]
}

export function monthName(month: number): string {
  return [
    t("January"),
    t("February"),
    t("March"),
    t("April"),
    t("May"),
    t("June"),
    t("July"),
    t("August"),
    t("September"),
    t("October"),
    t("November"),
    t("December"),
  ][month - 1]
}

export function kindName(kind: DayKind): string {
  switch (kind) {
    case "day":
      return t("day")
    case "work_day":
      return t("work day")
    case "weekend_day":
      return t("weekend day")
    default:
      return weekdayName(dayKinds.indexOf(kind))
  }
}

function duration(seconds: number): string {
  if (seconds < 3600) return nt("1 minute", "%{count} minutes", Math.max(Math.floor(seconds / 60), 1))
  if (seconds < 2 * 86_400) return nt("1 hour", "%{count} hours", Math.round(seconds / 3600))
  return nt("1 day", "%{count} days", Math.round(seconds / 86_400))
}

/** When it is usually done, against the date the rule moves. Within a minute is on time. */
export function lateness(anchor: Anchor, seconds: number): string {
  if (Math.abs(seconds) < 60) {
    switch (anchor) {
      case "due":
        return t("Usually done on time")
      case "planned":
        return t("Usually done at the planned time")
      case "defer":
        return t("Usually done as soon as it starts")
    }
  }

  const late = seconds > 0
  const b = { duration: duration(Math.abs(seconds)) }
  switch (anchor) {
    case "due":
      return late ? t("Usually done %{duration} late", b) : t("Usually done %{duration} early", b)
    case "planned":
      return late
        ? t("Usually done %{duration} after the planned time", b)
        : t("Usually done %{duration} before the planned time", b)
    case "defer":
      return late
        ? t("Usually done %{duration} after it starts", b)
        : t("Usually done %{duration} before it starts", b)
  }
}
