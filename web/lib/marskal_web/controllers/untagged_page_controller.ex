defmodule MarskalWeb.UntaggedPageController do
  @moduledoc """
  The Untagged view (`assets/svelte/pages/Tags/Untagged.svelte`), as
  `MarskalWeb.UntaggedLive` shows it: to-do tasks with no tags of their
  own or from their project (`Marskal.Tags.untagged_tasks/2`), newest
  first, inbox tasks marked.

  `tasks` is live. A task can be checked off, dropped, reopened, and
  flagged here (`MarskalWeb.TaskWrites`); there is no add field.
  """

  use MarskalWeb, :controller

  import Inertia.Controller

  alias Marskal.Tags
  alias MarskalWeb.Shell
  alias MarskalWeb.Shell.NavProps
  alias MarskalWeb.TaskWrites

  def show(conn, _params) do
    user = conn.assigns.current_scope.user
    show = Shell.visibility(conn)

    conn
    |> assign(:page_title, gettext("Untagged"))
    |> assign_prop(:current, %{nav: "untagged", id: nil})
    |> assign_prop(
      :tasks,
      inertia_live(fn -> task_props(user, show) end,
        on: ~w(task project tag recurrence_series user_preferences),
        channel: Shell.channel(user)
      )
    )
    |> render_inertia("Tags/Untagged")
  end

  def task_state(conn, %{"task_id" => task_id, "state" => state}),
    do: TaskWrites.state(conn, task_id, state, fn -> fresh(conn) end)

  def task_flag(conn, %{"task_id" => task_id, "flagged" => flagged}),
    do: TaskWrites.flag(conn, task_id, flagged, fn -> fresh(conn) end)

  # The sidebar too: an inbox task counts beside Inbox.
  defp fresh(conn) do
    user = conn.assigns.current_scope.user
    show = Shell.visibility(conn)
    %{tasks: task_props(user, show), nav: NavProps.build(user, show)}
  end

  defp task_props(user, show) do
    MarskalWeb.TaskProps.rows(user, Tags.untagged_tasks(user, show: show), :flat)
  end
end
