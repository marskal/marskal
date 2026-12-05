defmodule MarskalWeb.AgendaPageController do
  @moduledoc """
  The Agenda page (`assets/svelte/pages/Agenda.svelte`), as
  `MarskalWeb.AgendaLive` shows it: what is due and what is planned on a
  day (ADR 0006), on the user's stored zone (ADR 0014). Today also
  carries earlier plans and dues still to do, so a missed day is not lost.
  A task both due and planned shows once, under Due.

  `?date=` picks the day; without it, or with one that does not read,
  today. The `tasks` prop is one flat list, each row with its `group`
  (`"due"` or `"planned"`), live on the user's changes channel. Writes are
  `MarskalWeb.TaskWrites` under `/next/agenda/:date/tasks/…`, so the answer
  is that day's.
  """

  use MarskalWeb, :controller

  import Inertia.Controller

  alias Marskal.Dates
  alias Marskal.Tasks
  alias MarskalWeb.Shell
  alias MarskalWeb.Shell.NavProps
  alias MarskalWeb.TaskWrites

  def show(conn, params) do
    user = conn.assigns.current_scope.user
    show = Shell.visibility(conn)
    today = today(user)
    date = parse_date(params["date"], today)

    conn
    |> assign(:page_title, gettext("Agenda"))
    |> assign_prop(:current, %{nav: "agenda"})
    |> assign_prop(:day, day_props(date, today))
    |> assign_prop(
      :tasks,
      inertia_live(fn -> task_props(user, date, show) end,
        on: MarskalWeb.OpenPageController.events(),
        channel: Shell.channel(user)
      )
    )
    |> render_inertia("Agenda")
  end

  # --- Task writes (MarskalWeb.TaskWrites), answered with fresh props ---

  def task_state(conn, %{"task_id" => task_id, "state" => state} = params),
    do: TaskWrites.state(conn, task_id, state, fn -> fresh(conn, params) end)

  def task_flag(conn, %{"task_id" => task_id, "flagged" => flagged} = params),
    do: TaskWrites.flag(conn, task_id, flagged, fn -> fresh(conn, params) end)

  defp fresh(conn, params) do
    user = conn.assigns.current_scope.user
    show = Shell.visibility(conn)
    date = parse_date(params["date"], today(user))

    %{tasks: task_props(user, date, show), nav: NavProps.build(user, show)}
  end

  @doc """
  The day's rows: what is due (today: overdue too), then what is planned
  (today: earlier plans still to do) and not due. Each has its `group`.
  """
  def task_props(user, date, show) do
    today = today(user)
    due = Tasks.list_due(user, date, overdue: date == today, show: show)
    due_ids = MapSet.new(due, & &1.id)

    planned =
      user
      |> Tasks.list_planned(date, carry_over: date == today, show: show)
      |> Enum.reject(&MapSet.member?(due_ids, &1.id))

    user
    |> MarskalWeb.TaskProps.rows(due ++ planned, :flat)
    |> Enum.map(fn row ->
      Map.put(row, :group, if(MapSet.member?(due_ids, row.id), do: "due", else: "planned"))
    end)
  end

  # The day, and what the page says about it: its distance from today,
  # and its date written out (ADR 0027).
  defp day_props(date, today) do
    %{
      date: Date.to_iso8601(date),
      today: Date.to_iso8601(today),
      offset: Date.diff(date, today),
      same_year: date.year == today.year,
      long: Marskal.DateFormat.date(date, :long),
      long_year: Marskal.DateFormat.date(date, :long_year),
      previous: Date.to_iso8601(Date.add(date, -1)),
      next: Date.to_iso8601(Date.add(date, 1))
    }
  end

  defp today(user), do: Dates.today(Marskal.Accounts.timezone(user))

  defp parse_date(param, today) do
    case Date.from_iso8601(param || "") do
      {:ok, date} -> date
      {:error, _} -> today
    end
  end
end
