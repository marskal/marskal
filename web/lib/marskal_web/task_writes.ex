defmodule MarskalWeb.TaskWrites do
  @moduledoc """
  The writes a task list makes (`assets/svelte/components/tasks/`), shared
  by the Inertia pages that show one: add, check off, drop, reopen, flag,
  and move. A page's controller exposes them under its own path and passes
  `fresh`, which builds that page's props after the write, so each is one
  round trip (ADR 0043). Changes are marked with the page's socket id
  (`MarskalWeb.Shell.with_origin/2`), so its live props skip their echo.

  The client names a new task (ADR 0011), so the row it shows at once is
  the real one, and names the command, so an add sent twice is one task
  (ADR 0014). The other writes get their command id here.
  """

  use Gettext, backend: MarskalWeb.Gettext

  import Phoenix.Controller, only: [json: 2]

  alias Marskal.Tasks
  alias MarskalWeb.Shell

  @place_keys ~w(parent_id after_id before_id section_id)

  @doc """
  Adds a task: `title`, the client's `task_id` and `command_id`, and where
  in the outline (`parent_id`, then `after_id` or `before_id`, and a
  project's `section_id`, ADR 0041). `attrs` is
  where the page files it, such as `%{"project_id" => id}`, and wins over
  the client's. `opts` go to `Marskal.Tasks.create_task/4`, such as
  `place: :last`, except `insert:`, a function that saves the task in
  its place, for a page that adds something around it, such as its tag.
  """
  def create(conn, params, attrs, fresh, opts \\ []) do
    {insert, opts} = Keyword.pop(opts, :insert)
    user = conn.assigns.current_scope.user

    task_attrs =
      params
      |> Map.take(@place_keys)
      |> Map.merge(%{"id" => params["task_id"], "title" => params["title"]})
      |> Map.merge(attrs)
      |> Map.reject(fn {_key, value} -> is_nil(value) end)

    command_id = params["command_id"] || Ecto.UUID.generate(version: 7)

    conn
    |> Shell.with_origin(fn ->
      if insert,
        do: insert.(user, task_attrs, command_id),
        else: Tasks.create_task(user, task_attrs, command_id, opts)
    end)
    |> case do
      {:ok, _task} -> json(conn, fresh.())
      {:error, %Ecto.Changeset{} = changeset} -> refuse(conn, Inertia.Errors.to_errors(changeset))
      {:error, _} -> refuse(conn, %{title: gettext("Could not add the task.")})
    end
  end

  @doc "Sets a task's state: `done`, `dropped`, or `to_do` (ADR 0008)."
  def state(conn, task_id, state, fresh) when state in ~w(done dropped to_do) do
    update(conn, task_id, %{state: String.to_existing_atom(state)}, fresh)
  end

  def state(conn, _task_id, _state, _fresh), do: refuse(conn, %{state: failed()})

  @doc "Sets a task's own flag (ADR 0025)."
  def flag(conn, task_id, flagged, fresh) when is_boolean(flagged),
    do: update(conn, task_id, %{flagged: flagged}, fresh)

  def flag(conn, _task_id, _flagged, _fresh), do: refuse(conn, %{flagged: failed()})

  @doc """
  Moves a task under `parent_id`, right after `after_id` (either nil), as
  a drop, an indent or outdent, or a move among siblings does. Its
  subtasks come along (ADR 0009).

  On a board (ADR 0041), `section_id` (nil: the backlog) is the column a
  card goes first in, and `state: "to_do"` reopens a Done card dropped on
  a column, in the same command.
  """
  def place(conn, task_id, params, fresh) do
    user = conn.assigns.current_scope.user

    opts =
      [
        section_id: Map.fetch(params, "section_id"),
        attrs: if(params["state"] == "to_do", do: {:ok, %{state: :to_do}}, else: :error)
      ]
      |> Enum.flat_map(fn
        {key, {:ok, value}} -> [{key, blank_nil(value)}]
        {_key, :error} -> []
      end)

    case Keyword.get(opts, :section_id) do
      nil ->
        place(conn, user, task_id, params, opts, fresh)

      id ->
        if Ecto.UUID.cast(id) == :error,
          do: refuse_place(conn),
          else: place(conn, user, task_id, params, opts, fresh)
    end
  end

  defp place(conn, user, task_id, params, opts, fresh) do
    conn
    |> Shell.with_origin(fn ->
      Tasks.place_task(
        user,
        task_id,
        blank_nil(params["parent_id"]),
        blank_nil(params["after_id"]),
        Ecto.UUID.generate(version: 7),
        opts
      )
    end)
    |> case do
      {:ok, _task} -> json(conn, fresh.())
      {:error, _} -> refuse_place(conn)
    end
  end

  defp refuse_place(conn), do: refuse(conn, %{place: gettext("Could not move that task there.")})

  defp update(conn, task_id, attrs, fresh) do
    user = conn.assigns.current_scope.user

    conn
    |> Shell.with_origin(fn ->
      Tasks.update_task(user, task_id, attrs, Ecto.UUID.generate(version: 7))
    end)
    |> case do
      {:ok, _task} -> json(conn, fresh.())
      # Deleted elsewhere, or never the user's.
      {:error, :not_found} -> refuse(conn, %{message: gettext("That task is not available.")})
      {:error, _} -> refuse(conn, %{message: failed()})
    end
  end

  defp failed, do: gettext("Could not update task.")

  defp refuse(conn, errors), do: Shell.refuse(conn, errors)

  defp blank_nil(""), do: nil
  defp blank_nil(value), do: value

  @doc """
  A task list page's props after a write: its rows, which `rows` builds
  from the user and what the page shows, and the sidebar, whose counts the
  write may change.
  """
  def fresh(conn, rows) do
    user = conn.assigns.current_scope.user
    show = Shell.visibility(conn)
    %{tasks: rows.(user, show), nav: MarskalWeb.Shell.NavProps.build(user, show)}
  end
end
