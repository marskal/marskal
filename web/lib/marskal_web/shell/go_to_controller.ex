defmodule MarskalWeb.Shell.GoToController do
  @moduledoc """
  Go to's search (ADR 0033), for the Inertia shell's dialog
  (`assets/svelte/shell/GoTo.svelte`). The server matches and ranks
  (`Marskal.GoTo`, `Marskal.PathSearch`): each query loads the user's
  folders, projects, and tags, and answers the best matches as plain maps.
  A blank query answers the views.
  """

  use MarskalWeb, :controller

  alias Marskal.GoTo
  alias Marskal.GoTo.Target
  alias Marskal.ProjectNav
  alias MarskalWeb.Shell

  def index(conn, params) do
    user = conn.assigns.current_scope.user

    query =
      case params["query"] do
        query when is_binary(query) -> query
        _ -> ""
      end

    results =
      if String.trim(query) == "" do
        views()
      else
        shown = ProjectNav.build(user, Shell.visibility(conn))
        GoTo.run(views() ++ GoTo.targets(user, shown), query)
      end

    json(conn, %{results: Enum.map(results, &target/1)})
  end

  defp target(%Target{} = target) do
    %{
      type: Atom.to_string(target.type),
      id: to_string(target.id),
      path: target.path,
      state: target.state && to_string(target.state),
      hidden: target.hidden
    }
  end

  # The views, keyed as the client links them.
  defp views do
    [
      {:inbox, gettext("Inbox")},
      {:open, gettext("Open")},
      {:agenda, gettext("Agenda")},
      {:flagged, gettext("Flagged")},
      {:review, gettext("Review")},
      {:untagged, gettext("Untagged")},
      {:import, gettext("Import")},
      {:settings, gettext("Settings")}
    ]
    |> Enum.map(fn {id, name} -> %Target{type: :view, id: id, path: [name]} end)
  end
end
