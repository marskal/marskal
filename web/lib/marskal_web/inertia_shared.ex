defmodule MarskalWeb.InertiaShared do
  @moduledoc """
  The props every Inertia page gets (ADR 0042). The persistent layout
  (`assets/svelte/shell/Shell.svelte`) reads them, beside the page's own.

  - `text`: the client catalogue (`MarskalWeb.ClientText`). A once prop,
    keyed by locale, so the client keeps it across visits.

  Signed in, also:

  - `user`: who is signed in, and the preferences the shell needs.
  - `visibility`: the kinds of resolved or deferred items shown
    (`MarskalWeb.Visibility`), from this browser's cookie.
  - `nav`: the sidebar (`MarskalWeb.Shell.NavProps`). Live.
  - `inspector`: the record the URL's `?task=`, `?project=`, `?folder=`, or
    `?tag=` selects, or nil (`MarskalWeb.Shell.InspectorProps`). Live.
  """

  @behaviour Plug

  import Inertia.Controller

  alias Marskal.Accounts.User
  alias MarskalWeb.Shell

  @impl true
  def init(opts), do: opts

  @impl true
  def call(conn, _opts) do
    locale = Gettext.get_locale(MarskalWeb.Gettext)

    conn
    |> assign_shared_prop(
      :text,
      inertia_once(fn -> MarskalWeb.ClientText.catalogue() end, as: "text:#{locale}")
    )
    |> signed_in()
  end

  defp signed_in(%{assigns: %{current_scope: %{user: %User{} = user}}} = conn) do
    visibility = Shell.visibility(conn)
    selection = Shell.selection(conn.query_params)
    channel = Shell.channel(user)

    conn
    |> assign_shared_prop(:user, Shell.user_props(user))
    |> assign_shared_prop(:visibility, Enum.map(visibility, &Atom.to_string/1))
    |> assign_shared_prop(
      :nav,
      inertia_live(fn -> Shell.NavProps.build(user, visibility) end,
        on: Shell.NavProps.events(),
        channel: channel
      )
    )
    |> assign_shared_prop(
      :inspector,
      inertia_live(fn -> Shell.InspectorProps.build(user, selection) end,
        on: Shell.InspectorProps.events(),
        channel: channel
      )
    )
  end

  defp signed_in(conn), do: conn
end
