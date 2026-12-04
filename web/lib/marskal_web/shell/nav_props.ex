defmodule MarskalWeb.Shell.NavProps do
  @moduledoc """
  The sidebar's props: `Marskal.ProjectNav` as plain maps.
  """

  @doc "The change events that may change the sidebar."
  def events, do: ~w(task project project_folder tag)

  def build(user, visibility) do
    nav = Marskal.ProjectNav.build(user, visibility)
    %{inbox_count: nav.inbox_count, review_due: nav.review_due}
  end
end
