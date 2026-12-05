defmodule MarskalWeb.InboxPageController do
  @moduledoc """
  The Inbox page (`assets/svelte/pages/Inbox.svelte`), as
  `MarskalWeb.InboxLive` shows it: new captures as an outline (ADR 0010,
  0017), and the add field below, which puts a task last in the inbox.

  The `tasks` prop is live on the user's changes channel. Writes are
  `MarskalWeb.TaskWrites` under `/next/inbox/tasks…`, answered with the
  fresh rows and the sidebar, whose inbox count they change.
  """

  use MarskalWeb, :controller

  import Inertia.Controller

  alias Marskal.Tasks
  alias MarskalWeb.Shell
  alias MarskalWeb.Shell.NavProps
  alias MarskalWeb.TaskWrites

  def show(conn, _params) do
    user = conn.assigns.current_scope.user
    show = Shell.visibility(conn)

    conn
    |> assign(:page_title, gettext("Inbox"))
    |> assign_prop(:current, %{nav: "inbox"})
    |> assign_prop(
      :tasks,
      inertia_live(fn -> task_props(user, show) end,
        on: MarskalWeb.OpenPageController.events(),
        channel: Shell.channel(user)
      )
    )
    |> render_inertia("Inbox")
  end

  # --- Task writes (MarskalWeb.TaskWrites), answered with fresh props ---

  # What is typed in the add field goes last; a capture from elsewhere
  # still goes to the top. A subtask lives where its parent does.
  def create_task(conn, params),
    do: TaskWrites.create(conn, params, %{"inbox" => true}, fn -> fresh(conn) end, place: :last)

  def task_state(conn, %{"task_id" => task_id, "state" => state}),
    do: TaskWrites.state(conn, task_id, state, fn -> fresh(conn) end)

  def task_flag(conn, %{"task_id" => task_id, "flagged" => flagged}),
    do: TaskWrites.flag(conn, task_id, flagged, fn -> fresh(conn) end)

  def place_task(conn, %{"task_id" => task_id} = params),
    do: TaskWrites.place(conn, task_id, params, fn -> fresh(conn) end)

  defp fresh(conn) do
    user = conn.assigns.current_scope.user
    show = Shell.visibility(conn)
    %{tasks: task_props(user, show), nav: NavProps.build(user, show)}
  end

  defp task_props(user, show),
    do: MarskalWeb.TaskProps.rows(user, Tasks.list_inbox(user, show: show), :outline)
end
