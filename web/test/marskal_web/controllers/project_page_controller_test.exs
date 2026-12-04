defmodule MarskalWeb.ProjectPageControllerTest do
  use MarskalWeb.ConnCase, async: true

  import Inertia.Testing
  import Phoenix.ChannelTest
  import Marskal.AccountsFixtures

  alias Marskal.Projects
  alias Marskal.Tasks

  setup %{conn: conn} do
    user = user_fixture()
    {:ok, project} = Projects.create_project(user, %{"title" => "Launch"}, command())
    %{conn: log_in_user(conn, user), user: user, project: project}
  end

  test "renders the project's outline as props", %{conn: conn, user: user, project: project} do
    {:ok, parent} =
      Tasks.create_task(user, %{"title" => "Plan", "project_id" => project.id}, command())

    {:ok, _child} =
      Tasks.create_task(
        user,
        %{"title" => "Draft", "parent_id" => parent.id, "project_id" => project.id},
        command()
      )

    conn = get(conn, ~p"/spike/projects/#{project.id}")

    assert inertia_component(conn) == "Projects/Show"
    props = inertia_props(conn)
    assert props.project.title == "Launch"
    assert props.counts.total == 2
    assert "%{count} tasks" in props.text.plurals["1 task"]

    assert [%{title: "Plan", parent_id: nil}, %{title: "Draft", parent_id: parent_id}] =
             props.tasks

    assert parent_id == parent.id
  end

  test "adds a task under the client's id, then completes it; each answers with fresh props",
       %{conn: conn, user: user, project: project} do
    id = command()

    conn =
      post(conn, ~p"/spike/projects/#{project.id}/tasks", %{
        task_id: id,
        title: "Ship",
        command_id: command()
      })

    assert %{"tasks" => [%{"id" => ^id, "title" => "Ship"}], "counts" => %{"to_do" => 1}} =
             json_response(conn, 200)

    conn =
      post(recycle(conn), ~p"/spike/projects/#{project.id}/tasks/#{id}/state", %{state: "done"})

    assert %{"tasks" => [], "counts" => %{"done" => 1}} = json_response(conn, 200)
    assert Tasks.list_project_tasks(user, project.id) == []
  end

  test "places a task under another, then back to the top after it; each answers with fresh props",
       %{conn: conn, user: user, project: project} do
    {:ok, plan} =
      Tasks.create_task(user, %{"title" => "Plan", "project_id" => project.id}, command())

    {:ok, ship} =
      Tasks.create_task(user, %{"title" => "Ship", "project_id" => project.id}, command())

    plan_id = plan.id
    ship_id = ship.id

    conn =
      post(conn, ~p"/spike/projects/#{project.id}/tasks/#{ship.id}/place", %{
        parent_id: plan.id,
        after_id: nil
      })

    assert %{
             "tasks" => [
               %{"id" => ^plan_id, "parent_id" => nil},
               %{"id" => ^ship_id, "parent_id" => ^plan_id}
             ]
           } = json_response(conn, 200)

    conn =
      post(recycle(conn), ~p"/spike/projects/#{project.id}/tasks/#{ship.id}/place", %{
        parent_id: nil,
        after_id: plan.id
      })

    assert %{"tasks" => [%{"id" => ^plan_id}, %{"id" => ^ship_id, "parent_id" => nil}]} =
             json_response(conn, 200)
  end

  test "a task cannot go under its own subtask", %{conn: conn, user: user, project: project} do
    {:ok, plan} =
      Tasks.create_task(user, %{"title" => "Plan", "project_id" => project.id}, command())

    {:ok, draft} =
      Tasks.create_task(
        user,
        %{"title" => "Draft", "parent_id" => plan.id, "project_id" => project.id},
        command()
      )

    conn =
      post(conn, ~p"/spike/projects/#{project.id}/tasks/#{plan.id}/place", %{
        parent_id: draft.id,
        after_id: nil
      })

    assert %{"errors" => %{"place" => _}} = json_response(conn, 422)
  end

  test "a blank title comes back as an error", %{conn: conn, project: project} do
    conn =
      post(conn, ~p"/spike/projects/#{project.id}/tasks", %{title: "", command_id: command()})

    assert %{"errors" => %{"title" => _}} = json_response(conn, 422)
  end

  test "the props are live on the user's changes channel", %{
    conn: conn,
    user: user,
    project: project
  } do
    conn = get(conn, ~p"/spike/projects/#{project.id}")
    channel = %{"name" => "changes:#{user.id}", "type" => "public"}

    assert %{"tasks" => %{"listeners" => [%{"channel" => ^channel, "events" => events}]}} =
             Inertia.Testing.inertia_live_props(conn)

    assert "task" in events
  end

  test "the changes channel pushes each change as its entity type, marked with its origin", %{
    user: user,
    project: project
  } do
    {:ok, _, _socket} =
      MarskalWeb.SpikeSocket
      |> socket("spike_socket:#{user.id}", %{user: user})
      |> subscribe_and_join(MarskalWeb.SpikeChangesChannel, "changes:#{user.id}")

    {:ok, task} =
      Tasks.create_task(user, %{"title" => "Elsewhere", "project_id" => project.id}, command())

    task_id = task.id
    assert_push "task", %{"type" => "task", "id" => ^task_id} = payload, 1_000
    refute Map.has_key?(payload, "__inertia")

    {:ok, _} =
      Marskal.Changes.with_origin("page-1", fn ->
        Tasks.complete_task(user, task.id, command())
      end)

    assert_push "task", %{"id" => ^task_id, "__inertia" => %{"socketId" => "page-1"}}, 1_000
  end

  test "the changes channel refuses another user's topic", %{user: user} do
    other = user_fixture()

    assert {:error, %{reason: "unauthorized"}} =
             MarskalWeb.SpikeSocket
             |> socket("spike_socket:#{user.id}", %{user: user})
             |> subscribe_and_join(MarskalWeb.SpikeChangesChannel, "changes:#{other.id}")
  end

  test "another user's project is not shown", %{conn: conn} do
    other = user_fixture()
    {:ok, theirs} = Projects.create_project(other, %{"title" => "Theirs"}, command())

    conn = get(conn, ~p"/spike/projects/#{theirs.id}")
    assert redirected_to(conn) =~ "/"
  end

  defp command, do: Ecto.UUID.generate(version: 7)
end
