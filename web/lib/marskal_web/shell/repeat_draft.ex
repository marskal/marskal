defmodule MarskalWeb.Shell.RepeatDraft do
  @moduledoc """
  The repeat dialog's draft (ADR 0007), as `MarskalWeb.RepeatPanel` keeps
  it, for the Svelte panel: a kind of repeat, then the rule as a sentence
  with a row per day, the next dates, and the end.

  The client holds the draft between requests, as JSON (`to_json/1`), and
  sends it back with the form's values; the server applies them
  (`apply_params/3`), so it decides what a change means: a new kind of
  repeat starts over with the days of Next, and a row's ordinal its kind
  of day cannot take becomes the first. The preview of the dates is the
  server's too (`preview/4`). OK saves the draft as one command.
  """

  alias Marskal.Accounts
  alias Marskal.Dates
  alias Marskal.Recurrence
  alias Marskal.Recurrence.Series
  alias MarskalWeb.Shell.RepeatProps

  # The kinds of repeat, as the dialog's first menu offers them, and the
  # frequency each one is.
  @repeats [
    daily: :days,
    weekly: :weeks,
    monthly: :months,
    yearly: :years,
    hourly: :hours,
    minutely: :minutes,
    after: nil
  ]
  @units [:minutes, :hours, :days, :weeks, :months, :years]
  @day_kinds [
    :day,
    :monday,
    :tuesday,
    :wednesday,
    :thursday,
    :friday,
    :saturday,
    :sunday,
    :work_day,
    :weekend_day
  ]

  @doc """
  What the dialog shows for `draft`: the draft as JSON, the dates it
  gives (`preview`), whether the series is running (then Next is not
  editable), the week's order, and each kind of day's ordinals.
  """
  def dialog(draft, series, record, user) do
    zone = Accounts.timezone(user)

    %{
      draft: to_json(draft),
      preview: Enum.map(preview(draft, series, record, user), &RepeatProps.day_label(&1, zone)),
      running: series != nil,
      week: RepeatProps.week(week_start(series, user)),
      ordinals:
        Map.new(@day_kinds, fn kind ->
          {kind, Enum.map(ordinals(kind), &%{value: &1, label: RepeatProps.ordinal_name(&1)})}
        end)
    }
  end

  @doc """
  A draft for `record`: of its series when it has one, or a new rule:
  weekly, on the weekday of its date. Next is its anchor date, Due first,
  or today.
  """
  def open(nil, record, user), do: new_draft(record, user)
  def open(%Series{} = series, record, user), do: draft_from(series, record, user)

  defp new_draft(record, user) do
    zone = Accounts.timezone(user)
    anchor = default_anchor(record)
    field = Series.anchor_field(%Series{anchor: anchor})
    next = local_date(Map.fetch!(record, field), zone) || Dates.today(zone)

    %{repeat: :weekly, interval: 1, unit: :weeks, anchor: anchor, ends: :never}
    |> Map.merge(%{ends_on: nil, end_count: nil, next: next})
    |> reset_days(next)
  end

  defp draft_from(series, record, user) do
    zone = Accounts.timezone(user)
    date = local_date(Map.fetch!(record, Series.anchor_field(series)), zone) || Dates.today(zone)

    draft = %{
      repeat: repeat_of(series),
      interval: series.interval,
      unit: series.frequency,
      anchor: series.anchor,
      next: date,
      ends: ends_mode(series),
      ends_on: series.ends_at && local_date(series.ends_at, zone),
      end_count: series.end_count,
      weekdays: series.weekdays,
      rows: Series.day_rules(series)
    }

    # A rule with no days lands on its date's own, which the dialog shows
    # as that day's row.
    if draft.weekdays == [] and draft.rows == [], do: reset_days(draft, date), else: draft
  end

  defp repeat_of(%Series{mode: :on_completion}), do: :after

  defp repeat_of(%Series{frequency: frequency}),
    do: Enum.find_value(@repeats, fn {repeat, f} -> if f == frequency, do: repeat end)

  defp ends_mode(%Series{end_count: count}) when is_integer(count), do: :count
  defp ends_mode(%Series{ends_at: %DateTime{}}), do: :date
  defp ends_mode(_series), do: :never

  # The date it moves, Due first.
  defp default_anchor(record) do
    cond do
      record.due_at -> :due
      record.planned_at -> :planned
      record.defer_until -> :defer
      true -> :due
    end
  end

  defp local_date(nil, _zone), do: nil

  defp local_date(%DateTime{} = at, zone) do
    {date, _} = Dates.to_local(at, zone)
    date
  end

  # The days a new weekly, monthly, or yearly rule starts with: those of
  # `date`.
  defp reset_days(draft, date) do
    Map.merge(draft, %{
      weekdays: [Date.day_of_week(date, :monday)],
      rows:
        case draft.repeat do
          :yearly -> [{date.month, date.day, :day}]
          _ -> [{nil, date.day, :day}]
        end
    })
  end

  ## JSON

  @doc "The draft as the client holds it."
  def to_json(draft) do
    %{
      repeat: Atom.to_string(draft.repeat),
      interval: draft.interval,
      unit: Atom.to_string(draft.unit),
      anchor: Atom.to_string(draft.anchor),
      next: draft.next && Date.to_iso8601(draft.next),
      ends: Atom.to_string(draft.ends),
      ends_on: draft.ends_on && Date.to_iso8601(draft.ends_on),
      end_count: draft.end_count,
      weekdays: draft.weekdays,
      rows:
        Enum.map(draft.rows, fn {month, ordinal, kind} ->
          %{month: month, ordinal: ordinal, kind: Atom.to_string(kind)}
        end)
    }
  end

  @doc """
  The draft the client sent back, read strictly: what is not a value the
  dialog offers falls back as a new draft's would. `date` is the day a
  draft without days takes them from.
  """
  def from_json(json, date) when is_map(json) do
    repeat = pick(Keyword.keys(@repeats), json["repeat"], :weekly)
    next = parse_date(json["next"])

    draft = %{
      repeat: repeat,
      interval: number(json["interval"], 1),
      unit: pick(@units, json["unit"], :weeks),
      anchor: pick([:due, :planned, :defer], json["anchor"], :due),
      next: next,
      ends: pick([:never, :date, :count], json["ends"], :never),
      ends_on: parse_date(json["ends_on"]),
      end_count: number(json["end_count"], nil),
      weekdays: for(day <- list(json["weekdays"]), day in 1..7, do: day),
      rows:
        for row <- list(json["rows"]), is_map(row) do
          kind = pick(@day_kinds, row["kind"], :day)
          ordinal = if row["ordinal"] in ordinals(kind), do: row["ordinal"], else: 1
          month = if repeat == :yearly, do: month(row["month"]), else: nil
          {month, ordinal, kind}
        end
    }

    if draft.weekdays == [] or draft.rows == [],
      do: reset_days(draft, next || date),
      else: draft
  end

  def from_json(_json, date), do: from_json(%{}, date)

  defp list(value) when is_list(value), do: value
  defp list(_value), do: []

  # The interval and the count are kept as typed, as the form has them;
  # the changeset casts them.
  defp number(value, _default) when is_integer(value) or is_binary(value), do: value
  defp number(_value, default), do: default

  defp month(month) when month in 1..12, do: month
  defp month(_month), do: 1

  ## Form values

  @doc """
  The draft after the form's values. A new kind of repeat starts over with
  the days of `date`. A row's ordinal that its kind of day cannot take
  becomes the first.
  """
  def apply_params(draft, params, date) when is_map(params) do
    params = stringify(params)
    repeat = pick(Keyword.keys(@repeats), params["repeat"], draft.repeat)
    next = parse_date(params["next"]) || draft.next

    updated = %{
      draft
      | repeat: repeat,
        next: next,
        interval: params["interval"] || draft.interval,
        unit: pick(@units, params["unit"], draft.unit),
        anchor: pick([:due, :planned, :defer], params["anchor"], draft.anchor),
        ends: pick([:never, :date, :count], params["ends"], draft.ends),
        ends_on: parse_date(params["ends_on"]) || draft.ends_on,
        end_count: params["end_count"] || draft.end_count
    }

    if repeat == draft.repeat do
      %{
        updated
        | weekdays: parse_weekdays(params["weekdays"], draft.weekdays),
          rows: parse_rows(params["rows"], draft.rows, repeat)
      }
    else
      reset_days(updated, next || date)
    end
  end

  def apply_params(draft, _params, _date), do: draft

  # JSON numbers become the strings a form posts.
  defp stringify(map) when is_map(map), do: Map.new(map, fn {k, v} -> {k, stringify(v)} end)
  defp stringify(list) when is_list(list), do: Enum.map(list, &stringify/1)
  defp stringify(value) when is_integer(value), do: Integer.to_string(value)
  defp stringify(value), do: value

  defp pick(values, value, default) when is_binary(value),
    do: Enum.find(values, default, &(Atom.to_string(&1) == value))

  defp pick(_values, _value, default), do: default

  defp parse_date(value) when is_binary(value) do
    case Date.from_iso8601(value) do
      {:ok, date} -> date
      {:error, _} -> nil
    end
  end

  defp parse_date(_value), do: nil

  defp parse_weekdays(params, current) when is_map(params) do
    current = List.to_tuple(current)

    params
    |> indexed()
    |> Enum.map(fn {index, value} ->
      case is_binary(value) && Integer.parse(value) do
        {day, ""} when day in 1..7 -> day
        _ -> at(current, index, 1)
      end
    end)
    |> non_empty(Tuple.to_list(current))
  end

  defp parse_weekdays(_params, current), do: current

  defp parse_rows(params, current, repeat) when is_map(params) do
    current = List.to_tuple(current)

    params
    |> indexed()
    |> Enum.map(fn {index, row} ->
      row = if is_map(row), do: row, else: %{}
      {month, ordinal, kind} = at(current, index, {nil, 1, :day})
      kind = pick(@day_kinds, row["kind"], kind)
      ordinal = parse_integer(row["ordinal"], ordinal)
      month = if repeat == :yearly, do: parse_integer(row["month"], month || 1), else: nil
      ordinal = if ordinal in ordinals(kind), do: ordinal, else: 1
      {month, ordinal, kind}
    end)
    |> non_empty(Tuple.to_list(current))
  end

  defp parse_rows(_params, current, _repeat), do: current

  defp non_empty([], current), do: current
  defp non_empty(list, _current), do: list

  defp at(tuple, index, _default) when index < tuple_size(tuple), do: elem(tuple, index)
  defp at(_tuple, _index, default), do: default

  defp indexed(params) do
    params
    |> Enum.flat_map(fn {key, value} ->
      case Integer.parse(key) do
        {index, ""} -> [{index, value}]
        _ -> []
      end
    end)
    |> Enum.sort()
  end

  defp parse_integer(value, default) when is_binary(value) do
    case Integer.parse(value) do
      {number, ""} -> number
      _ -> default
    end
  end

  defp parse_integer(_value, default), do: default

  @doc """
  A row added after `index`: it repeats the one it follows, the next
  weekday, or the same day, which the user then changes.
  """
  def add_row(%{repeat: :weekly} = draft, index) do
    case Enum.at(draft.weekdays, index) do
      nil -> draft
      day -> %{draft | weekdays: List.insert_at(draft.weekdays, index + 1, rem(day, 7) + 1)}
    end
  end

  def add_row(draft, index) do
    case Enum.at(draft.rows, index) do
      nil -> draft
      row -> %{draft | rows: List.insert_at(draft.rows, index + 1, row)}
    end
  end

  @doc "The draft without the row at `index`; the last row stays."
  def remove_row(%{repeat: :weekly, weekdays: [_, _ | _]} = draft, index),
    do: %{draft | weekdays: List.delete_at(draft.weekdays, index)}

  def remove_row(%{repeat: repeat, rows: [_, _ | _]} = draft, index) when repeat != :weekly,
    do: %{draft | rows: List.delete_at(draft.rows, index)}

  def remove_row(draft, _index), do: draft

  ## Saving

  @doc """
  The series attrs a draft means. The days a kind of repeat does not take
  are cleared, so a rule never mixes them.
  """
  def to_attrs(draft, zone) do
    frequency = frequency(draft)

    %{
      "mode" => if(draft.repeat == :after, do: "on_completion", else: "regular"),
      "anchor" => Atom.to_string(draft.anchor),
      "interval" => draft.interval,
      "frequency" => Atom.to_string(frequency),
      "weekdays" =>
        if(frequency == :weeks and draft.repeat == :weekly, do: draft.weekdays, else: []),
      "on_days" =>
        if(draft.repeat in [:monthly, :yearly],
          do: Enum.map(draft.rows, &Series.format_day/1),
          else: []
        )
    }
    |> Map.merge(end_attrs(draft, zone))
  end

  defp end_attrs(%{repeat: :after}, _zone), do: %{"ends_at" => nil, "end_count" => nil}

  defp end_attrs(%{ends: :date, ends_on: %Date{} = day}, zone),
    do: %{"ends_at" => Dates.from_local(day, ~T[23:59:59], :due_at, zone), "end_count" => nil}

  defp end_attrs(%{ends: :count, end_count: count}, _zone),
    do: %{"ends_at" => nil, "end_count" => count}

  defp end_attrs(_draft, _zone), do: %{"ends_at" => nil, "end_count" => nil}

  defp frequency(%{repeat: :after, unit: unit}), do: unit
  defp frequency(%{repeat: repeat}), do: Keyword.fetch!(@repeats, repeat)

  @doc "Next on the record's own time of day for that date, or the date's default."
  def starts_at(%{next: nil}, _record, _zone), do: nil

  def starts_at(draft, record, zone) do
    field = Series.anchor_field(%Series{anchor: draft.anchor})

    time =
      case Map.fetch!(record, field) do
        nil -> nil
        at -> at |> Dates.to_local(zone) |> elem(1)
      end

    Dates.from_local(draft.next, time, field, zone)
  end

  @doc """
  The first date and the three after it, as the rule in the draft gives
  them. A running series counts from its latest occurrence.
  """
  def preview(draft, series, record, user) do
    zone = Accounts.timezone(user)
    attrs = draft_kind(to_attrs(draft, zone), record)
    changeset = Series.create_changeset(%Series{}, user, attrs)
    first = if series, do: Recurrence.latest_slot(series), else: starts_at(draft, record, zone)

    if changeset.valid? and first do
      rule = %{Ecto.Changeset.apply_changes(changeset) | week_start: week_start(series, user)}
      [first | Recurrence.upcoming(rule, first, zone, 3)]
    else
      []
    end
  end

  defp draft_kind(attrs, %Marskal.Projects.Project{}), do: Map.put(attrs, "kind", "project")
  defp draft_kind(attrs, _task), do: Map.put(attrs, "kind", "task")

  defp week_start(%Series{week_start: week_start}, _user), do: week_start
  defp week_start(nil, user), do: Accounts.preferences(user).week_start

  defp ordinals(kind), do: Enum.to_list(1..Series.most(kind)) ++ Enum.to_list(-5..-1//1)
end
