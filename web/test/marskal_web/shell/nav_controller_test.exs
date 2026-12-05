defmodule MarskalWeb.Shell.NavControllerTest do
  use MarskalWeb.ConnCase, async: true

  import Inertia.Testing
  import Marskal.AccountsFixtures

  alias Marskal.ProjectFolders
  alias Marskal.Projects
  alias Marskal.Tags
  alias Marskal.Tasks
  alias MarskalWeb.Shell.NavProps

  setup %{conn: conn} do
    user = user_fixture()
    conn = conn |> log_in_user(user) |> put_req_header("accept", "application/json")
    %{conn: conn, user: user}
  end

  describe "props" do
    test "the sidebar's outlines, counts, and version, as plain maps", %{conn: conn, user: user} do
      {:ok, work} = ProjectFolders.create_folder(user, %{"name" => "Work"}, command())
      {:ok, _empty} = ProjectFolders.create_folder(user, %{"name" => "Empty"}, command())

      {:ok, launch} =
        Projects.create_project(
          user,
          %{"title" => "Launch", "project_folder_id" => work.id},
          command()
        )

      {:ok, home} = Tags.create_tag(user, %{"name" => "Home"}, command())

      {:ok, _garden} =
        Tags.create_tag(user, %{"name" => "Garden", "parent_id" => home.id}, command())

      {:ok, _task} = Tasks.create_task(user, %{"title" => "Call", "inbox" => true}, command())

      conn = conn |> put_req_header("accept", "text/html") |> get(~p"/next/projects/#{launch.id}")
      nav = inertia_props(conn).nav

      assert nav.inbox_count == 1
      assert nav.review_due == 0
      assert nav.empty == false
      assert nav.version == to_string(Application.spec(:marskal, :vsn))

      assert [
               %{type: "folder", label: "Work", depth: 0, children: true, tone: nil},
               %{type: "project", label: "Launch", depth: 1, children: false},
               %{type: "folder", label: "Empty", depth: 0, children: false}
             ] = nav.projects

      assert [
               %{type: "tag", label: "Home", depth: 0, children: true},
               %{type: "tag", label: "Garden", depth: 1, children: false}
             ] = nav.tags
    end

    test "a resolved project is shown only when visibility asks, with its tone", %{user: user} do
      {:ok, project} = Projects.create_project(user, %{"title" => "Old"}, command())
      {:ok, _} = Projects.complete_project(user, project.id, command())

      assert %{projects: [], empty: true} = NavProps.build(user, [])
      assert %{projects: [%{label: "Old", tone: "done"}]} = NavProps.build(user, [:done])
    end

    test "listens for every change the sidebar shows" do
      assert ~w(task project project_folder tag user_preferences) -- NavProps.events() == []
    end
  end

  describe "moves" do
    test "the outline keys indent, outdent, and move rows; each answers the fresh nav",
         %{conn: conn, user: user} do
      {:ok, work} = ProjectFolders.create_folder(user, %{"name" => "Work"}, command())
      {:ok, launch} = Projects.create_project(user, %{"title" => "Launch"}, command())

      conn =
        post(conn, ~p"/next/shell/nav/move", %{move: "indent", type: "project", id: launch.id})

      assert %{"nav" => %{"projects" => [_, %{"id" => id, "depth" => 1}]}} =
               json_response(conn, 200)

      assert id == launch.id
      assert Projects.get_project(user, launch.id).project_folder_id == work.id

      conn =
        post(recycle(conn), ~p"/next/shell/nav/move", %{
          move: "outdent",
          type: "project",
          id: launch.id
        })

      assert json_response(conn, 200)
      assert Projects.get_project(user, launch.id).project_folder_id == nil

      conn =
        post(recycle(conn), ~p"/next/shell/nav/move", %{
          move: "up",
          type: "project",
          id: launch.id
        })

      assert %{"nav" => %{"projects" => [%{"label" => "Launch"}, %{"label" => "Work"}]}} =
               json_response(conn, 200)
    end

    test "a move with nowhere to go changes nothing and answers the nav", %{
      conn: conn,
      user: user
    } do
      {:ok, tag} = Tags.create_tag(user, %{"name" => "Home"}, command())

      conn = post(conn, ~p"/next/shell/nav/move", %{move: "indent", type: "tag", id: tag.id})

      assert %{"nav" => %{"tags" => [%{"label" => "Home", "depth" => 0}]}} =
               json_response(conn, 200)
    end

    test "a drop places a tag or a folder", %{conn: conn, user: user} do
      {:ok, work} = ProjectFolders.create_folder(user, %{"name" => "Work"}, command())
      {:ok, launch} = Projects.create_project(user, %{"title" => "Launch"}, command())
      {:ok, home} = Tags.create_tag(user, %{"name" => "Home"}, command())
      {:ok, garden} = Tags.create_tag(user, %{"name" => "Garden"}, command())

      conn =
        post(conn, ~p"/next/shell/nav/place", %{
          type: "tag",
          id: garden.id,
          parent_id: home.id,
          after_type: nil,
          after_id: nil
        })

      assert %{"nav" => %{"tags" => [_, %{"label" => "Garden", "depth" => 1}]}} =
               json_response(conn, 200)

      assert Tags.get_tag(user, garden.id).parent_id == home.id

      conn =
        post(recycle(conn), ~p"/next/shell/nav/place", %{
          type: "folder",
          id: work.id,
          parent_id: nil,
          after_type: "project",
          after_id: launch.id
        })

      assert %{"nav" => %{"projects" => [%{"label" => "Launch"}, %{"label" => "Work"}]}} =
               json_response(conn, 200)
    end

    test "a project takes nothing inside it", %{conn: conn, user: user} do
      {:ok, launch} = Projects.create_project(user, %{"title" => "Launch"}, command())
      {:ok, report} = Projects.create_project(user, %{"title" => "Report"}, command())

      conn =
        post(conn, ~p"/next/shell/nav/place", %{
          type: "project",
          id: report.id,
          parent_id: launch.id,
          after_type: nil,
          after_id: nil
        })

      assert %{"errors" => %{"move" => "Could not move that there."}} = json_response(conn, 422)
      assert Projects.get_project(user, report.id).project_folder_id == nil
    end

    test "another user's rows are refused", %{conn: conn} do
      other = user_fixture()
      {:ok, folder} = ProjectFolders.create_folder(other, %{"name" => "Theirs"}, command())
      {:ok, _} = ProjectFolders.create_folder(other, %{"name" => "Above"}, command())
      {:ok, tag} = Tags.create_tag(other, %{"name" => "Theirs"}, command())

      conn = post(conn, ~p"/next/shell/nav/move", %{move: "up", type: "folder", id: folder.id})
      assert %{"errors" => %{"move" => _}} = json_response(conn, 422)

      conn =
        post(recycle(conn), ~p"/next/shell/nav/place", %{
          type: "tag",
          id: tag.id,
          parent_id: nil,
          after_type: nil,
          after_id: nil
        })

      assert %{"errors" => %{"move" => _}} = json_response(conn, 422)
      assert Tags.get_tag(other, tag.id).rank == tag.rank
    end
  end

  describe "new folders and tags" do
    test "a new folder answers its id and the nav", %{conn: conn, user: user} do
      conn = post(conn, ~p"/next/shell/nav/folders", %{name: "Home"})

      assert %{"created" => %{"type" => "folder", "id" => id}, "nav" => %{"projects" => [row]}} =
               json_response(conn, 200)

      assert row["id"] == id
      assert ProjectFolders.get_folder(user, id).name == "Home"
    end

    test "a blank folder is refused", %{conn: conn} do
      conn = post(conn, ~p"/next/shell/nav/folders", %{name: ""})
      assert %{"errors" => %{"name" => "Could not add folder."}} = json_response(conn, 422)
    end

    test "a new tag answers its id; one with a name already there is refused",
         %{conn: conn, user: user} do
      conn = post(conn, ~p"/next/shell/nav/tags", %{name: "Errands"})

      assert %{"created" => %{"type" => "tag", "id" => id}, "nav" => %{"tags" => [_]}} =
               json_response(conn, 200)

      assert Tags.get_tag(user, id).name == "Errands"

      conn = post(recycle(conn), ~p"/next/shell/nav/tags", %{name: "Errands"})
      assert %{"errors" => %{"name" => "Could not add tag: " <> _}} = json_response(conn, 422)
    end
  end

  defp command, do: Ecto.UUID.generate(version: 7)
end
