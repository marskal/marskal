defmodule MarskalWeb.InertiaShared do
  @moduledoc """
  The props every Inertia page gets (ADR 0042).

  - `text`: the client catalogue (`MarskalWeb.ClientText`). A once prop,
    keyed by locale, so the client keeps it across visits and fetches it
    again only when the locale changes.
  """

  @behaviour Plug

  import Inertia.Controller

  @impl true
  def init(opts), do: opts

  @impl true
  def call(conn, _opts) do
    locale = Gettext.get_locale(MarskalWeb.Gettext)

    assign_shared_prop(
      conn,
      :text,
      inertia_once(fn -> MarskalWeb.ClientText.catalogue() end, as: "text:#{locale}")
    )
  end
end
