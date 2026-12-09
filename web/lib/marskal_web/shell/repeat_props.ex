defmodule MarskalWeb.Shell.RepeatProps do
  @moduledoc """
  The repeat panel's props, for a task or project in the inspector
  (`MarskalWeb.Shell.InspectorProps` includes them under `repeat`), and
  the History dialog's (ADR 0007). Rendered by
  `assets/svelte/shell/inspector/RepeatPanel.svelte`, ported from
  `MarskalWeb.RepeatPanel`.

  The line says what the rule does and when it comes next: the summary
  and the dates are worked out here, on the user's zone clock, so the
  client shows them as they are. The rule dialog's draft is
  `MarskalWeb.Shell.RepeatDraft`.
  """

  alias Marskal.Accounts
  alias Marskal.Dates
  alias Marskal.Projects.Project
  alias Marskal.Recurrence
  alias Marskal.Recurrence.Series
  alias Marskal.Tasks.Task

  @weekday_names ~w(Monday Tuesday Wednesday Thursday Friday Saturday Sunday)
  @month_names ~w(January February March April May June July August September October November December)
  @kind_names %{
    day: "day",
    monday: "Monday",
    tuesday: "Tuesday",
    wednesday: "Wednesday",
    thursday: "Thursday",
    friday: "Friday",
    saturday: "Saturday",
    sunday: "Sunday",
    work_day: "work day",
    weekend_day: "weekend day"
  }
  @most_entries 100

  @doc """
  The repeat panel for `record` (a task or project), or nil when it has
  none to show (a record not saved yet).

  - `status`: `"none"` (it does not repeat), `"repeating"`, or `"deleted"`
    (it was in a series that no longer exists).
  - `paused`, `summary`, `upcoming` (day labels: the latest slot and the
    two after it), `previous_id` (the occurrence before this one), while
    repeating.
  """
  def build(_user, _kind, %{id: nil}), do: nil

  def build(user, kind, %schema{} = record) when schema in [Task, Project] do
    kind = kind_atom(kind)
    zone = Accounts.timezone(user)
    series = record.series_id && Recurrence.get_series(user, record.series_id)

    base = %{kind: Atom.to_string(kind), title: record.title}

    cond do
      record.series_id && series == nil ->
        Map.put(base, :status, "deleted")

      series ->
        previous = Recurrence.previous_occurrence(user, record)

        Map.merge(base, %{
          status: "repeating",
          series_id: series.id,
          paused: series.stopped_at != nil,
          summary: summary(series, zone),
          upcoming: Enum.map(upcoming(series, zone), &day_label(&1, zone)),
          previous_id: previous && previous.id
        })

      true ->
        Map.put(base, :status, "none")
    end
  end

  def build(_user, _kind, _record), do: nil

  @doc "`:task` or `:project`, from either spelling."
  def kind_atom(kind) when kind in [:task, "task"], do: :task
  def kind_atom(kind) when kind in [:project, "project"], do: :project

  defp upcoming(series, zone) do
    case Recurrence.latest_slot(series) do
      nil -> []
      latest -> [latest | Recurrence.upcoming(series, latest, zone, 2)]
    end
  end

  @doc """
  The History dialog for `series` (ADR 0007, Showing it): the numbers, and
  the entries newest first, at most #{@most_entries}. The client words
  them; the dates are labelled here.
  """
  def history(user, %Series{} = series, title) do
    zone = Accounts.timezone(user)
    history = Recurrence.history(user, series)

    %{
      title: title,
      anchor: Atom.to_string(series.anchor),
      strength: percent(history.strength),
      trend: history.trend,
      streak: history.streak,
      best_streak: history.best_streak,
      done: history.done,
      dropped: history.dropped,
      missed: history.missed,
      rate: history.rate && percent(history.rate),
      lateness: history.lateness,
      entries: history.entries |> Enum.take(@most_entries) |> Enum.map(&entry(&1, zone)),
      more: length(history.entries) > @most_entries
    }
  end

  defp entry({:occurrence, occurrence}, zone) do
    %{
      type: "occurrence",
      id: occurrence.id,
      state: Atom.to_string(occurrence.state),
      slot: day_label(occurrence.occurrence_for, zone),
      when: if(occurrence.state in [:done, :dropped], do: when_label(occurrence, zone))
    }
  end

  defp entry({:missed, slots}, zone) do
    %{
      type: "missed",
      count: length(slots),
      first: day_label(hd(slots), zone),
      last: day_label(List.last(slots), zone)
    }
  end

  defp entry({:paused, count}, _zone), do: %{type: "paused", count: count}

  # The time alone when it was resolved on its own day.
  defp when_label(%{resolved_at: nil}, _zone), do: nil

  defp when_label(%{resolved_at: at, occurrence_for: slot}, zone) do
    {date, time} = Dates.to_local(at, zone)

    if date == elem(Dates.to_local(slot, zone), 0),
      do: Marskal.DateFormat.time(time),
      else: MarskalWeb.DateFields.short(at, :resolved_at, zone)
  end

  defp percent(fraction), do: "#{round(fraction * 100)} %"

  ## Text

  @doc """
  The rule in a phrase, as the inspector line shows it: "Repeats weekly
  on Wed and Fri", "Repeats every 2 months on the 14th and the last day",
  "Repeats 1 week after completion".
  """
  def summary(%Series{mode: :on_completion} = series, _zone),
    do:
      "Repeats #{series.interval} #{unit_word(series.frequency, series.interval)} after completion"

  def summary(%Series{} = series, zone) do
    IO.iodata_to_binary(["Repeats ", every(series), days_text(series), end_text(series, zone)])
  end

  defp every(%Series{interval: 1, frequency: frequency}) do
    case frequency do
      :minutes -> "every minute"
      :hours -> "hourly"
      :days -> "daily"
      :weeks -> "weekly"
      :months -> "monthly"
      :years -> "yearly"
    end
  end

  defp every(%Series{interval: n, frequency: frequency}),
    do: "every #{n} #{unit_word(frequency, n)}"

  defp days_text(%Series{weekdays: [_ | _] = days, week_start: week_start}) do
    ordered = Enum.filter(week(week_start), &(&1 in days))
    [" on ", join_words(Enum.map(ordered, &String.slice(weekday_name(&1), 0, 3)))]
  end

  defp days_text(%Series{on_days: [_ | _]} = series) do
    [" on ", series |> Series.day_rules() |> Enum.map(&row_text/1) |> join_words()]
  end

  defp days_text(_series), do: []

  defp row_text({nil, day, :day}) when day < 0, do: "the #{ordinal_name(day)} day"
  defp row_text({nil, day, :day}), do: "the #{ordinal_name(day)}"
  defp row_text({nil, ordinal, kind}), do: "the #{ordinal_name(ordinal)} #{kind_name(kind)}"

  defp row_text({month, day, :day}) when day < 0,
    do: "the #{ordinal_name(day)} day of #{short_month(month)}"

  defp row_text({month, day, :day}), do: "#{day} #{short_month(month)}"

  defp row_text({month, ordinal, kind}),
    do: "the #{ordinal_name(ordinal)} #{kind_name(kind)} in #{short_month(month)}"

  defp end_text(%Series{end_count: count}, _zone) when is_integer(count),
    do: ", #{count} repetitions"

  defp end_text(%Series{ends_at: %DateTime{} = ends_at}, zone) do
    {date, _time} = Dates.to_local(ends_at, zone)
    ", until #{Marskal.DateFormat.date(date, :day_month_year)}"
  end

  defp end_text(_series, _zone), do: []

  defp join_words([one]), do: one

  defp join_words(words) do
    {rest, [last]} = Enum.split(words, -1)
    [Enum.intersperse(rest, ", "), " and ", last]
  end

  @doc "A slot as a day: the row shows days; the time is the record's own."
  def day_label(at, zone),
    do: MarskalWeb.DateFields.short(at, :due_at, zone) |> String.replace(~r/ \d\d:\d\d$/, "")

  defp unit_word(unit, interval) when interval in [1, "1"],
    do: unit |> Atom.to_string() |> String.trim_trailing("s")

  defp unit_word(unit, _interval), do: Atom.to_string(unit)

  defp kind_name(kind), do: Map.fetch!(@kind_names, kind)

  @doc ~S(An ordinal as the dialog and the line say it: "1st", "last", "2nd to last".)
  def ordinal_name(-1), do: "last"
  def ordinal_name(n) when n < 0, do: "#{ordinal_name(-n)} to last"
  def ordinal_name(n), do: "#{n}#{suffix(n)}"

  defp suffix(n) when n in [11, 12, 13], do: "th"
  defp suffix(n) when rem(n, 10) == 1, do: "st"
  defp suffix(n) when rem(n, 10) == 2, do: "nd"
  defp suffix(n) when rem(n, 10) == 3, do: "rd"
  defp suffix(_n), do: "th"

  defp weekday_name(day), do: Enum.at(@weekday_names, day - 1)
  defp short_month(month), do: String.slice(Enum.at(@month_names, month - 1), 0, 3)

  @doc "ISO weekdays in the order the week starts on."
  def week(week_start), do: Enum.map(0..6, &(rem(week_start - 1 + &1, 7) + 1))
end
