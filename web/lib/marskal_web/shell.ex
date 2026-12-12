defmodule MarskalWeb.Shell do
  @moduledoc """
  What the Inertia pages share around the page (ADR 0043): the persistent
  layout's props (`MarskalWeb.InertiaShared`), the inspector selection, and
  helpers for the shell's JSON endpoints.

  ## Writes

  A shell write (the sidebar, the inspector, quick capture) is a JSON POST
  that runs through the contexts in `with_origin/2` and answers with the
  props it may have changed, as the pages' writes do. The client then
  reloads the page's live props (`write(url, body, { reload: true })` in
  `lib/live.ts`), since a change made in the shell may show in the page.
  """

  import Plug.Conn

  alias Marskal.Accounts
  alias MarskalWeb.Visibility

  @selection_keys ~w(task project folder tag)

  @doc "The topic live props listen on: the user's changes."
  def channel(user), do: "changes:#{user.id}"

  @doc "Every event the changes channel pushes: one per entity type."
  def all_events,
    do: ~w(task project project_folder tag recurrence_series user_preferences import_batch)

  @doc "The kinds of resolved or deferred items shown, from the cookie."
  def visibility(conn) do
    conn
    |> fetch_cookies()
    |> Visibility.session()
    |> Map.fetch!("visibility")
    |> Visibility.parse()
  end

  @doc "The selection the query names: `%{type: :task, id: id}` or nil."
  def selection(query) when is_map(query) do
    Enum.find_value(@selection_keys, fn key ->
      case query[key] do
        id when is_binary(id) and id != "" -> %{type: String.to_existing_atom(key), id: id}
        _ -> nil
      end
    end)
  end

  @doc "The signed-in user, for the shell."
  def user_props(user) do
    prefs = Accounts.preferences(user)

    %{
      id: user.id,
      email: user.email,
      name: user.name,
      initials: Marskal.Accounts.User.initials(user),
      accent: Marskal.Accents.pick(user.id),
      superuser: user.superuser,
      keymap: prefs.keymap,
      week_start: prefs.week_start,
      locale: prefs.locale,
      timezone: prefs.timezone,
      home: home_view(prefs.home_view)
    }
  end

  # The home view (ADR 0023), keyed as the client's paths are.
  defp home_view(:open_tasks), do: "open"
  defp home_view(view), do: Atom.to_string(view)

  @doc """
  Runs `fun` with the changes it makes marked as the requesting page's
  (`Marskal.Changes.with_origin/2`), so that page skips their echo.
  """
  def with_origin(conn, fun),
    do: Marskal.Changes.with_origin(Inertia.Live.socket_id(conn), fun)

  @doc """
  The page's title: in the root layout on a full load, and as the `title`
  prop, which the shell puts in the tab on an Inertia visit.
  """
  def page_title(conn, title) do
    conn
    |> Plug.Conn.assign(:page_title, title)
    |> Inertia.Controller.assign_prop(:title, title)
  end

  @doc "A 422 answer naming what went wrong, by field."
  def refuse(conn, errors) when is_map(errors) do
    conn |> put_status(:unprocessable_entity) |> Phoenix.Controller.json(%{errors: errors})
  end

  @doc """
  Leaves a page whose record is not there, for the user's home view,
  saying `message` (flash `kind`). An Inertia visit or live reload goes to
  the Inertia home page, so the client gets an Inertia page and not the
  LiveView one as an answer; a full load goes where `/` does.
  """
  def leave(conn, kind, message) do
    conn = Phoenix.Controller.put_flash(conn, kind, message)

    if conn.private[:inertia_request],
      do: Phoenix.Controller.redirect(conn, to: home_path(conn.assigns.current_scope.user)),
      else: MarskalWeb.UserAuth.redirect_home(conn)
  end

  @doc "The Inertia page of the user's home view (ADR 0023)."
  def home_path(user), do: "/next" <> MarskalWeb.UserAuth.signed_in_path(user)

  @doc "Whether the request is a live reload of props on a page already open."
  def reload?(conn), do: get_req_header(conn, "x-inertia-partial-data") != []
end
