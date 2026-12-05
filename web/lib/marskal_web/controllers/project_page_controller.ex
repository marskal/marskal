defmodule MarskalWeb.ProjectPageController do
  @moduledoc """
  The project page (`assets/svelte/pages/Projects/Show.svelte`), as
  `MarskalWeb.ProjectLive` shows it: the folder, the review bar (ADR 0026),
  the heading with its counts, the URL and notes, the task outline, the
  add field, and the empty and resolved states.

  The props are live (`inertia_live/2`): a change from elsewhere arrives on
  `MarskalWeb.ChangesChannel`, and Inertia reloads the props that listen
  for it. Writes are JSON calls (`MarskalWeb.TaskWrites` for the tasks)
  that answer with the page's fresh props, so a write is one round trip;
  they are marked with the page's socket id, so the page skips their echo.
  """

  use MarskalWeb, :controller

  import Inertia.Controller

  alias Marskal.Projects
  alias Marskal.Tasks
  alias MarskalWeb.Shell
  alias MarskalWeb.Shell.NavProps
  alias MarskalWeb.TaskWrites

  def show(conn, %{"id" => id}) do
    with_project(conn, id, fn user, project ->
      show = Shell.visibility(conn)
      channel = Shell.channel(user)

      conn
      |> assign(:page_title, project.title)
      |> assign_prop(:current, %{nav: "project", id: project.id})
      |> assign_prop(
        :project,
        inertia_live(fn -> project_props(user, project.id) end,
          on: ["project", "project_folder"],
          channel: channel
        )
      )
      |> assign_prop(
        :counts,
        inertia_live(fn -> Tasks.project_task_counts(user, project.id) end,
          on: ["task", "project"],
          channel: channel
        )
      )
      |> assign_prop(
        :tasks,
        inertia_live(fn -> task_props(user, project.id, show) end,
          on: ["task", "project", "tag", "recurrence_series", "user_preferences"],
          channel: channel
        )
      )
      |> render_inertia("Projects/Show")
    end)
  end

  # --- Task writes (MarskalWeb.TaskWrites), answered with fresh props ---

  def create_task(conn, %{"id" => id} = params) do
    with_project(conn, id, fn user, project ->
      TaskWrites.create(conn, params, %{"project_id" => project.id}, fn ->
        fresh(conn, user, project.id)
      end)
    end)
  end

  def task_state(conn, %{"id" => id, "task_id" => task_id, "state" => state}) do
    with_project(conn, id, fn user, project ->
      TaskWrites.state(conn, task_id, state, fn -> fresh(conn, user, project.id) end)
    end)
  end

  def task_flag(conn, %{"id" => id, "task_id" => task_id, "flagged" => flagged}) do
    with_project(conn, id, fn user, project ->
      TaskWrites.flag(conn, task_id, flagged, fn -> fresh(conn, user, project.id) end)
    end)
  end

  def place_task(conn, %{"id" => id, "task_id" => task_id} = params) do
    with_project(conn, id, fn user, project ->
      TaskWrites.place(conn, task_id, params, fn -> fresh(conn, user, project.id) end)
    end)
  end

  # --- Project writes ---

  @project_states %{
    "done" => &Projects.complete_project/3,
    "dropped" => &Projects.drop_project/3,
    "to_do" => &Projects.reopen_project/3
  }

  def project_state(conn, %{"id" => id, "state" => state}) do
    with_project(conn, id, fn user, project ->
      case Map.fetch(@project_states, state) do
        {:ok, fun} -> set_project_state(conn, user, project, fun)
        :error -> Shell.refuse(conn, %{message: gettext("Could not update project.")})
      end
    end)
  end

  # A project's state shows in the sidebar too.
  defp set_project_state(conn, user, project, fun) do
    case Shell.with_origin(conn, fn -> fun.(user, project.id, command_id()) end) do
      {:ok, _} ->
        nav = NavProps.build(user, Shell.visibility(conn))
        json(conn, Map.put(fresh(conn, user, project.id), :nav, nav))

      {:error, _} ->
        Shell.refuse(conn, %{message: gettext("Could not update project.")})
    end
  end

  # Marking it reviewed moves on to the next project due, or back to the
  # Review view after the last (ADR 0026). The client goes where `to` says.
  def reviewed(conn, %{"id" => id}) do
    with_project(conn, id, fn user, project ->
      mark = fn -> Projects.mark_reviewed(user, project.id, command_id()) end

      case Shell.with_origin(conn, mark) do
        {:ok, _project} -> after_review(conn, Marskal.Review.next(user, project.id))
        {:error, _} -> Shell.refuse(conn, %{message: gettext("Could not mark it reviewed.")})
      end
    end)
  end

  # The Review page shows the flash from the session as the visit loads it.
  # (Phoenix keeps a flash put with put_flash/3 only across a redirect.)
  defp after_review(conn, nil) do
    conn
    |> put_session("phoenix_flash", %{"info" => gettext("Every project due is reviewed.")})
    |> json(%{to: ~p"/next/review"})
  end

  defp after_review(conn, next), do: json(conn, %{to: ~p"/next/projects/#{next.id}?review=1"})

  defp command_id, do: Ecto.UUID.generate(version: 7)

  defp with_project(conn, id, fun) do
    user = conn.assigns.current_scope.user

    case Ecto.UUID.cast(id) == :error || Projects.get_project(user, id) do
      project when is_struct(project) ->
        fun.(user, project)

      _missing ->
        if json?(conn) do
          Shell.refuse(conn, %{message: gettext("That project is not available.")})
        else
          conn
          |> put_flash(:error, gettext("That project is not available."))
          |> MarskalWeb.UserAuth.redirect_home()
        end
    end
  end

  defp json?(conn), do: conn.method != "GET"

  # What a task write answers with: the props it may have changed.
  defp fresh(conn, user, project_id) do
    %{
      tasks: task_props(user, project_id, Shell.visibility(conn)),
      counts: Tasks.project_task_counts(user, project_id),
      project: project_props(user, project_id)
    }
  end

  defp task_props(user, project_id, show) do
    tasks = Tasks.list_project_tasks(user, project_id, show: show)
    MarskalWeb.TaskProps.rows(user, tasks, :outline)
  end

  # The project as the page shows it; nil once it is gone.
  defp project_props(user, project_id) do
    case Projects.get_project(user, project_id) do
      nil -> nil
      project -> project_map(user, project)
    end
  end

  defp project_map(user, project) do
    folder =
      if project.project_folder_id,
        do: Marskal.ProjectFolders.get_folder(user, project.project_folder_id)

    %{
      id: project.id,
      title: project.title,
      state: project.state,
      url: project.url,
      url_safe: Marskal.Url.safe?(project.url),
      notes_html:
        if(is_binary(project.notes) and project.notes != "",
          do: Marskal.Notes.html(project.notes)
        ),
      folder: folder && %{id: folder.id, name: folder.name},
      review: %{
        due: Marskal.Review.due?(user, project),
        next:
          project.next_review_on &&
            Marskal.DateFormat.date(project.next_review_on, :day_month)
      }
    }
  end
end
