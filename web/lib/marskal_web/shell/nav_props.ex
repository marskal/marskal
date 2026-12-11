defmodule MarskalWeb.Shell.NavProps do
  @moduledoc """
  The sidebar's props: `Marskal.ProjectNav` as plain maps, for
  `assets/svelte/shell/Sidebar.svelte`.

  - `inbox_count`, `review_due`: the counts beside Inbox and Review. The
    tab bar reads `inbox_count` too.
  - `projects`, `tags`: the two outlines, flat, in outline order, each row
    with its depth (`MarskalWeb.NavOutline.project_rows/2` and `tag_rows/4`).
    A row is `%{type, id, label, depth, children, tone}`: `type` is
    `"folder"`, `"project"`, or `"tag"`; `children` says whether rows below
    it are in it; `tone` is `"done"`, `"dropped"`, `"deferred"`, or nil.
  - `empty`: no folders or projects to show.
  - `version`: the running release's, for the foot of the sidebar.
  """

  alias Marskal.ProjectNav
  alias MarskalWeb.NavOutline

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
      projects: nav |> NavOutline.project_rows(nil) |> Enum.map(&row/1),
      tags:
        nav.tags
        |> NavOutline.tag_rows(nil, &ProjectNav.tag_shown?(nav, &1.id))
        |> Enum.map(&row/1),
      version: to_string(Application.spec(:marskal, :vsn))
    }
  end

  @doc """
  Outline rows (`MarskalWeb.NavOutline.project_rows/2`, `tag_rows/4`) as
  props, for an outline on a page too: a folder's contents, a tag's tags.
  """
  def rows(rows), do: Enum.map(rows, &row/1)

  defp row(row) do
    %{
      type: Atom.to_string(row.type),
      id: row.id,
      label: row.label,
      depth: row.depth,
      children: row.children?,
      tone: row.tone && Atom.to_string(row.tone)
    }
  end
end
