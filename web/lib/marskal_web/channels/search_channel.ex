defmodule MarskalWeb.SearchChannel do
  @moduledoc """
  Search for the Inertia shell as the user types: Go to (ADR 0033) and the
  inspector's Location field. Each loads its targets once, when the dialog
  or field opens (`"go_to:open"`, `"location:open"`), and keeps them in
  this process; each key (`"go_to:query"`, `"location:query"`) matches them
  in memory with no database query, as the LiveView components did in
  theirs. Over the page's socket, so a key costs one message each way.
  """

  use Phoenix.Channel

  alias Marskal.Tasks
  alias MarskalWeb.Shell.{GoToProps, InspectorProps}
  alias MarskalWeb.Visibility

  @impl true
  def join("search:" <> user_id, _params, socket) do
    user = socket.assigns.user

    if user_id == user.id do
      Marskal.DateFormat.put_locale(user)
      {:ok, assign(socket, go_to: nil, locations: nil)}
    else
      {:error, %{reason: "unauthorized"}}
    end
  end

  @impl true
  def handle_in("go_to:open", params, socket) do
    visibility = Visibility.parse(params["visibility"])
    targets = GoToProps.targets(socket.assigns.user, visibility)
    {:reply, {:ok, %{results: GoToProps.results(targets, "")}}, assign(socket, :go_to, targets)}
  end

  # A query before its open, such as after a reconnect, asks the client to
  # open again.
  def handle_in(event, _params, socket)
      when (event == "go_to:query" and is_nil(socket.assigns.go_to)) or
             (event == "location:query" and is_nil(socket.assigns.locations)),
      do: {:reply, {:error, %{reason: "closed"}}, socket}

  def handle_in("go_to:query", params, socket) do
    {:reply, {:ok, %{results: GoToProps.results(socket.assigns.go_to, query(params))}}, socket}
  end

  def handle_in("location:open", %{"task_id" => id}, socket) when is_binary(id) do
    user = socket.assigns.user

    with {:ok, _} <- Ecto.UUID.cast(id), %{} = task <- Tasks.get_task(user, id) do
      targets = InspectorProps.location_targets(user, task)
      results = InspectorProps.locations(targets, query(%{}))
      {:reply, {:ok, %{results: results}}, assign(socket, :locations, targets)}
    else
      _ -> {:reply, {:error, %{reason: "not_found"}}, assign(socket, :locations, nil)}
    end
  end

  def handle_in("location:query", params, socket) do
    {:reply, {:ok, %{results: InspectorProps.locations(socket.assigns.locations, query(params))}},
     socket}
  end

  defp query(%{"query" => query}) when is_binary(query), do: query
  defp query(_params), do: ""
end
