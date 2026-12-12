defmodule MarskalWeb.DateFields do
  @moduledoc """
  Defer, Planned, and Due in the UI (ADR 0006): what the inspector's
  fields post back, and the short labels on task rows. Everything is on the
  wall clock of the user's stored zone.
  """

  use Gettext, backend: MarskalWeb.Gettext

  alias Marskal.Dates

  # Form key prefix for each stored field.
  @keys %{defer_until: "defer", planned_at: "planned", due_at: "due"}

  ## Reading typed text (ADR 0032)

  @doc """
  What `text` typed in the field `key` ("defer", "planned", "due") reads as:
  `nil` when it is what the field already shows, `:blank`, `{:error, text}`,
  or `{:ok, text}` naming the day and time it would save.
  """
  def preview(key, text, record, user) do
    field = field(key)
    zone = Marskal.Accounts.timezone(user)

    if text == text(Map.fetch!(record, field), field, zone) do
      nil
    else
      case read(text, field, user) do
        {:ok, date, time} -> {:ok, long(date, time || Dates.default_time(field), zone)}
        :blank -> :blank
        :error -> {:error, text}
      end
    end
  end

  @doc """
  The attrs that saving `text` in the field `key` means: `{:ok, attrs}`, or
  `:error` when it cannot be read. A day and minute the field already has
  keeps the stored instant, so nothing is patched.
  """
  def commit(key, text, record, user) do
    field = field(key)
    zone = Marskal.Accounts.timezone(user)

    case read(text, field, user) do
      :blank ->
        {:ok, %{Atom.to_string(field) => nil}}

      {:ok, date, time} ->
        picked = Dates.from_local(date, time, field, zone)
        stored = Map.fetch!(record, field)
        at = if stored && same_minute?(stored, picked), do: stored, else: picked
        {:ok, %{Atom.to_string(field) => at}}

      :error ->
        :error
    end
  end

  @doc """
  The calendar for the field `key`, at the month of its stored day, else
  this month.
  """
  def open_calendar(key, record, user) do
    preferences = Marskal.Accounts.preferences(user)
    today = Dates.today(preferences.timezone)

    day =
      case Map.fetch!(record, field(key)) do
        nil -> today
        at -> at |> Dates.to_local(preferences.timezone) |> elem(0)
      end

    %{
      key: key,
      month: Date.beginning_of_month(day),
      week_start: preferences.week_start,
      today: today
    }
  end

  @doc "The calendar a month earlier or later."
  def step_calendar(calendar, step),
    do: %{calendar | month: Date.shift(calendar.month, month: step)}

  @doc """
  The attrs that picking `date` in the calendar for `key` means. The stored
  time of day is kept; a field with none takes its default.
  """
  def pick(key, %Date{} = date, record, user) do
    field = field(key)
    zone = Marskal.Accounts.timezone(user)

    time =
      case Map.fetch!(record, field) do
        nil -> nil
        at -> at |> Dates.to_local(zone) |> elem(1)
      end

    %{Atom.to_string(field) => Dates.from_local(date, time, field, zone)}
  end

  @doc """
  The text a date field shows for a stored instant: the day and the time,
  so a day typed without one shows the time it took.
  """
  def text(nil, _field, _zone), do: ""

  def text(%DateTime{} = datetime, _field, zone) do
    {date, time} = Dates.to_local(datetime, zone)
    Marskal.DateFormat.date_time(NaiveDateTime.new!(date, time))
  end

  @doc "The field a key names."
  def field(key), do: @keys |> Enum.find(fn {_field, k} -> k == key end) |> elem(0)

  @doc """
  A day typed in a field that holds only a day, such as the next review
  (ADR 0026): `{:ok, date}`, `:blank`, or `:error`. A time is ignored.
  """
  def read_day(text, user) do
    case read(text, :planned_at, user) do
      {:ok, date, _time} -> {:ok, date}
      other -> other
    end
  end

  defp read(text, field, user) do
    preferences = Marskal.Accounts.preferences(user)
    now = preferences.timezone |> DateTime.now!() |> DateTime.to_naive()

    Marskal.DateInput.parse(text, now,
      week_start: preferences.week_start,
      order: Marskal.DateFormat.numeric_order(locale: preferences.locale),
      day_month: Marskal.DateFormat.day_month_order(locale: preferences.locale),
      language: preferences.locale |> String.split("-", parts: 2) |> hd(),
      evening: Dates.evening_time(field)
    )
  end

  # "Friday, 23 October, 17:00", with the year when it is not this one.
  defp long(date, time, zone) do
    style = if date.year == Dates.today(zone).year, do: :long, else: :long_year

    gettext("%{day}, %{time}",
      day: Marskal.DateFormat.date(date, style),
      time: Marskal.DateFormat.time(time)
    )
  end

  @doc "What a blank field goes by instead, from the task or project above, or nil."
  def inherited(record, inherited, field, zone) do
    value = inherited && Map.get(inherited, field)

    if value && is_nil(Map.fetch!(record, field)),
      do: "From above: #{short(value, field, zone)}"
  end

  @doc "What a task is deferred by from above, when that is not its own defer, or nil."
  def inherited_defer(record, inherited, zone) do
    cond do
      is_nil(inherited) or not Dates.deferred?(inherited, DateTime.utc_now()) ->
        nil

      Dates.deferred?(record, DateTime.utc_now()) and
        record.deferred_indefinitely == inherited.deferred_indefinitely and
          record.defer_until == inherited.defer_until ->
        nil

      inherited.deferred_indefinitely ->
        "Deferred indefinitely by the task or project above."

      true ->
        "Deferred until #{short(inherited.defer_until, :defer_until, zone)} by the task or project above."
    end
  end

  @doc "The time a day with no time starts at, for each field."
  def default_hint do
    [:defer_until, :planned_at, :due_at]
    |> Enum.map_join(", ", fn field ->
      "#{Marskal.DateFormat.time(Dates.default_time(field))} (#{field_word(field)})"
    end)
  end

  defp field_word(:defer_until), do: "defer"
  defp field_word(:planned_at), do: "planned"
  defp field_word(:due_at), do: "due"

  @doc """
  The date attrs a form post means for `record`. A field whose day and
  minute match the stored value keeps the stored value, so an untouched
  field is not patched. A field that was not posted is cleared; defer is
  left out while indefinite.
  """
  def params_to_attrs(params, record, zone) do
    indefinite = params["deferred_indefinitely"] |> List.wrap() |> List.last() == "true"

    dates =
      for {field, key} <- @keys, not (field == :defer_until and indefinite), into: %{} do
        {Atom.to_string(field), instant(params, key, field, record, zone)}
      end

    Map.put(dates, "deferred_indefinitely", indefinite)
  end

  defp instant(params, key, field, record, zone) do
    case Date.from_iso8601(params["#{key}_date"] || "") do
      {:ok, date} -> picked_instant(date, params, key, field, record, zone)
      {:error, _} -> nil
    end
  end

  defp picked_instant(date, params, key, field, record, zone) do
    time =
      case Time.from_iso8601(pad_seconds(params["#{key}_time"])) do
        {:ok, time} -> time
        {:error, _} -> nil
      end

    picked = Dates.from_local(date, time, field, zone)
    stored = Map.fetch!(record, field)

    if stored && same_minute?(stored, picked), do: stored, else: picked
  end

  defp pad_seconds(<<_::binary-size(5)>> = hh_mm), do: hh_mm <> ":00"
  defp pad_seconds(value) when is_binary(value), do: value
  defp pad_seconds(_value), do: ""

  defp same_minute?(a, b) do
    DateTime.truncate(a, :second) |> Map.put(:second, 0) ==
      DateTime.truncate(b, :second) |> Map.put(:second, 0)
  end

  ## Row labels

  @doc """
  A short label for an instant: Today, Tomorrow, Yesterday, a weekday in
  the coming week, else the day and month (and year if not this one). The
  time follows when it is not the field's default.
  """
  def short(%DateTime{} = datetime, field, zone, today \\ nil) do
    {date, time} = Dates.to_local(datetime, zone)
    today = today || Dates.today(zone)

    day =
      case Date.diff(date, today) do
        0 -> "Today"
        1 -> "Tomorrow"
        -1 -> "Yesterday"
        n when n in 2..6 -> Marskal.DateFormat.date(date, :weekday)
        _ when date.year == today.year -> Marskal.DateFormat.date(date, :day_month)
        _ -> Marskal.DateFormat.date(date, :day_month_year)
      end

    if Time.compare(time, Dates.default_time(field)) == :eq,
      do: day,
      else: "#{day} #{Marskal.DateFormat.time(time)}"
  end
end
