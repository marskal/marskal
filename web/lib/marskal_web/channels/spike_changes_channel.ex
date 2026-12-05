defmodule MarskalWeb.SpikeChangesChannel do
  @moduledoc """
  Spike: the channel Inertia's live props listen on (`inertia_live/2`), fed
  by the broadcasts a LiveView gets (`Marskal.Changes`). Each change is
  pushed as an event named for its entity type ("task", "project", …), so a
  prop reloads only for the types that may change it. The connection that
  made the change skips it (`Inertia.Live.to_others/2`).
  """

  use Phoenix.Channel

  @impl true
  def join("changes:" <> user_id, _params, socket) do
    user = socket.assigns.user

    if user_id == user.id do
      Marskal.Changes.subscribe(user, origin: true)
      {:ok, socket}
    else
      {:error, %{reason: "unauthorized"}}
    end
  end

  @impl true
  def handle_info({:marskal_change, type, id, origin}, socket) do
    payload = Inertia.Live.to_others(%{"type" => to_string(type), "id" => id}, origin)
    push(socket, to_string(type), payload)
    {:noreply, socket}
  end
end
