defmodule MarskalWeb.ProjectPageController do
  @moduledoc """
  The project page (`assets/svelte/pages/Projects/Show.svelte`): the
  folder, the review bar (ADR 0026), the heading with its counts and the
  List / Board switch, the URL and notes, the tasks as an outline or a
  board (ADR 0041), the add field, and the empty and resolved states.

  `sections` are the project's live sections in order. On a board, `done`
  is the Done column: the project's Done root tasks with their subtasks,
  newest first, and only the last 7 days unless Done is shown.

  The props are live (`inertia_live/2`): a change from elsewhere arrives on
  `MarskalWeb.ChangesChannel`, and Inertia reloads the props that listen
  for it. Writes are JSON calls (`MarskalWeb.TaskWrites` for the tasks)
  that answer with the page's fresh props, so a write is one round trip;
  they are marked with the page's socket id, so the page skips their echo.
  """

  use MarskalWeb, :controller

  import Inertia.Controller

  alias Marskal.Projects
  alias Marskal.Sections
  alias Marskal.Tasks
  alias MarskalWeb.Shell
  alias MarskalWeb.Shell.NavProps
  alias MarskalWeb.TaskWrites

  def show(conn, %{"id" => id}) do
    with_project(conn, id, fn user, project ->
      show = Shell.visibility(conn)
      channel = Shell.channel(user)

      conn
      |> Shell.page_title(project.title)
      |> assign_prop(:current, %{nav: "project", id: project.id})
      |> assign_prop(
        :project,
        inertia_live(fn -> project_props(user, project.id) end,
          on: ["project", "project_folder"],
          channel: channel
        )
      )
      |> assign_prop(
        :sections,
        inertia_live(fn -> section_props(user, project.id) end,
          on: ["section", "project"],
          channel: channel
        )
      )
      |> assign_prop(
        :done,
        inertia_live(fn -> done_props(user, project.id, show) end,
          on: ["task", "project", "section", "tag", "recurrence_series", "user_preferences"],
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
          on: ["task", "project", "section", "tag", "recurrence_series", "user_preferences"],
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

  # --- Layout and sections (ADR 0041) ---

  def layout(conn, %{"id" => id, "layout" => layout}) when layout in ~w(list board) do
    with_project(conn, id, fn user, project ->
      project_write(conn, user, project, gettext("Could not update project."), fn command_id ->
        Projects.update_project(user, project.id, %{layout: layout}, command_id)
      end)
    end)
  end

  def layout(conn, _params),
    do: Shell.refuse(conn, %{message: gettext("Could not update project.")})

  def create_section(conn, %{"id" => id} = params) do
    with_project(conn, id, fn user, project ->
      attrs =
        %{"id" => params["section_id"], "name" => params["name"], "project_id" => project.id}
        |> Map.reject(fn {_key, value} -> is_nil(value) end)

      command_id = params["command_id"] || command_id()

      project_write(conn, user, project, gettext("Could not add the section."), fn _ ->
        Sections.create_section(user, attrs, command_id, unique_name: true)
      end)
    end)
  end

  def rename_section(conn, %{"id" => id, "section_id" => section_id, "name" => name}) do
    with_section(conn, id, section_id, fn user, project, section ->
      project_write(
        conn,
        user,
        project,
        gettext("Could not rename the section."),
        fn command_id ->
          Sections.rename_section(user, section.id, name, command_id, unique_name: true)
        end
      )
    end)
  end

  def move_section(conn, %{"id" => id, "section_id" => section_id} = params) do
    with_section(conn, id, section_id, fn user, project, section ->
      project_write(conn, user, project, gettext("Could not move the section."), fn command_id ->
        Sections.move_section(user, section.id, blank_nil(params["after_id"]), command_id)
      end)
    end)
  end

  def delete_section(conn, %{"id" => id, "section_id" => section_id}) do
    with_section(conn, id, section_id, fn user, project, section ->
      project_write(
        conn,
        user,
        project,
        gettext("Could not remove the section."),
        fn command_id ->
          Sections.delete_section(user, section.id, command_id)
        end
      )
    end)
  end

  defp with_section(conn, id, section_id, fun) do
    with_project(conn, id, fn user, project ->
      case Ecto.UUID.cast(section_id) == :error || Sections.get_section(user, section_id) do
        %{project_id: project_id} = section when project_id == project.id ->
          fun.(user, project, section)

        _missing ->
          Shell.refuse(conn, %{message: gettext("That section is not available.")})
      end
    end)
  end

  # A write to the project or its sections, answered with the page's
  # fresh props. A refused name says why, in the form's own words.
  defp project_write(conn, user, project, failure, fun) do
    case Shell.with_origin(conn, fn -> fun.(command_id()) end) do
      {:ok, _} ->
        json(conn, fresh(conn, user, project.id))

      {:error, :too_many_sections} ->
        Shell.refuse(conn, %{
          message: gettext("This project already has as many sections as it can.")
        })

      {:error, %Ecto.Changeset{errors: [{:name, _} | _]} = changeset} ->
        %{name: message} = Inertia.Errors.to_errors(changeset)
        Shell.refuse(conn, %{message: message})

      {:error, _} ->
        Shell.refuse(conn, %{message: failure})
    end
  end

  defp blank_nil(""), do: nil
  defp blank_nil(value), do: value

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

  # The JSON answer carries no flash, so it goes in the session for the
  # Review page the client visits next.
  defp after_review(conn, nil) do
    conn
    |> put_session("phoenix_flash", %{"info" => gettext("Every project due is reviewed.")})
    |> json(%{to: ~p"/review"})
  end

  defp after_review(conn, next), do: json(conn, %{to: ~p"/projects/#{next.id}?review=1"})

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
          Shell.leave(conn, :error, gettext("That project is not available."))
        end
    end
  end

  defp json?(conn), do: conn.method != "GET"

  # What a task write answers with: the props it may have changed.
  defp fresh(conn, user, project_id) do
    show = Shell.visibility(conn)

    %{
      tasks: task_props(user, project_id, show),
      done: done_props(user, project_id, show),
      sections: section_props(user, project_id),
      counts: Tasks.project_task_counts(user, project_id),
      project: project_props(user, project_id)
    }
  end

  defp task_props(user, project_id, show) do
    tasks = Tasks.list_project_tasks(user, project_id, show: show)
    MarskalWeb.TaskProps.rows(user, tasks, :outline)
  end

  defp section_props(user, project_id) do
    for section <- Sections.list_sections(user, project_id),
        do: %{id: section.id, name: section.name}
  end

  @done_days 7

  # The board's Done column (ADR 0041): Done root tasks, newest first,
  # each followed by its subtasks. Unless Done is shown, only those done in
  # the last 7 days of the user's calendar. A list has no Done column.
  defp done_props(user, project_id, show) do
    case Projects.get_project(user, project_id) do
      %{layout: :board} ->
        tasks = Tasks.list_project_tasks(user, project_id, show: Enum.uniq([:done | show]))
        since = if :done in show, do: nil, else: done_since(user)

        roots =
          tasks
          |> Enum.filter(
            &(is_nil(&1.parent_id) and &1.state == :done and
                (is_nil(since) or done_since?(&1, since)))
          )
          |> Enum.sort_by(&{&1.resolved_at || &1.updated_at, &1.id}, &(&1 >= &2))

        MarskalWeb.TaskProps.rows(user, roots ++ below(tasks, roots), :nested)

      _list ->
        []
    end
  end

  defp done_since(user) do
    zone = Marskal.Accounts.timezone(user)
    day = Date.add(Marskal.Dates.today(zone), 1 - @done_days)
    {since, _until} = Marskal.Dates.day_bounds(day, zone)
    since
  end

  defp done_since?(task, since),
    do: DateTime.compare(task.resolved_at || task.updated_at, since) != :lt

  # Every task below `roots`, each subtree in a row.
  defp below(tasks, roots) do
    children = Enum.group_by(tasks, & &1.parent_id)
    Enum.flat_map(roots, &descendants(children, &1.id))
  end

  defp descendants(children, id),
    do: Enum.flat_map(Map.get(children, id, []), &[&1 | descendants(children, &1.id)])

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
      layout: project.layout,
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
