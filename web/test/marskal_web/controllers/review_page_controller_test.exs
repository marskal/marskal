defmodule MarskalWeb.ReviewPageControllerTest do
  use MarskalWeb.ConnCase, async: true

  import Inertia.Testing
  import Marskal.AccountsFixtures

  alias Marskal.Dates
  alias Marskal.Projects
  alias Marskal.Tasks

  setup %{conn: conn} do
    user = user_fixture()
    %{conn: log_in_user(conn, user), user: user, today: Dates.today("Europe/Copenhagen")}
  end

  test "lists the projects due, with their facts, and the Inbox count", %{
    conn: conn,
    user: user,
    today: today
  } do
    {:ok, folder} = Marskal.ProjectFolders.create_folder(user, %{name: "Home"}, command())
    stalled = due!(user, "Garden", Date.add(today, -3), %{project_folder_id: folder.id})
    paused = due!(user, "Taxes", today, %{deferred_indefinitely: true})
    _later = due!(user, "Later", Date.add(today, 2))
    {:ok, _} = Tasks.create_task(user, %{title: "Milk"}, command())

    conn = get(conn, ~p"/next/review")

    assert inertia_component(conn) == "Review/Index"
    props = inertia_props(conn)
    assert props.current == %{nav: "review"}
    assert props.inbox_count == 1

    stalled_id = stalled.id
    paused_id = paused.id

    assert [
             %{id: ^stalled_id, title: "Garden", folder: "Home", deferral: nil, stalled: true},
             %{id: ^paused_id, title: "Taxes", folder: nil, deferral: "Deferred", stalled: false}
           ] = props.rows
  end

  test "a project marked reviewed leaves the list", %{conn: conn, user: user, today: today} do
    project = due!(user, "Garden", today)

    conn =
      post(conn, ~p"/next/shell/inspector/project/#{project.id}/review/done", %{})

    assert json_response(conn, 200)
    assert inertia_props(get(recycle(conn), ~p"/next/review")).rows == []
  end

  test "an empty list when nothing is due", %{conn: conn} do
    props = conn |> get(~p"/next/review") |> inertia_props()
    assert props.rows == []
    assert props.inbox_count == 0
  end

  test "shows only the user's own projects", %{conn: conn, today: today} do
    other = user_fixture()
    _theirs = due!(other, "Theirs", today)
    {:ok, _} = Tasks.create_task(other, %{title: "Their milk"}, command())

    props = conn |> get(~p"/next/review") |> inertia_props()
    assert props.rows == []
    assert props.inbox_count == 0
  end

  defp due!(user, title, day, attrs \\ %{}) do
    {:ok, project} = Projects.create_project(user, Map.put(attrs, :title, title), command())
    {:ok, project} = Projects.update_project(user, project.id, %{next_review_on: day}, command())
    project
  end

  defp command, do: Ecto.UUID.generate(version: 7)
end
