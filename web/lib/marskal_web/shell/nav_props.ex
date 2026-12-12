defmodule MarskalWeb.Shell.NavProps do
  @moduledoc """
  The sidebar's props: `Marskal.ProjectNav` as plain maps, for
  `assets/svelte/shell/Sidebar.svelte`.

  - `inbox_count`, `review_due`: the counts beside Inbox and Review. The
    tab bar reads `inbox_count` too.
  - `projects`, `tags`: the two outlines, flat, in outline order, each row
    with its depth (`project_rows/2` and `tag_rows/3`). A row is
    `%{type, id, label, depth, children, tone}`: `type` is `"folder"`,
    `"project"`, or `"tag"`; `children` says whether rows below it are in
    it; `tone` is `"done"`, `"dropped"`, `"deferred"`, or nil.
  - `empty`: no folders or projects to show.
  - `version`: the running release's, for the foot of the sidebar.

  A folder's page and a tag's page show their contents as the same rows.
  """

  alias Marskal.Dates
  alias Marskal.ProjectFolders.ProjectFolder
  alias Marskal.ProjectNav
  alias Marskal.Projects.Project
  alias Marskal.Tags.Tree

  @doc """
  The change events that may change the sidebar: tasks for the inbox
  count, folders, projects, and tags for the outlines and the review count,
  and preferences for the day the review count is taken on.
  """
  def events, do: ~w(task project project_folder tag user_preferences)

  def build(user, visibility) do
    nav = ProjectNav.build(user, visibility)

    %{
      inbox_count: nav.inbox_count,
      review_due: nav.review_due,
      empty: ProjectNav.empty?(nav),
      projects: project_rows(nav, nil),
      tags: tag_rows(nav.tags, nil, &ProjectNav.tag_shown?(nav, &1.id)),
      version: to_string(Application.spec(:marskal, :vsn))
    }
  end

  @doc """
  The rows below folder id `folder_id` (`nil` for the top), each folder
  followed by what it holds.
  """
  def project_rows(nav, folder_id, depth \\ 0) do
    nav
    |> ProjectNav.children(folder_id)
    |> Enum.flat_map(fn
      %ProjectFolder{} = folder ->
        below = project_rows(nav, folder.id, depth + 1)
        [row("folder", folder.id, folder.name, depth, below != [], tone(folder)) | below]

      %Project{} = project ->
        [row("project", project.id, project.title, depth, false, tone(project))]
    end)
  end

  @doc """
  The rows below tag id `parent_id` (`nil` for the top) that `include?`
  keeps, each tag followed by its children.
  """
  def tag_rows(%Tree{} = tree, parent_id, include?, depth \\ 0) do
    tree
    |> Tree.children(parent_id)
    |> Enum.filter(include?)
    |> Enum.flat_map(fn tag ->
      below = tag_rows(tree, tag.id, include?, depth + 1)
      [row("tag", tag.id, tag.name, depth, below != [], tone(tag)) | below]
    end)
  end

  # Folders, projects, and tags alike; only a project can be deferred.
  defp tone(%{state: state}) when state in [:done, :dropped], do: Atom.to_string(state)

  defp tone(%Project{} = project) do
    if Dates.deferred?(project, DateTime.utc_now()), do: "deferred"
  end

  defp tone(_record), do: nil

  defp row(type, id, label, depth, children, tone) do
    %{type: type, id: id, label: label, depth: depth, children: children, tone: tone}
  end
end
