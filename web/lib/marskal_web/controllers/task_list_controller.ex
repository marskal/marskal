defmodule MarskalWeb.TaskListController do
  @moduledoc """
  What a task list on an Inertia page asks the server about its rows
  (ADR 0043).

  `lingering/2`: rows that left the list in a live update, which of them
  are there because they were resolved (done, dropped, or under a resolved
  task or project). The list keeps those until the user leaves, as the
  LiveView lists did (`MarskalWeb.TaskList.lingering/3`); the rest left
  for another reason, such as a move, and go.
  """

  use MarskalWeb, :controller

  alias Marskal.Tasks
  alias MarskalWeb.TaskProps

  @orders %{"flat" => :flat, "outline" => :outline, "nested" => :nested}

  def lingering(conn, %{"ids" => ids} = params) when is_list(ids) do
    user = conn.assigns.current_scope.user
    order = Map.get(@orders, params["mode"], :flat)
    ids = ids |> Enum.filter(&match?({:ok, _}, Ecto.UUID.cast(&1))) |> Enum.take(500)

    rows =
      case ids do
        [] ->
          []

        ids ->
          resolved = Tasks.resolved_ids(user, ids)
          tasks = user |> Tasks.get_tasks(ids) |> Enum.filter(&MapSet.member?(resolved, &1.id))
          TaskProps.rows(user, tasks, order)
      end

    json(conn, %{rows: rows})
  end

  def lingering(conn, _params),
    do: conn |> put_status(:unprocessable_entity) |> json(%{errors: %{ids: "must be a list"}})
end
