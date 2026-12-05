defmodule MarskalWeb.FolderPageControllerTest do
  use MarskalWeb.ConnCase, async: true

  import Inertia.Testing
  import Marskal.AccountsFixtures

  alias Marskal.ProjectFolders
  alias Marskal.Projects

  setup %{conn: conn} do
    user = user_fixture()
    {:ok, folder} = ProjectFolders.create_folder(user, %{"name" => "Work"}, command())
    %{conn: log_in_user(conn, user), user: user, folder: folder}
  end

  test "the folder and what it holds, one outline by rank", %{
    conn: conn,
    user: user,
    folder: folder
  } do
    {:ok, sub} =
      ProjectFolders.create_folder(
        user,
        %{"name" => "Clients", "parent_id" => folder.id},
        command()
      )

    {:ok, _} =
      Projects.create_project(
        user,
        %{"title" => "Acme", "project_folder_id" => sub.id},
        command()
      )

    {:ok, _} =
      Projects.create_project(
        user,
        %{"title" => "Hiring", "project_folder_id" => folder.id},
        command()
      )

    conn = get(conn, ~p"/next/folders/#{folder.id}")

    assert inertia_component(conn) == "Folders/Show"
    props = inertia_props(conn)
    assert props.current == %{nav: "folder", id: folder.id}
    assert %{name: "Work", state: :active, parent_path: []} = props.folder

    assert [
             %{type: "folder", label: "Clients", depth: 0, children: true},
             %{type: "project", label: "Acme", depth: 1},
             %{type: "project", label: "Hiring", depth: 0}
           ] = props.rows

    assert inertia_props(get(recycle(conn), ~p"/next/folders/#{sub.id}")).folder.parent_path ==
             ["Work"]
  end

  test "follow the browser's visibility: done projects only when shown",
       %{conn: conn, user: user, folder: folder} do
    {:ok, project} =
      Projects.create_project(
        user,
        %{"title" => "Old", "project_folder_id" => folder.id},
        command()
      )

    {:ok, _} = Projects.complete_project(user, project.id, command())

    assert inertia_props(get(conn, ~p"/next/folders/#{folder.id}")).rows == []

    conn =
      conn
      |> put_req_cookie("marskal_visibility", "done")
      |> get(~p"/next/folders/#{folder.id}")

    assert [%{label: "Old", tone: "done"}] = inertia_props(conn).rows
  end

  test "drop, activate, and add a folder and a project, each answering with fresh props",
       %{conn: conn, user: user, folder: folder} do
    conn = post(conn, ~p"/next/folders/#{folder.id}/state", %{state: "dropped"})
    assert %{"folder" => %{"state" => "dropped"}, "nav" => _} = json_response(conn, 200)

    conn = post(recycle(conn), ~p"/next/folders/#{folder.id}/state", %{state: "active"})
    assert %{"folder" => %{"state" => "active"}} = json_response(conn, 200)
    assert ProjectFolders.get_folder(user, folder.id).state == :active

    conn = post(recycle(conn), ~p"/next/folders/#{folder.id}/folders", %{name: "Clients"})
    assert %{"rows" => [%{"label" => "Clients"}]} = json_response(conn, 200)

    conn = post(recycle(conn), ~p"/next/folders/#{folder.id}/projects", %{title: "Hiring"})

    assert %{"rows" => [%{"label" => "Clients"}, %{"label" => "Hiring", "type" => "project"}]} =
             json_response(conn, 200)

    conn = post(recycle(conn), ~p"/next/folders/#{folder.id}/projects", %{title: ""})
    assert %{"errors" => %{"title" => _}} = json_response(conn, 422)
  end

  test "another user's folder goes home on a visit, and refuses writes", %{conn: conn} do
    other = user_fixture()
    {:ok, theirs} = ProjectFolders.create_folder(other, %{"name" => "Theirs"}, command())

    assert get(conn, ~p"/next/folders/#{theirs.id}") |> redirected_to() =~ "/"

    for {path, body} <- [
          {~p"/next/folders/#{theirs.id}/state", %{state: "dropped"}},
          {~p"/next/folders/#{theirs.id}/folders", %{name: "Sneak"}},
          {~p"/next/folders/#{theirs.id}/projects", %{title: "Sneak"}}
        ] do
      assert %{"errors" => _} = conn |> post(path, body) |> json_response(422)
    end

    assert ProjectFolders.get_folder(other, theirs.id).state == :active
    assert Projects.list_open(other) == []
  end

  defp command, do: Ecto.UUID.generate(version: 7)
end
