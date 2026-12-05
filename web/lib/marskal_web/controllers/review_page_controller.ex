defmodule MarskalWeb.ReviewPageController do
  @moduledoc """
  The Review page (ADR 0026) as an Inertia response, rendered by
  `assets/svelte/pages/Review/Index.svelte`. It calls the same context
  functions as `MarskalWeb.ReviewLive`: the projects due for review, by
  next review day, then in sidebar order, and the Inbox count.

  The page makes no writes: marking a project reviewed happens on the
  project, after looking it over (the inspector's review panel,
  `MarskalWeb.Shell.InspectorController.reviewed/2`). Both props are live,
  so a project reviewed, deferred, or given a next action elsewhere moves
  here too.
  """

  use MarskalWeb, :controller

  import Inertia.Controller

  alias Marskal.Review
  alias MarskalWeb.Shell

  def index(conn, _params) do
    user = conn.assigns.current_scope.user
    channel = Shell.channel(user)

    conn
    |> assign(:page_title, gettext("Review"))
    |> assign_prop(:current, %{nav: "review"})
    |> assign_prop(
      :rows,
      inertia_live(fn -> rows(user) end,
        on: ["project", "project_folder", "task", "tag", "user_preferences"],
        channel: channel
      )
    )
    |> assign_prop(
      :inbox_count,
      inertia_live(fn -> Marskal.Tasks.count_inbox(user) end, on: ["task"], channel: channel)
    )
    |> render_inertia("Review/Index")
  end

  @doc "The projects due for review, as the page's rows."
  def rows(user) do
    zone = Marskal.Accounts.timezone(user)

    for row <- Review.due(user) do
      %{
        id: row.project.id,
        title: row.project.title,
        folder: row.folder && row.folder.name,
        deferral: if(row.deferred?, do: deferral(row.project, zone)),
        stalled: row.stalled?
      }
    end
  end

  defp deferral(%{deferred_indefinitely: true}, _zone), do: gettext("Deferred")

  defp deferral(%{defer_until: until}, zone) do
    gettext("Deferred until %{day}",
      day: MarskalWeb.DateFields.short(until, :defer_until, zone)
    )
  end
end
