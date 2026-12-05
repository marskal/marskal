defmodule MarskalWeb.OpenPageController do
  @moduledoc """
  The Open and Flagged pages (`assets/svelte/pages/Open.svelte`), as
  `MarskalWeb.OpenTasksLive` shows them: the open stream, with subtasks
  under their parents (ADR 0009, 0010), and its flagged tasks with the
  inbox's, flat, since a parent task does not flag its subtasks (ADR 0025).

  The `tasks` prop is live on the user's changes channel. Writes are
  `MarskalWeb.TaskWrites` under the page's own path (`/next/open/tasks/…`
  or `/next/flagged/tasks/…`, the route's `list` assign), answered with
  the page's fresh props and the sidebar, whose inbox count a write may
  change.

  `home/2` sends `/next` to the user's home view (ADR 0023).
  """

  use MarskalWeb, :controller

  import Inertia.Controller

  alias Marskal.Tasks
  alias MarskalWeb.Shell
  alias MarskalWeb.Shell.NavProps
  alias MarskalWeb.TaskWrites

  @events ~w(task project tag recurrence_series user_preferences)

  @doc "The change events that may change a task page's rows."
  def events, do: @events

  # The home view's page under /next (ADR 0023).
  def home(conn, _params) do
    path =
      case Marskal.Accounts.preferences(conn.assigns.current_scope.user).home_view do
        :inbox -> ~p"/next/inbox"
        :agenda -> ~p"/next/agenda"
        :flagged -> ~p"/next/flagged"
        _ -> ~p"/next/open"
      end

    redirect(conn, to: path)
  end

  def open(conn, _params), do: render_list(conn, :open, gettext("Open tasks"))
  def flagged(conn, _params), do: render_list(conn, :flagged, gettext("Flagged"))

  defp render_list(conn, list, title) do
    user = conn.assigns.current_scope.user
    show = Shell.visibility(conn)

    conn
    |> assign(:page_title, title)
    |> assign_prop(:current, %{nav: Atom.to_string(list)})
    |> assign_prop(
      :tasks,
      inertia_live(fn -> task_props(user, list, show) end,
        on: @events,
        channel: Shell.channel(user)
      )
    )
    |> render_inertia("Open")
  end

  # --- Task writes (MarskalWeb.TaskWrites), answered with fresh props ---

  def task_state(conn, %{"task_id" => task_id, "state" => state}),
    do: TaskWrites.state(conn, task_id, state, fn -> fresh(conn) end)

  def task_flag(conn, %{"task_id" => task_id, "flagged" => flagged}),
    do: TaskWrites.flag(conn, task_id, flagged, fn -> fresh(conn) end)

  defp fresh(conn) do
    user = conn.assigns.current_scope.user
    show = Shell.visibility(conn)

    %{tasks: task_props(user, conn.assigns.list, show), nav: NavProps.build(user, show)}
  end

  @doc """
  The rows: the open stream, nested, with the ancestors its subtasks need;
  or the flagged tasks, flat (ADR 0025).
  """
  def task_props(user, :open, show) do
    tasks = user |> Tasks.list_open(show: show) |> then(&Tasks.with_ancestors(user, &1))
    MarskalWeb.TaskProps.rows(user, tasks, :nested)
  end

  def task_props(user, :flagged, show),
    do: MarskalWeb.TaskProps.rows(user, Tasks.list_flagged(user, show: show), :flat)
end
