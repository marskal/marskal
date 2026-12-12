defmodule MarskalWeb.Visibility do
  @moduledoc """
  Which resolved and deferred rows this browser shows.

  The choice is a list of `:done`, `:dropped`, and `:deferred`, in that
  order, defaulting to none of them; it is what the contexts take as
  `show:`. It is this browser's, not a user preference, and not synced
  (ADR 0023).

  One cookie holds it, which the shell's toggles write
  (`assets/svelte/shell/VisibilityToggle.svelte`).
  """

  import Plug.Conn, only: [fetch_cookies: 1]

  @cookie "marskal_visibility"
  @kinds [:done, :dropped, :deferred]

  @doc "The choice the request's cookie holds."
  def from_conn(conn), do: parse(fetch_cookies(conn).cookies[@cookie])

  def parse(raw) when is_binary(raw) do
    chosen = raw |> String.split(",", trim: true) |> Enum.map(&String.trim/1)
    Enum.filter(@kinds, &(Atom.to_string(&1) in chosen))
  end

  def parse(_raw), do: []
end
