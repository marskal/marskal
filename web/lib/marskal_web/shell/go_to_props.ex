defmodule MarskalWeb.Shell.GoToProps do
  @moduledoc """
  Go to's targets and results as plain maps (ADR 0033), for the Inertia
  shell's dialog (`assets/svelte/shell/GoTo.svelte`) through
  `MarskalWeb.SearchChannel`. `targets/2` loads the views, folders,
  projects, and tags once; `results/2` matches and ranks them
  (`Marskal.GoTo`, `Marskal.PathSearch`) with no query. A blank query
  answers the views.
  """

  use Gettext, backend: MarskalWeb.Gettext

  alias Marskal.GoTo
  alias Marskal.GoTo.Target
  alias Marskal.ProjectNav

  @doc "What Go to searches: the views, then what the sidebar shows with `visibility`."
  def targets(user, visibility),
    do: views() ++ GoTo.targets(user, ProjectNav.build(user, visibility))

  @doc "The best matches for `query` among `targets`; the views for a blank one."
  def results(targets, query) do
    results =
      if String.trim(query) == "",
        do: Enum.filter(targets, &(&1.type == :view)),
        else: GoTo.run(targets, query)

    Enum.map(results, &target/1)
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
