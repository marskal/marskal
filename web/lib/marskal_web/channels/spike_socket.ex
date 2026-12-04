defmodule MarskalWeb.SpikeSocket do
  @moduledoc """
  Spike: the socket the Inertia pages listen on for changes. Signed in by
  the session cookie, as the LiveView socket is; no token in the page.
  """

  use Phoenix.Socket

  channel "changes:*", MarskalWeb.SpikeChangesChannel

  @impl true
  def connect(_params, socket, %{session: %{"user_token" => token}}) do
    case Marskal.Accounts.get_user_by_session_token(token) do
      {user, _inserted_at} -> {:ok, assign(socket, :user, user)}
      nil -> :error
    end
  end

  def connect(_params, _socket, _connect_info), do: :error

  @impl true
  def id(socket), do: "spike_socket:#{socket.assigns.user.id}"
end
