defmodule MarskalWeb.SpikeChangesChannel do
  @moduledoc """
  Spike: tells an Inertia page that the user's data changed, from the same
  broadcasts a LiveView gets (`Marskal.Changes`). The page reloads the props
  that may show it; the event carries no data of its own.
  """

  use Phoenix.Channel

  @impl true
  def join("changes", _params, socket) do
    Marskal.Changes.subscribe(socket.assigns.user)
    {:ok, socket}
  end

  @impl true
  def handle_info({:marskal_change, type, id}, socket) do
    push(socket, "change", %{type: to_string(type), id: id})
    {:noreply, socket}
  end
end
