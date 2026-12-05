defmodule MarskalWeb.Shell.GoToControllerTest do
  use MarskalWeb.ConnCase, async: true

  import Marskal.AccountsFixtures

  alias Marskal.ProjectFolders
  alias Marskal.Projects
  alias Marskal.Tags

  setup %{conn: conn} do
    user = user_fixture()
    {:ok, work} = ProjectFolders.create_folder(user, %{"name" => "Work"}, command())

    {:ok, website} =
      Projects.create_project(
        user,
        %{"title" => "Website", "project_folder_id" => work.id},
        command()
      )

    {:ok, home} = Tags.create_tag(user, %{"name" => "Home"}, command())
    {:ok, _} = Tags.create_tag(user, %{"name" => "Garden", "parent_id" => home.id}, command())

    %{conn: log_in_user(conn, user), user: user, work: work, website: website}
  end

  test "a blank query answers the views", %{conn: conn} do
    results = conn |> get(~p"/next/shell/go-to", query: " ") |> json_response(200)

    assert [%{"type" => "view", "id" => "inbox", "path" => ["Inbox"], "hidden" => false} | _] =
             results["results"]

    assert Enum.map(results["results"], & &1["id"]) ==
             ~w(inbox open agenda flagged review untagged import settings)
  end

  test "a query matches paths, ranked by the server",
       %{conn: conn, work: work, website: website} do
    assert %{"results" => [result]} =
             conn |> get(~p"/next/shell/go-to", query: "wo/web") |> json_response(200)

    assert result == %{
             "type" => "project",
             "id" => website.id,
             "path" => ["Work", "Website"],
             "state" => "to_do",
             "hidden" => false
           }

    assert %{"results" => [%{"type" => "folder", "id" => id} | _]} =
             conn |> get(~p"/next/shell/go-to", query: "work") |> json_response(200)

    assert id == work.id

    assert %{"results" => [%{"type" => "view", "id" => "inbox"}]} =
             conn |> get(~p"/next/shell/go-to", query: "inb") |> json_response(200)

    assert %{"results" => [%{"type" => "tag", "path" => ["Home", "Garden"]}]} =
             conn |> get(~p"/next/shell/go-to", query: "gar") |> json_response(200)
  end

  test "a resolved project is marked hidden, with its state",
       %{conn: conn, user: user, website: website} do
    {:ok, _} = Projects.update_project(user, website.id, %{"state" => "done"}, command())

    assert %{"results" => [%{"id" => id, "hidden" => true, "state" => "done"}]} =
             conn |> get(~p"/next/shell/go-to", query: "website") |> json_response(200)

    assert id == website.id
  end

  test "another user's places are not found", %{conn: conn} do
    other = user_fixture()
    {:ok, _} = Projects.create_project(other, %{"title" => "Secret plans"}, command())

    assert %{"results" => []} =
             conn |> get(~p"/next/shell/go-to", query: "secret") |> json_response(200)
  end

  test "needs a signed-in user" do
    conn = get(build_conn(), ~p"/next/shell/go-to", query: "work")
    assert redirected_to(conn) =~ "/users/log-in"
  end

  defp command, do: Ecto.UUID.generate(version: 7)
end
