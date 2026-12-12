defmodule MarskalWeb.ChangesSocket do
  @moduledoc """
  The socket the Inertia pages' live props listen on (ADR 0043), and the
  shell's search as the user types (`MarskalWeb.SearchChannel`). Signed in by
  the session cookie, as the LiveView socket is; no token in the page.
  """

  use Phoenix.Socket

  channel "changes:*", MarskalWeb.ChangesChannel
  channel "search:*", MarskalWeb.SearchChannel

  @impl true
  def connect(_params, socket, %{session: %{"user_token" => token}}) do
    case Marskal.Accounts.get_user_by_session_token(token) do
      {user, _inserted_at} -> {:ok, assign(socket, :user, user)}
      nil -> :error
    end
  end

  def connect(_params, _socket, _connect_info), do: :error

  @impl true
  def id(socket), do: "changes_socket:#{socket.assigns.user.id}"
end
