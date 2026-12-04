defmodule MarskalWeb.ProjectPageController do
  @moduledoc """
  Spike: the project page as an Inertia response, rendered in the browser
  by `assets/svelte/pages/Projects/Show.svelte`. It calls the same context
  functions as `MarskalWeb.ProjectLive`.

  Task writes are plain JSON requests that answer with the fresh `tasks`
  and `counts`, so a write is one round trip; the page swaps them in with
  `router.replaceProp`. Project writes are Inertia visits: a redirect back,
  then the fresh page.

  The props are live (`inertia_live/2`): a change from elsewhere arrives on
  `MarskalWeb.SpikeChangesChannel` as an event named for its entity type,
  and Inertia reloads the props that listen for it. Writes here are marked
  with the page's socket id, so the page skips their echo.
  """

  use MarskalWeb, :controller

  import Inertia.Controller

  alias Marskal.Projects
  alias Marskal.Tasks

  def show(conn, %{"id" => id}) do
    with_project(conn, id, fn user, project ->
      show = visibility(conn)
      channel = "changes:#{user.id}"

      conn
      |> assign(:page_title, project.title)
      |> assign_prop(
        :project,
        inertia_live(fn -> project_props(user, project) end,
          on: ["project", "project_folder"],
          channel: channel
        )
      )
      |> assign_prop(
        :counts,
        inertia_live(fn -> counts_props(Tasks.project_task_counts(user, project.id)) end,
          on: ["task", "project"],
          channel: channel
        )
      )
      |> assign_prop(
        :tasks,
        inertia_live(fn -> task_props(user, project, show) end,
          on: ["task", "project", "tag", "recurrence_series", "user_preferences"],
          channel: channel
        )
      )
      |> assign_prop(:t, strings())
      |> render_inertia("Projects/Show")
    end)
  end

  def create_task(conn, %{"id" => id, "title" => title, "command_id" => command_id} = params) do
    with_project(conn, id, fn user, project ->
      # The client names the task, so its draft row is the real one (ADR 0011).
      attrs =
        Map.reject(
          %{"id" => params["task_id"], "title" => title, "project_id" => project.id},
          &is_nil(elem(&1, 1))
        )

      case Tasks.create_task(user, attrs, command_id) do
        {:ok, _task} ->
          fresh(conn, user, project)

        {:error, %Ecto.Changeset{} = changeset} ->
          refuse(conn, Inertia.Errors.to_errors(changeset))

        {:error, _} ->
          refuse(conn, %{title: gettext("Could not add task.")})
      end
    end)
  end

  def task_state(conn, %{"id" => id, "task_id" => task_id, "state" => state}) do
    with_project(conn, id, fn user, project ->
      fun =
        case state do
          "done" -> &Tasks.complete_task/3
          "dropped" -> &Tasks.drop_task/3
          "to_do" -> &Tasks.reopen_task/3
        end

      case fun.(user, task_id, Ecto.UUID.generate(version: 7)) do
        {:ok, _} -> fresh(conn, user, project)
        {:error, _} -> refuse(conn, %{state: gettext("Could not update task.")})
      end
    end)
  end

  # A drop, an indent or outdent, or a move up or down: the page works out
  # where the task goes (under `parent_id`, after `after_id`, either nil),
  # as the LiveView outline's "outline-place" does. Its subtasks come along.
  def place_task(conn, %{"id" => id, "task_id" => task_id} = params) do
    with_project(conn, id, fn user, project ->
      case Tasks.place_task(
             user,
             task_id,
             params["parent_id"],
             params["after_id"],
             Ecto.UUID.generate(version: 7)
           ) do
        {:ok, _} -> fresh(conn, user, project)
        {:error, _} -> refuse(conn, %{place: gettext("Could not move that task there.")})
      end
    end)
  end

  def project_state(conn, %{"id" => id, "state" => state}) do
    with_project(conn, id, fn user, project ->
      fun =
        case state do
          "done" -> &Projects.complete_project/3
          "dropped" -> &Projects.drop_project/3
          "to_do" -> &Projects.reopen_project/3
        end

      case fun.(user, project.id, Ecto.UUID.generate(version: 7)) do
        {:ok, _} ->
          back(conn, project)

        {:error, _} ->
          conn |> put_flash(:error, gettext("Could not update project.")) |> back(project)
      end
    end)
  end

  # The changes a write here makes are marked with the page's socket id.
  defp with_project(conn, id, fun) do
    user = conn.assigns.current_scope.user

    case Projects.get_project(user, id) do
      nil ->
        conn
        |> put_flash(:error, gettext("That project is not available."))
        |> MarskalWeb.UserAuth.redirect_home()

      project ->
        Marskal.Changes.with_origin(Inertia.Live.socket_id(conn), fn -> fun.(user, project) end)
    end
  end

  defp back(conn, project), do: redirect(conn, to: ~p"/spike/projects/#{project.id}")

  # What a task write answers with: the props it may have changed.
  defp fresh(conn, user, project) do
    json(conn, %{
      tasks: task_props(user, project, visibility(conn)),
      counts: counts_props(Tasks.project_task_counts(user, project.id))
    })
  end

  defp refuse(conn, errors),
    do: conn |> put_status(:unprocessable_entity) |> json(%{errors: errors})

  defp visibility(conn) do
    conn
    |> fetch_cookies()
    |> MarskalWeb.Visibility.session()
    |> Map.fetch!("visibility")
    |> MarskalWeb.Visibility.parse()
  end

  defp project_props(user, project) do
    folder =
      if project.project_folder_id,
        do: Marskal.ProjectFolders.get_folder(user, project.project_folder_id)

    %{
      id: project.id,
      title: project.title,
      state: project.state,
      url: project.url,
      notes_html: project.notes && project.notes != "" && Marskal.Notes.html(project.notes),
      folder: folder && %{id: folder.id, name: folder.name, path: ~p"/folders/#{folder.id}"},
      live_path: ~p"/projects/#{project.id}"
    }
  end

  # The rows in outline order, each with what the list shows beside its
  # title. Dates are formatted here, in the user's zone and locale.
  defp task_props(user, project, show) do
    tasks = Tasks.list_project_tasks(user, project.id, show: show)
    notes = MarskalWeb.TaskList.annotate(user, tasks)
    zone = Marskal.Accounts.timezone(user)
    now = DateTime.utc_now()

    for task <- tasks do
      dates = Map.get(notes.dates, task.id, %{})

      %{
        id: task.id,
        title: task.title,
        state: task.state,
        parent_id: task.parent_id,
        url: task.url,
        flagged: MapSet.member?(notes.flagged, task.id),
        repeating: MapSet.member?(notes.repeating, task.id),
        deferred: MapSet.member?(notes.deferred, task.id),
        unavailable: MapSet.member?(notes.unavailable, task.id),
        tags:
          for(
            %{tag: tag, inherited: inherited} <- Map.get(notes.tags, task.id, []),
            do: %{id: tag.id, name: tag.name, inherited: inherited}
          ),
        due: day(dates[:due_at], zone),
        overdue: dates[:due_at] != nil and DateTime.before?(dates[:due_at], now),
        planned: day(dates[:planned_at], zone)
      }
    end
  end

  defp day(nil, _zone), do: nil

  defp day(at, zone),
    do: at |> DateTime.shift_zone!(zone) |> Marskal.DateFormat.date(:day_month)

  # ngettext needs the count, so a plural is formatted where the count is.
  defp counts_props(counts),
    do:
      Map.put(
        counts,
        :label,
        ngettext("1 task", "%{count} tasks", counts.total, count: counts.total)
      )

  # The page's text, translated here: Svelte has no Gettext.
  defp strings do
    %{
      add_task: gettext("Add a task"),
      add: gettext("Add"),
      open: gettext("Open"),
      done: gettext("Done"),
      dropped: gettext("Dropped"),
      due: gettext("Due"),
      planned: gettext("Planned"),
      mark_done: gettext("Mark project done"),
      drop: gettext("Drop project"),
      reopen: gettext("Reopen"),
      resolved_done: gettext("This project is done"),
      resolved_dropped: gettext("This project is dropped"),
      nothing_left: gettext("Nothing left to do"),
      nothing_left_body: gettext("Every task here is resolved. Is the project done too?"),
      no_tasks: gettext("No tasks yet"),
      no_tasks_body: gettext("What is the next thing to do? Add it above."),
      collapse: gettext("Collapse"),
      expand: gettext("Expand"),
      live_view: gettext("Open the LiveView page")
    }
  end
end
