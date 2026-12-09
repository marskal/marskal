defmodule MarskalWeb.TaskListControllerTest do
  use MarskalWeb.ConnCase, async: true

  import Marskal.AccountsFixtures

  alias Marskal.Projects
  alias Marskal.Tasks

  setup %{conn: conn} do
    user = user_fixture()
    {:ok, project} = Projects.create_project(user, %{"title" => "Launch"}, command())

    conn =
      conn
      |> log_in_user(user)
      |> put_req_header("accept", "application/json")

    %{conn: conn, user: user, project: project}
  end

  test "answers the rows that left because they were resolved, and not the rest",
       %{conn: conn, user: user, project: project} do
    {:ok, done} =
      Tasks.create_task(
        user,
        %{"title" => "Done elsewhere", "project_id" => project.id},
        command()
      )

    {:ok, moved} =
      Tasks.create_task(user, %{"title" => "Moved", "project_id" => project.id}, command())

    {:ok, _} = Tasks.complete_task(user, done.id, command())
    {:ok, _} = Tasks.move_task(user, moved.id, :inbox, command())

    conn = post(conn, ~p"/next/tasks/lingering", %{ids: [done.id, moved.id], mode: "outline"})

    done_id = done.id
    assert %{"rows" => [%{"id" => ^done_id, "state" => "done"}]} = json_response(conn, 200)
  end

  test "a task under a resolved project lingers too", %{conn: conn, user: user, project: project} do
    {:ok, task} =
      Tasks.create_task(user, %{"title" => "Inside", "project_id" => project.id}, command())

    {:ok, _} = Projects.complete_project(user, project.id, command())

    conn = post(conn, ~p"/next/tasks/lingering", %{ids: [task.id]})

    task_id = task.id
    assert %{"rows" => [%{"id" => ^task_id}]} = json_response(conn, 200)
  end

  test "another user's tasks are never answered", %{conn: conn} do
    other = user_fixture()
    {:ok, theirs} = Tasks.create_task(other, %{"title" => "Theirs"}, command())
    {:ok, _} = Tasks.complete_task(other, theirs.id, command())

    conn = post(conn, ~p"/next/tasks/lingering", %{ids: [theirs.id, "not-a-uuid"]})
    assert json_response(conn, 200) == %{"rows" => []}
  end

  test "ids must be a list", %{conn: conn} do
    conn = post(conn, ~p"/next/tasks/lingering", %{ids: "nope"})
    assert %{"errors" => %{"ids" => _}} = json_response(conn, 422)
  end

  defp command, do: Ecto.UUID.generate(version: 7)
end
